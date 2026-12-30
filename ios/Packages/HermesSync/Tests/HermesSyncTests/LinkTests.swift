import Foundation
import Testing
import HermesCore
@testable import HermesSync

private func trip() -> TripState {
    TripState(
        trip: Trip(id: "t1abc", name: "Lisbon", startDate: "2027-05-01", endDate: "2027-05-03", tz: "Europe/Lisbon"),
        members: [Member(id: "m1", name: "Ana", color: "#3b6cf6"), Member(id: "m2", name: "Ben", color: "#d9622b")],
        places: ["p1": Place(id: "p1", name: "Time Out Market", city: "Lisbon")],
        bookings: ["b1": Booking(id: "b1", type: .hotel, title: "Inn", startDate: "2027-05-01", startTz: "UTC", endDate: "2027-05-03", endTz: "UTC")],
        items: ["i1": Item(id: "i1", kind: .food, title: "Lunch", day: "2027-05-01", startMin: 780, durationMin: 90, status: .planned, createdBy: "m2"),
                "i2": Item(id: "i2", kind: .sights, title: "Tower", createdBy: "m1")]
    )
}

private func op(_ id: String, _ kind: EntityKind, _ entity: String, _ patch: JSONObject? = nil) -> Op {
    Op(id: id, kind: kind, entity: entity, patch: patch, delete: patch == nil ? true : nil)
}

@Suite struct HTTPTests {
    @Test func readsARequestInPieces() throws {
        var b = Data("POST /t/a%20b?x=1&y=a+b HTTP/1.1\r\nHost: h\r\nContent-Le".utf8)
        #expect(try HTTPParser.head(&b) == nil)
        b.append(Data("ngth: 3\r\nCookie: a=1; hermes_link=zz\r\n\r\nabcGET".utf8))
        let r = try #require(try HTTPParser.head(&b))
        #expect(r.method == "POST" && r.path == "/t/a b" && r.query == ["x": "1", "y": "a b"])
        #expect(try HTTPParser.length(r) == 3)
        #expect(r.cookie("hermes_link") == "zz" && r.cookie("link") == nil)
        #expect(b == Data("abcGET".utf8))
    }

    @Test func refusesNonsense() {
        func fails(_ s: String, _ status: Int) {
            var b = Data(s.utf8)
            #expect(throws: HTTPError(status: status)) {
                if let r = try HTTPParser.head(&b) { _ = try HTTPParser.length(r) }
            }
        }
        fails("hello\r\n\r\n", 400)
        fails("GET http://evil/ HTTP/1.1\r\n\r\n", 400)
        fails("POST / HTTP/1.1\r\nContent-Length: -4\r\n\r\n", 400)
        fails("POST / HTTP/1.1\r\nContent-Length: 4\r\nContent-Length: 5\r\n\r\n", 400)
        fails("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n", 411)
        fails(String(repeating: "x", count: 40_000), 431)
    }

    @Test func readsAnUploadedFile() {
        let type = "multipart/form-data; boundary=\"XX\""
        let body = Data("--XX\r\nContent-Disposition: form-data; name=\"note\"\r\n\r\nhi\r\n--XX\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a b.txt\"\r\nContent-Type: text/plain\r\n\r\none\r\n\r\ntwo\r\n--XX--\r\n".utf8)
        #expect(HTTPParser.file(in: body, contentType: type) == .init(filename: "a b.txt", mime: "text/plain", data: Data("one\r\n\r\ntwo".utf8)))
        let empty = Data("--XX\r\nContent-Disposition: form-data; name=\"file\"; filename=\"e\"\r\n\r\n\r\n--XX--\r\n".utf8)
        #expect(HTTPParser.file(in: empty, contentType: type)?.data == Data())
        #expect(HTTPParser.file(in: Data("--XX\r\n".utf8), contentType: type) == nil)
        #expect(HTTPParser.file(in: body, contentType: "text/plain") == nil)
    }

    @Test func headersCantBeSplit() {
        let h = String(decoding: HTTPResponse(headers: ["X": "a\r\nSet-Cookie: b"]).head(keepAlive: true), as: UTF8.self)
        #expect(h.contains("X: aSet-Cookie: b\r\n"))
    }
}

@Suite struct LinkedEditTests {
    private func edit(_ o: Op) throws -> JSONObject? { try linkedEdit(o, to: trip(), me: "m1") }

