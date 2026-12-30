import Foundation
import ImageIO
import Network
import Observation
import UniformTypeIdentifiers
import HermesCore

/// The two secrets of a trip's link. The code is in the link and short enough to type; a browser
/// that has it gets the long key as a cookie, and uses that from then on.
public struct LinkKeys: Codable, Sendable, Equatable {
    public var code: String
    public var session: String

    /// No I, L, O or U: they look like 1, 0 and V.
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public init() {
        var rng = SystemRandomNumberGenerator()
        code = String((0..<8).map { _ in Self.alphabet.randomElement(using: &rng)! })
        session = (0..<4).map { _ in String(UInt64.random(in: .min ... .max, using: &rng), radix: 36) }.joined()
    }

    /// The code as typed by a person: any case, spaces and dashes, and look-alike letters.
    static func tidy(_ s: String) -> String {
        String(s.uppercased().compactMap { c in
            switch c {
            case "O": "0"
            case "I", "L": "1"
            default: alphabet.contains(c) ? c : nil
            }
        })
    }
}

/// Lets a computer on the same Wi-Fi edit a trip that's on this phone, in its web browser.
///
/// The phone serves the web app (design/, built into Web/) and answers the few requests that app
/// makes of a Hermes server: the trip, edits, live updates and files (server/api.go has the
/// originals). Edits from the computer go straight into the open TripStore, and edits on the
/// phone are streamed back, so both sides always show the same trip.
///
/// Only the linked trip is served, only while the link is on, and only to a browser that has
/// opened the link or typed its code. The connection is plain http: fine on a Wi-Fi you trust.
@MainActor
@Observable
public final class TripLink {
    public enum Phase: Equatable, Sendable {
        case off, starting, on
        case failed(String)
    }

    public private(set) var phase = Phase.off
    /// The linked trip.
    public private(set) var store: TripStore?
    public private(set) var keys = LinkKeys()
    /// Browser tabs that have the trip open right now.
    public private(set) var computers = 0
    /// This phone's address on the Wi-Fi (or its own hotspot), if it's on one.
    public private(set) var address: String?
    public private(set) var port: UInt16 = 0

    /// Where a trip's keys are kept, so its link stays the same (the app uses the Keychain).
    @ObservationIgnored private let loadKeys: (String) -> LinkKeys?
    @ObservationIgnored private let saveKeys: (String, LinkKeys?) -> Void
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var server: HTTPServer?
    @ObservationIgnored private var starts = 0
    @ObservationIgnored private var network: NWPathMonitor?
    @ObservationIgnored var loopback = false // tests

    // Live updates: a number for every change, the last one to touch each entity, and who's listening.
    private struct Touch { var seq: Int; var kind: EntityKind; var id: String; var client: String?; var op: String? }
    @ObservationIgnored private var seq = 0
    @ObservationIgnored private var floor = 0
    @ObservationIgnored private var touched: [String: Touch] = [:]
    @ObservationIgnored private var listeners: [UUID: AsyncStream<Data>.Continuation] = [:]
    @ObservationIgnored private var applied: Set<String> = []
    @ObservationIgnored private var appliedOrder: [String] = []
    @ObservationIgnored private var wrongCodes: [Date] = []

    /// Tried in order; the same port every time keeps a link and an open tab working.
    static let ports: [UInt16] = Array(8137...8146)
    static let maxUpload = 25 << 20

    public init(defaults: UserDefaults = .standard, loadKeys: @escaping (String) -> LinkKeys? = { _ in nil },
                saveKeys: @escaping (String, LinkKeys?) -> Void = { _, _ in }) {
        self.defaults = defaults
        self.loadKeys = loadKeys
        self.saveKeys = saveKeys
    }

    // MARK: - On and off

    public var isOn: Bool { phase == .on || phase == .starting }
    public func isOn(for store: TripStore) -> Bool { isOn && self.store === store }

    /// "http://192.168.1.20:8137", to type into a browser along with the code.
    public var site: String? {
        guard let address, port != 0 else { return nil }
        return "http://\(address):\(port)"
    }

    /// The link itself: opening it lets the browser in.
    public var url: URL? { site.flatMap { URL(string: "\($0)/open/\(keys.code)") } }

    /// The code in two halves, as shown.
    public var codeLabel: String { "\(keys.code.prefix(4))-\(keys.code.dropFirst(4))" }