    @Test func patchesAndDeletes() throws {
        let moved = try #require(try edit(op("o1", .item, "i1", ["day": "2027-05-02", "startMin": 600, "createdBy": "m9"])))
        #expect(moved["day"] == "2027-05-02" && moved["title"] == "Lunch" && moved["createdBy"] == "m2")
        let idea = try #require(try edit(op("o2", .item, "i1", ["day": nil, "startMin": nil])))
        #expect(idea["day"] == nil)
        #expect(try edit(op("o3", .item, "i1")) == nil)
        let new = try #require(try edit(op("o4", .item, "i9", ["title": "Tram", "kind": "sights"])))
        #expect(new["createdBy"] == "m1")
    }

    @Test func refusesWhatWouldBreakTheTrip() {
        let bad: [Op] = [
            op("a", .item, "../x", ["title": "x", "kind": "note"]),
            op("b", .item, "gone", ["startMin": 600]), // a late edit to a plan the phone deleted
            op("c", .item, "i1", ["day": "2027-02-30"]),
            op("d", .item, "i1", ["durationMin": 0]),
            op("e", .item, "i1", ["startMin": -5]),
            op("f", .item, "i1", ["attachments": [["id": "../../x", "name": "a"]]]),
            op("g", .trip, "t1abc"),
            op("h", .trip, "other", ["name": "x"]),
            op("i", .trip, "t1abc", ["endDate": "2026-01-01"]),
            op("j", .trip, "t1abc", ["endDate": "2999-01-01"]),
            op("k", .trip, "t1abc", ["tz": "Mars/Base"]),
            op("l", .member, "m1"),
            op("m", .member, "m7", ["name": "New"]),
            op("n", .leg, "i1>i2", ["minutes": 9999]),
            op("o", .booking, "b1", ["startDate": nil]),
            op("p", .item, "i1", ["notes": .string(String(repeating: "x", count: 70_000))]),
        ]
        for o in bad { #expect(throws: LinkedEditError.self, "\(o.id)") { try edit(o) } }
    }

    @Test func findsTheAddressAComputerCanReach() {
        #expect(LocalAddress.pick([("lo0", "127.0.0.1"), ("pdp_ip0", "10.1.2.3"), ("utun3", "10.8.0.2"), ("en0", "192.168.1.20")]) == "192.168.1.20")
        #expect(LocalAddress.pick([("pdp_ip0", "10.1.2.3"), ("bridge100", "172.20.10.1")]) == "172.20.10.1")
        #expect(LocalAddress.pick([("en0", "169.254.7.7"), ("pdp_ip0", "10.1.2.3")]) == nil)
    }

    @Test func codesForgiveTyping() {
        #expect(LinkKeys.tidy(" o1il-ab cd ") == "0111ABCD")
        #expect(LinkKeys().code.count == 8 && LinkKeys().session.count > 40 && LinkKeys() != LinkKeys())
    }
}

/// A browser: talks to the link over a real connection.
@MainActor private struct Browser {
    var base: String
    var cookie: String?
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c, delegate: Stay(), delegateQueue: nil)
    }()

    private final class Stay: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    func request(_ path: String, _ method: String = "GET", body: Data? = nil, headers: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: URL(string: base + path)!)
        r.httpMethod = method
        r.httpBody = body
        r.httpShouldHandleCookies = false
        r.timeoutInterval = 10
        if let cookie { r.setValue("hermes_link=\(cookie)", forHTTPHeaderField: "Cookie") }
        if method != "GET" { r.setValue(base, forHTTPHeaderField: "Origin") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    func send(_ path: String, _ method: String = "GET", body: Data? = nil, headers: [String: String] = [:]) async throws -> (HTTPURLResponse, Data) {
        let (d, r) = try await Self.session.data(for: request(path, method, body: body, headers: headers))
        return (r as! HTTPURLResponse, d)
    }

    func ops(_ slug: String, _ ops: [Op], client: String = "c1") async throws -> [JSONObject] {
        struct B: Encodable { var client: String; var ops: [Op] }
        let (r, d) = try await send("/api/t/\(slug)/ops", "POST", body: try JSONCoding.encoder.encode(B(client: client, ops: ops)))
        #expect(r.statusCode == 200)
        return try JSONDecoder().decode([String: [JSONObject]].self, from: d)["results"] ?? []
    }

    /// The first `count` events that aren't presence.
    func events(_ slug: String, after: Int, count: Int, while act: @MainActor () throws -> Void = {}) async throws -> [ServerEvent] {
        let (bytes, r) = try await Self.session.bytes(for: request("/api/t/\(slug)/events?client=c1&after=\(after)"))
        #expect((r as! HTTPURLResponse).value(forHTTPHeaderField: "Content-Type") == "text/event-stream")
        try act()
        var parser = SSEParser(), out: [ServerEvent] = []
        for try await b in bytes {
            if let e = parser.feed(b), e.name != "presence", e.name != "message" { out.append(e) }
            if out.count == count { break }
        }
        return out
    }
}