    /// Turns the link on for a trip on this phone. A link to another trip ends.
    public func start(_ store: TripStore) async {
        guard store.mode == .local else { return }
        if self.store !== store {
            await stop()
            self.store = store
            if let k = loadKeys(store.slug) { keys = k } else { keys = LinkKeys(); saveKeys(store.slug, keys) }
            // Numbers never repeat, so a tab left open from an earlier link knows to reload.
            seq = max(seq + 1, Int(Date().timeIntervalSince1970 * 1000))
            floor = seq
            touched = [:]
            store.onLocalEdit = { [weak self] changes in self?.edited(changes) }
            // Joining another Wi-Fi changes the address.
            let m = NWPathMonitor()
            m.pathUpdateHandler = { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.store != nil else { return }
                    self.address = LocalAddress.current()
                }
            }
            m.start(queue: DispatchQueue(label: "hermes.link.network"))
            network = m
        }
        await resume()
    }

    /// Listens again after `pause`, and looks up the phone's address afresh.
    public func resume() async {
        guard store != nil else { return }
        address = LocalAddress.current()
        guard server == nil else { return }
        phase = .starting
        starts += 1
        let mine = starts
        let s = HTTPServer(app: self, loopback: loopback)
        server = s
        do {
            let p = try await s.start(ports: Self.ports) { [weak self] in
                Task { @MainActor in await self?.lost(mine) }
            }
            guard mine == starts else { return await s.stop() }
            port = p
            phase = .on
        } catch {
            guard mine == starts else { return }
            server = nil
            phase = .failed("Couldn't start the link: \(error.localizedDescription)")
        }
    }

    /// Stops listening but stays linked: the app is going to the background, where iOS would cut
    /// it off anyway. Open tabs keep trying, and carry on after `resume`.
    public func pause() async {
        guard let s = server else { return }
        starts += 1
        server = nil
        phase = .off
        endStreams()
        await s.stop()
    }

    /// Ends the link.
    public func stop() async {
        store?.onLocalEdit = nil
        store = nil
        network?.cancel()
        network = nil
        endStreams()
        await pause()
        phase = .off
    }

    /// A new link and code: every browser that had the old one is out.
    public func renew() {
        guard let store else { return }
        keys = LinkKeys()
        saveKeys(store.slug, keys)
        endStreams()
    }

    /// The trip was deleted or moved to a server: its link goes with it.
    public func forget(_ tripId: String) async {
        if store?.slug == tripId { await stop() }
        saveKeys(tripId, nil)
    }

    private func lost(_ start: Int) async {
        guard start == starts, let s = server else { return }
        server = nil
        await s.stop()
        await resume()
    }

    private func endStreams() {
        for l in listeners.values { l.finish() }
        listeners = [:]
        computers = 0
    }

    // MARK: - Live updates

    /// Edits made on the phone.
    private func edited(_ changes: [Change]?) {
        guard let changes else { return broadcast(Self.event("reset", id: nil, [:])) }
        for c in changes { publish(c.kind, c.id, data: c.after, client: nil, op: nil) }
    }

    private func publish(_ kind: EntityKind, _ id: String, data: JSONObject?, client: String?, op: String?) {
        seq += 1
        let t = Touch(seq: seq, kind: kind, id: id, client: client, op: op)
        touched["\(kind.rawValue):\(id)"] = t
        broadcast(event(t, data: data))
    }

    private func broadcast(_ e: Data) {
        for (id, l) in listeners {
            // Too far behind to keep up: hang up, and it catches up when it reconnects.
            if case .dropped = l.yield(e) { l.finish(); listeners[id] = nil }
        }
    }

    private func event(_ t: Touch, data: JSONObject?) -> Data {
        var body: JSONObject = ["kind": .string(t.kind.rawValue), "id": .string(t.id), "by": .string(store?.memberId ?? "")]
        if let c = t.client { body["client"] = .string(c) }
        if let o = t.op { body["op"] = .string(o) }
        if let data { body["data"] = .object(Self.wire(t.kind, data)) }
        return Self.event(data == nil ? "del" : "put", id: t.seq, body)
    }

    private static func event(_ name: String, id: Int?, _ body: JSONObject) -> Data {
        let json = (try? JSONCoding.encoder.encode(body)) ?? Data("{}".utf8)
        return Data("\(id.map { "id: \($0)\n" } ?? "")event: \(name)\ndata: ".utf8) + json + Data("\n\n".utf8)
    }

    /// The web app wants an unplanned plan's day and time spelled out as null.
    private static func wire(_ kind: EntityKind, _ o: JSONObject) -> JSONObject {
        guard kind == .item else { return o }
        return o.merging(["day": .null, "startMin": .null]) { mine, _ in mine }
    }

    private func events(_ r: HTTPRequest) -> HTTPResponse {
        guard let store else { return Self.error(503, "The link is off.") }
        let (stream, out) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingOldest(1000))
        let id = UUID()
        listeners[id] = out
        computers = listeners.count
        out.yield(Data("retry: 2000\n\n".utf8))
        out.yield(Self.event("presence", id: nil, ["online": .array(store.memberId.isEmpty ? [] : [.string(store.memberId)])]))
        // Whatever happened since the last thing this tab saw (the phone was locked, the Wi-Fi blinked).
        if let after = Int(r.headers["last-event-id"] ?? r.query["after"] ?? "") {
            if after < floor || after > seq {
                out.yield(Self.event("reset", id: nil, [:]))
            } else {
                for t in touched.values.filter({ $0.seq > after }).sorted(by: { $0.seq < $1.seq }) {
                    out.yield(event(t, data: entityJSON(store.state, t.kind, t.id)))
                }
            }
        }
        let ping = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(15))
                out.yield(Data(": ping\n\n".utf8))
            }
        }
        out.onTermination = { [weak self] _ in
            ping.cancel()
            Task { @MainActor in
                guard let self else { return }
                self.listeners[id] = nil
                self.computers = self.listeners.count
            }
        }
        return HTTPResponse(headers: ["Content-Type": "text/event-stream", "Cache-Control": "no-store"], body: .stream(stream))
    }

    // MARK: - Answers

    private static func json(_ v: some Encodable, status: Int = 200) -> HTTPResponse {
        guard let d = try? JSONCoding.encoder.encode(v) else { return HTTPResponse(status: 500) }
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json", "Cache-Control": "no-store"], body: .data(d))
    }

    private static func error(_ status: Int, _ message: String) -> HTTPResponse { json(["error": message], status: status) }

    private func trip(_ store: TripStore) -> HTTPResponse {
        let s = store.state
        var out = JSONCoding.object(s)
        out["items"] = .object(s.items.mapValues { .object(Self.wire(.item, JSONCoding.object($0))) })
        out["seq"] = .number(Double(seq))
        out["slug"] = .string(store.slug)
        out["site"] = .object(Self.site)
        out["me"] = .object(JSONCoding.object(TripMe(email: Self.email, memberId: store.memberId, role: "admin", can: Self.can)))
        return Self.json(out)
    }

    /// Shown where a server would show who's signed in.
    private static let email = "on your iPhone"
    /// Everything that doesn't need a server; people are added on the phone.
    private static let can: Caps = {
        var c = Caps.local
        c.managePeople = false
        return c
    }()
    private static let site: JSONObject = ["maxUploadMB": .number(Double(maxUpload >> 20)), "allowedFiles": "any", "askAI": false]

    private func me(_ store: TripStore) -> HTTPResponse {
        var t = summarize(store.state, slug: store.slug)
        t.role = "admin"
        var out: JSONObject = ["email": .string(Self.email), "owner": false, "canCreateTrips": false, "logout": "/signout"]
        out["name"] = .string(store.state.member(store.memberId)?.name ?? "there")
        out["trips"] = .array([.object(JSONCoding.object(t))])
        out["site"] = .object(Self.site)
        out["prefs"] = .object(prefs)
        return Self.json(out)
    }

    private static let prefsKey = "linkPrefs"

    /// The computer's own display choices, apart from the phone's (it starts with the phone's clock).
    private var prefs: JSONObject {
        var p = defaultsOf(settingsSchema.user)
        if let clock = defaults.string(forKey: "timeFormat") { p["timeFormat"] = .string(clock) }
        let saved = defaults.data(forKey: Self.prefsKey).flatMap { try? JSONDecoder().decode(JSONObject.self, from: $0) }
        return p.merging(saved ?? [:]) { _, mine in mine }
    }

    private func setPrefs(_ r: HTTPRequest) -> HTTPResponse {
        if r.method == "DELETE" {
            defaults.removeObject(forKey: Self.prefsKey)
        } else {
            guard let patch = try? JSONDecoder().decode(JSONObject.self, from: r.body) else { return Self.error(400, "bad request body") }
            var saved = defaults.data(forKey: Self.prefsKey).flatMap { try? JSONDecoder().decode(JSONObject.self, from: $0) } ?? [:]
            for d in settingsSchema.user {
                guard let v = patch[d.key] else { continue }
                let fits = switch d.type {
                case .bool: v.bool != nil
                case .int: v.int.map { Double($0) >= d.min ?? -.infinity && Double($0) <= d.max ?? .infinity } ?? false
                default: d.options?.contains { $0.value == v } ?? false
                }
                if fits { saved[d.key] = v }
            }
            defaults.set(try? JSONCoding.encoder.encode(saved), forKey: Self.prefsKey)
        }
        return Self.json(["prefs": prefs])
    }

    private func ops(_ r: HTTPRequest, _ store: TripStore) -> HTTPResponse {
        struct Body: Decodable { var client: String; var ops: [Op] }
        guard let body = try? JSONDecoder().decode(Body.self, from: r.body) else { return Self.error(400, "bad request body") }
        guard body.ops.count <= 100 else { return Self.error(400, "too many changes in one request") }
        var results: [JSONValue] = []
        for op in body.ops {
            var out: JSONObject = ["id": .string(op.id)]
            let once = "\(body.client):\(op.id)"
            if applied.contains(once) || (op.delete == true && entityJSON(store.state, op.kind, op.entity) == nil) {
                out["dup"] = true // sent again because our answer got lost, or already gone
            } else {
                do {
                    let now = try store.applyLinked(op)
                    applied.insert(once)
                    appliedOrder.append(once)
                    if appliedOrder.count > 5000 { applied.remove(appliedOrder.removeFirst()) }
                    publish(op.kind, op.entity, data: now, client: body.client, op: op.id)
                    out["seq"] = .number(Double(seq))
                } catch {
                    out["error"] = .string(error.localizedDescription)
                }
            }
            results.append(.object(out))
        }
        return Self.json(["results": results])
    }

    // MARK: Files

    private func upload(_ r: HTTPRequest, _ store: TripStore) -> HTTPResponse {
        guard let part = HTTPParser.file(in: r.body, contentType: r.headers["content-type"] ?? "") else { return Self.error(400, "no file in the upload") }
        let name = Self.fileName(part.filename)
        guard part.data.count <= Self.maxUpload else { return Self.error(413, "\(name) is over \(Self.maxUpload >> 20) MB") }
        let byName = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType
        let mime = byName ?? (Self.isMime(part.mime) ? part.mime : "application/octet-stream")
        var size: (Int, Int)?
        if mime.hasPrefix("image/"), let src = CGImageSourceCreateWithData(part.data as CFData, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int { size = (w, h) }
        do {
            return Self.json(try store.addLocalFile(part.data, name: name, mime: mime, width: size?.0, height: size?.1))
        } catch {
            return Self.error(500, "Couldn't keep \(name): \(error.localizedDescription)")
        }
    }

    private static func isMime(_ s: String) -> Bool { s.range(of: #"^[\w.+-]+/[\w.+-]+$"#, options: .regularExpression) != nil }

    /// A name that's safe to keep on disk and to send in a header.
    static func fileName(_ s: String) -> String {
        let last = s.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        let clean = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).trimmingCharacters(in: .whitespaces)
        if clean.isEmpty || clean.allSatisfy({ $0 == "." }) { return "file" }
        return String(clean.suffix(80))
    }

    private func file(_ sha: String, _ r: HTTPRequest, _ store: TripStore) -> HTTPResponse {
        guard sha.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { return Self.error(404, "not found") }
        let known = store.state.items.values.lazy.flatMap { $0.attachments ?? [] }.first { $0.id == sha }
        guard let url = known.flatMap({ store.localFile($0) }) ?? store.localFile(id: sha), let data = try? Data(contentsOf: url) else {
            return Self.error(404, "not found")
        }
        let given = known?.mime ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? ""
        let mime = Self.isMime(given) ? given : "application/octet-stream"
        let viewable = mime.hasPrefix("image/") && mime != "image/svg+xml" || mime == "application/pdf"
        let name = Self.fileName(r.query["name"] ?? url.lastPathComponent)
        let quoted = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(.init(charactersIn: "\u{0}"..."\u{7f}")).union(.init(charactersIn: "-._~"))) ?? "file"
        return HTTPResponse(headers: [
            "Content-Type": mime,
            // As on the server: a file never runs as a page of the app.
            "Content-Security-Policy": "sandbox; default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'",
            "Cache-Control": "private, max-age=31536000, immutable",
            "Content-Disposition": "\(viewable && r.query["download"] != "1" ? "inline" : "attachment"); filename*=UTF-8''\(quoted)",
        ], body: .data(data))
    }

    // MARK: The web app

    private static let webRoot = Bundle.module.url(forResource: "Web", withExtension: nil)

    /// Every file of the web app by its path, so a request can only ever name one of them.
    private static let webFiles: [String: URL] = {
        guard let root = webRoot, let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [:] }
        let base = root.resolvingSymlinksInPath().path
        var out: [String: URL] = [:]
        for case let f as URL in all where (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            out[String(f.resolvingSymlinksInPath().path.dropFirst(base.count))] = f
        }
        return out
    }()

    private static let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8"]

    private func web(_ path: String) -> HTTPResponse {
        let page = path == "/" || path.hasPrefix("/t/")
        guard let f = Self.webFiles[page ? "/index.html" : path], let d = try? Data(contentsOf: f) else { return Self.error(404, "not found") }
        return HTTPResponse(headers: [
            "Content-Type": Self.types[f.pathExtension] ?? "application/octet-stream",
            "Cache-Control": path.hasPrefix("/assets/") ? "private, max-age=31536000, immutable" : "no-cache",
        ], body: .data(d))
    }

    // MARK: Getting in

    private static let cookie = "hermes_link"

    private static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func enter(_ typed: String, _ store: TripStore) -> HTTPResponse {
        let now = Date()
        wrongCodes.removeAll { now.timeIntervalSince($0) > 60 }
        // Ten tries a minute makes guessing one of a trillion codes hopeless.
        guard wrongCodes.count < 10 else { return door("Too many tries. Wait a minute, then try again.", status: 429) }
        guard Self.same(LinkKeys.tidy(typed), keys.code) else {
            wrongCodes.append(now)
            return door("That code isn't right. Check it on your phone.", status: 403)
        }
        return HTTPResponse(status: 303, headers: [
            "Location": "/t/\(store.slug)", "Cache-Control": "no-store",
            "Set-Cookie": "\(Self.cookie)=\(keys.session); Path=/; Max-Age=7776000; HttpOnly; SameSite=Lax",
        ])
    }

    /// The page a browser gets until it has the code.
    private func door(_ note: String? = nil, status: Int = 200) -> HTTPResponse {
        let html = """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Hermes</title><style>
        :root { color-scheme: light dark; font: 17px/1.45 system-ui, sans-serif; }
        body { min-height: 90vh; display: grid; place-content: center; margin: 0; padding: 24px; }
        main { max-width: 22rem; } h1 { font-size: 1.6rem; margin: 0 0 .4rem; } p { margin: 0 0 1.2rem; opacity: .75; }
        form { display: flex; gap: .5rem; }
        input, button { font: inherit; padding: .6rem .8rem; border-radius: .7rem; border: 1px solid color-mix(in srgb, currentColor 30%, transparent); }
        input { min-width: 0; flex: 1; letter-spacing: .12em; text-transform: uppercase; background: transparent; color: inherit; }
        input::placeholder { letter-spacing: .12em; opacity: .4; }
        button { background: light-dark(#111, #eee); color: light-dark(#fff, #111); border: 0; font-weight: 600; cursor: pointer; }
        .note { color: light-dark(#b3261e, #ff8a80); opacity: 1; }
        </style></head><body><main><h1>Edit a trip from your iPhone</h1>
        <p>Type the code Hermes shows on the phone, under “Edit on a computer”.</p>
        \(note.map { "<p class=\"note\" role=\"alert\">\($0)</p>" } ?? "")
        <form method="post" action="/open"><input name="code" aria-label="Code" placeholder="XXXX-XXXX" autocomplete="off" autocapitalize="characters" spellcheck="false" autofocus required><button>Open</button></form>
        </main></body></html>
        """
        return HTTPResponse(status: status, headers: ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"], body: .data(Data(html.utf8)))
    }

    private func route(_ r: HTTPRequest) -> HTTPResponse {
        guard let store else { return Self.error(503, "The link is off.") }
        let reading = r.method == "GET" || r.method == "HEAD"
        // A write has to come from this very page, not from some other site in the same browser.
        if !reading, r.headers["origin"] != "http://\(r.headers["host"] ?? "")" { return Self.error(403, "cross-site request refused") }

        if r.path.hasPrefix("/open/"), reading { return enter(String(r.path.dropFirst(6)), store) }
        if r.path == "/open", r.method == "POST" { return enter(HTTPRequest.form(String(decoding: r.body, as: UTF8.self))["code"] ?? "", store) }

        let api = r.path.hasPrefix("/api/")
        guard Self.same(r.cookie(Self.cookie) ?? "", keys.session) else {
            return api || r.path.hasPrefix("/assets/") ? HTTPResponse(status: 403, headers: ["Content-Type": "text/plain"], body: .data(Data("Not signed in\n".utf8))) : door()
        }
        if r.path == "/signout" || r.path == "/cdn-cgi/access/logout" {
            var bye = door()
            bye.headers["Set-Cookie"] = "\(Self.cookie)=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax"
            return bye
        }
        guard api else { return reading ? web(r.path) : Self.error(405, "not allowed") }

        let parts = r.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst(2).map(String.init)
        switch (r.method, parts.first ?? "") {
        case ("GET", "me") where parts.count == 1: return me(store)
        case ("PUT", "me") where parts == ["me", "prefs"], ("DELETE", "me") where parts == ["me", "prefs"]: return setPrefs(r)
        case (_, "t") where parts.count >= 3:
            guard parts[1] == store.slug else { return Self.error(404, "no such trip") }
            switch (r.method, parts[2], parts.count) {
            case ("GET", "state", 3): return trip(store)
            case ("POST", "ops", 3): return ops(r, store)
            case ("GET", "events", 3): return events(r)
            case ("POST", "files", 3): return upload(r, store)
            case ("GET", "files", 4): return file(parts[3], r, store)
            case ("GET", "places", 4) where parts[3] == "suggest": return Self.json(["suggestions": .array([]), "off": true] as JSONObject)
            default: break
            }
        default: break
        }
        return Self.error(404, "That needs a Hermes server, so it doesn't work from your phone.")
    }
}

extension TripLink: HTTPApp {
    func bodyLimit(_ head: HTTPRequest) async -> Int {
        // Big bodies only from a browser that's in.
        guard Self.same(head.cookie(Self.cookie) ?? "", keys.session) else { return 4 << 10 }
        return head.path.hasSuffix("/files") ? Self.maxUpload + (1 << 20) : 1 << 20
    }

    func respond(to r: HTTPRequest) async -> HTTPResponse {
        var out = route(r)
        // The server's own headers (server/api.go, secure).
        out.headers["X-Content-Type-Options"] = "nosniff"
        out.headers["Referrer-Policy"] = "same-origin"
        out.headers["X-Frame-Options"] = "DENY"
        if out.headers["Content-Security-Policy"] == nil {
            out.headers["Content-Security-Policy"] = "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; font-src 'self'; object-src 'none'; frame-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
        }
        return out
    }
}

/// This phone's address where a computer can reach it.
enum LocalAddress {
    static func current() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: [(name: String, ip: String)] = []
        var next = list
        while let i = next?.pointee {
            next = i.ifa_next
            guard let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append((String(cString: i.ifa_name), String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)))
        }
        return pick(found)
    }

    /// Wi-Fi is en0; bridge100 is this phone's own hotspot. The phone network (pdp_ip0), VPNs
    /// (utun) and self-assigned addresses can't be reached from a computer next to it.
    static func pick(_ all: [(name: String, ip: String)]) -> String? {
        let usable = all.filter { !$0.ip.hasPrefix("127.") && !$0.ip.hasPrefix("169.254.") }
        return usable.first { $0.name == "en0" }?.ip ?? usable.first { $0.name.hasPrefix("bridge") }?.ip ?? usable.first { $0.name.hasPrefix("en") }?.ip
    }
}