@Suite(.serialized) @MainActor struct TripLinkTests {
    private let store: TripStore
    private let link: TripLink
    private let storage = LocalTrips(root: FileManager.default.temporaryDirectory.appending(path: "hermes-link-\(UUID().uuidString)"))

    init() {
        store = TripStore(local: LocalTrips.Saved(state: trip(), me: "m1"), storage: storage)
        link = TripLink(defaults: UserDefaults(suiteName: "hermes-link-\(UUID().uuidString)")!)
        link.loopback = true
    }

    private func open() async throws -> Browser {
        await link.start(store)
        #expect(link.phase == .on)
        var b = Browser(base: "http://127.0.0.1:\(link.port)")
        let (r, _) = try await b.send("/open/\(link.codeLabel.lowercased())")
        #expect(r.statusCode == 303 && r.value(forHTTPHeaderField: "Location") == "/t/t1abc")
        let set = try #require(r.value(forHTTPHeaderField: "Set-Cookie"))
        #expect(set.contains("HttpOnly") && set.contains("SameSite=Lax"))
        b.cookie = set.split(separator: ";").first?.split(separator: "=").last.map(String.init)
        return b
    }

    private func seq(_ b: Browser) async throws -> Int {
        let (_, d) = try await b.send("/api/t/t1abc/state")
        return try JSONDecoder().decode(JSONObject.self, from: d)["seq"]?.int ?? 0
    }

    @Test func nothingWithoutTheCode() async throws {
        await link.start(store)
        let b = Browser(base: "http://127.0.0.1:\(link.port)")
        let (page, html) = try await b.send("/t/t1abc")
        #expect(page.statusCode == 200 && String(decoding: html, as: UTF8.self).contains("name=\"code\""))
        for p in ["/api/me", "/api/t/t1abc/state", "/api/t/t1abc/events", "/assets/app.js"] {
            let (r, d) = try await b.send(p)
            #expect(r.statusCode == 403 && !String(decoding: d, as: UTF8.self).contains("Lisbon"))
        }
        let (typed, _) = try await b.send("/open", "POST", body: Data("code=\(link.codeLabel)".utf8))
        #expect(typed.statusCode == 303)
        for _ in 0..<10 { #expect(try await b.send("/open/WRONG123").0.statusCode == 403) }
        #expect(try await b.send("/open/\(link.keys.code)").0.statusCode == 429) // even the right one, for a minute
        await link.stop()
    }

    @Test func servesTheWebAppAndTheTrip() async throws {
        let b = try await open()
        let (_, page) = try await b.send("/t/t1abc")
        let html = String(decoding: page, as: UTF8.self)
        #expect(html.contains("/link.js"))
        for m in html.matches(of: /(?:src|href)="(\/[^"]+)"/) {
            #expect(try await b.send(String(m.1)).0.statusCode == 200, "\(m.1)")
        }
        #expect(try await b.send("/../../Info.plist").0.statusCode == 404)
        #expect(try await b.send("/%2e%2e/%2e%2e/etc/passwd").0.statusCode == 404)

        let (_, me) = try await b.send("/api/me")
        let info = try JSONDecoder().decode(MeInfo.self, from: me)
        #expect(info.name == "Ana" && info.trips.map(\.slug) == ["t1abc"] && !info.canCreateTrips)
        let (_, state) = try await b.send("/api/t/t1abc/state")
        let snap = try JSONDecoder().decode(TripSnapshot.self, from: state)
        #expect(snap.state == trip() && snap.me.memberId == "m1" && snap.me.can.edit && !snap.me.can.managePeople && !snap.me.can.askAI)
        let raw = try JSONDecoder().decode(JSONObject.self, from: state)
        #expect(raw["items"]?.object?["i2"]?.object?["day"] == .some(.null))
        #expect(try await b.send("/api/t/other/state").0.statusCode == 404)

        let (_, prefs) = try await b.send("/api/me/prefs", "PUT", body: Data(#"{"theme":"dark","density":"silly","sidebarWidth":20}"#.utf8))
        let p = try JSONDecoder().decode([String: JSONObject].self, from: prefs)["prefs"]
        #expect(p?["theme"] == "dark" && p?["density"] == "comfortable" && p?["sidebarWidth"] == 20)
        await link.stop()
    }

    @Test func editsFromTheComputer() async throws {
        let b = try await open()
        store.dispatch(.update(id: "i2") { $0.title = "Belém Tower" }) // the phone's own edit
        let done = try await b.ops("t1abc", [op("o1", .item, "i1", ["title": "Long lunch"]), op("o2", .item, "i1", ["durationMin": 1])])
        #expect(done[0]["seq"] != nil && done[1]["error"] != nil)
        #expect(store.state.items["i1"]?.title == "Long lunch" && store.state.items["i1"]?.durationMin == 90)
        store.dispatch(.update(id: "i1") { $0.title = "Short lunch" })
        #expect(try await b.ops("t1abc", [op("o1", .item, "i1", ["title": "Long lunch"])])[0]["dup"] == true) // sent twice
        #expect(store.state.items["i1"]?.title == "Short lunch")

        store.undo(); store.undo()
        #expect(store.state.items["i2"]?.title == "Tower" && store.state.items["i1"]?.title == "Long lunch") // yours only
        store.saveNow()
        #expect(storage.load("t1abc")?.state.items["i1"]?.title == "Long lunch")

        let foreign = try await b.send("/api/t/t1abc/ops", "POST", body: Data("{}".utf8), headers: ["Origin": "http://evil.example"])
        #expect(foreign.0.statusCode == 403)
        await link.stop()
    }

    @Test func editsFromThePhoneArriveLive() async throws {
        let b = try await open()
        let start = try await seq(b)
        let live = try await b.events("t1abc", after: start, count: 2) {
            store.dispatch(.move(id: "i1", day: "2027-05-02", startMin: 600))
            store.dispatch(.delete(id: "i2"))
        }
        #expect(live.map(\.name) == ["put", "del"])
        let put = try JSONDecoder().decode(EntityEvent.self, from: Data(live[0].data.utf8))
        #expect(put.id == "i1" && put.data?["day"] == "2027-05-02" && put.client == nil)

        // A tab that was away catches up on what it missed, without repeats.
        store.dispatch(.move(id: "i1", day: "2027-05-03", startMin: 660))
        let missed = try await b.events("t1abc", after: live[1].id!, count: 1)
        #expect(try JSONDecoder().decode(EntityEvent.self, from: Data(missed[0].data.utf8)).data?["day"] == "2027-05-03")

        // The phone locks and comes back: same address, same tab, nothing lost.
        let port = link.port
        await link.pause()
        #expect(!link.isOn)
        store.dispatch(.update(id: "i1") { $0.title = "Brunch" })
        await link.resume()
        #expect(link.port == port)
        #expect(try await b.events("t1abc", after: missed[0].id!, count: 1)[0].data.contains("Brunch"))

        // A tab from an earlier link reloads instead of guessing.
        #expect(try await b.events("t1abc", after: 5, count: 1)[0].name == "reset")
        await link.stop()
    }

    @Test func files() async throws {
        let b = try await open()
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        let body = Data("--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"../up/Ticket é.png\"\r\nContent-Type: image/png\r\n\r\n".utf8) + png + Data("\r\n--B--\r\n".utf8)
        let (r, d) = try await b.send("/api/t/t1abc/files", "POST", body: body, headers: ["Content-Type": "multipart/form-data; boundary=B"])
        #expect(r.statusCode == 200)
        let a = try JSONDecoder().decode(Attachment.self, from: d)
        #expect(a.name == "Ticket é.png" && a.mime == "image/png" && a.width == 1 && a.size == png.count && a.addedBy == "m1")
        #expect(try await b.send("/api/t/t1abc/files/\(a.id)").1 == png) // before it's on a plan
        _ = try await b.ops("t1abc", [op("f1", .item, "i1", ["attachments": [.object(JSONCoding.object(a))]])])
        let (got, bytes) = try await b.send("/api/t/t1abc/files/\(a.id)?name=x")
        #expect(bytes == png && got.value(forHTTPHeaderField: "Content-Security-Policy")?.hasPrefix("sandbox") == true)
        #expect(store.localFile(a) != nil)
        #expect(try await b.send("/api/t/t1abc/files/nope").0.statusCode == 404)
        var out = b
        out.cookie = nil
        #expect(try await out.send("/api/t/t1abc/files", "POST", body: Data(count: 100_000)).0.statusCode == 413)
        await link.stop()
    }

    @Test func aNewLinkShutsOutTheOldOne() async throws {
        let b = try await open()
        #expect(try await b.send("/api/me").0.statusCode == 200)
        link.renew()
        #expect(try await b.send("/api/me").0.statusCode == 403)
        await link.stop()
        #expect(link.store == nil && !link.isOn && store.onLocalEdit == nil)
        await #expect(throws: (any Error).self) { try await b.send("/api/me") }
    }
}
