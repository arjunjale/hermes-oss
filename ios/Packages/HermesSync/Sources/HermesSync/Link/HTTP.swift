import Foundation
import Network

// A small HTTP/1.1 server, just enough for one web app on the local network: requests with a
// Content-Length, keep-alive, and streamed answers (Server-Sent Events).

struct HTTPRequest: Sendable, Equatable {
    var method = "GET"
    /// Percent-decoded, without the query.
    var path = "/"
    var query: [String: String] = [:]
    /// Names in lower case.
    var headers: [String: String] = [:]
    var body = Data()

    func cookie(_ name: String) -> String? {
        for pair in (headers["cookie"] ?? "").split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces) == name { return kv[1].trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// The value of `key=value&...`, as in a query or a submitted form.
    static func form(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in s.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            }
            out[kv[0]] = kv.count > 1 ? kv[1] : ""
        }
        return out
    }
}

struct HTTPResponse: Sendable {
    enum Body: Sendable {
        case data(Data)
        /// Sent as it comes, until the stream or the connection ends.
        case stream(AsyncStream<Data>)
    }

    var status = 200
    var headers: [String: String] = [:]
    var body = Body.data(Data())

    static let reasons = [200: "OK", 204: "No Content", 303: "See Other", 400: "Bad Request", 403: "Forbidden", 404: "Not Found",
                          405: "Method Not Allowed", 411: "Length Required", 413: "Content Too Large", 415: "Unsupported Media Type",
                          429: "Too Many Requests", 431: "Request Header Fields Too Large", 500: "Internal Server Error",
                          503: "Service Unavailable"]

    /// The status line and headers. A line break in a value would start a new header: drop it.
    func head(keepAlive: Bool) -> Data {
        var h = headers
        if case .data(let d) = body { h["Content-Length"] = String(d.count) }
        h["Connection"] = keepAlive ? "keep-alive" : "close"
        var s = "HTTP/1.1 \(status) \(Self.reasons[status] ?? "")\r\n"
        for (k, v) in h.sorted(by: { $0.key < $1.key }) {
            s += "\(k): \(v.filter { !$0.isNewline })\r\n"
        }
        return Data((s + "\r\n").utf8)
    }
}

struct HTTPError: Error, Equatable {
    var status: Int
}

enum HTTPParser {
    static let maxHead = 32 << 10

    /// Takes a request's line and headers off the front of `buffer` once they're all there.
    static func head(_ buffer: inout Data) throws -> HTTPRequest? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > maxHead { throw HTTPError(status: 431) }
            return nil
        }
        guard end.lowerBound - buffer.startIndex <= maxHead else { throw HTTPError(status: 431) }
        guard let text = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { throw HTTPError(status: 400) }
        buffer = Data(buffer[end.upperBound...])
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), first[1].hasPrefix("/") else { throw HTTPError(status: 400) }
        var r = HTTPRequest(method: String(first[0]))
        let target = first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard let path = String(target[0]).removingPercentEncoding else { throw HTTPError(status: 400) }
        r.path = path
        if target.count > 1 { r.query = HTTPRequest.form(String(target[1])) }
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw HTTPError(status: 400) }
            let name = line[..<colon].lowercased()
            // Two different lengths, or a length and chunks, is how requests get smuggled.
            if name == "content-length", r.headers[name] != nil { throw HTTPError(status: 400) }
            r.headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return r
    }

    /// How long the body is. Browsers always say; a chunked body is refused.
    static func length(_ r: HTTPRequest) throws -> Int {
        if r.headers["transfer-encoding"] != nil { throw HTTPError(status: 411) }
        guard let s = r.headers["content-length"] else { return 0 }
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(s) else { throw HTTPError(status: 400) }
        return n
    }

    struct Part: Equatable {
        var filename: String
        var mime: String
        var data: Data
    }

    /// The first file in a multipart/form-data body.
    static func file(in body: Data, contentType: String) -> Part? {
        guard contentType.lowercased().hasPrefix("multipart/form-data"), let b = parameter("boundary", in: contentType), !b.isEmpty else { return nil }
        let open = Data("--\(b)\r\n".utf8), close = Data("\r\n--\(b)".utf8), blank = Data("\r\n\r\n".utf8)
        var at = body.startIndex
        while let start = body.range(of: open, in: at..<body.endIndex),
              let head = body.range(of: blank, in: start.upperBound..<body.endIndex) {
            // An empty file's closing boundary starts with the blank line's own line break.
            guard let end = body.range(of: close, in: (head.upperBound - 2)..<body.endIndex) else { return nil }
            let lines = String(decoding: body[start.upperBound..<head.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            func header(_ name: String) -> String? {
                lines.first { $0.lowercased().hasPrefix(name + ":") }.map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
            }
            if let d = header("content-disposition"), let name = parameter("filename", in: d) {
                let data = end.lowerBound > head.upperBound ? Data(body[head.upperBound..<end.lowerBound]) : Data()
                return Part(filename: name, mime: header("content-type") ?? "", data: data)
            }
            at = end.lowerBound + 2
        }
        return nil
    }

    /// `name=value` or `name="value"` in a header.
    private static func parameter(_ name: String, in header: String) -> String? {
        for piece in header.split(separator: ";").dropFirst() {
            let kv = piece.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == name else { continue }
            let v = kv[1].trimmingCharacters(in: .whitespaces)
            // Browsers write a quote in a file name as %22.
            return v.hasPrefix("\"") && v.hasSuffix("\"") && v.count > 1 ? String(v.dropFirst().dropLast()).replacingOccurrences(of: "%22", with: "\"") : v
        }
        return nil
    }
}

/// What the server serves.
protocol HTTPApp: Sendable {
    /// The largest body to accept for this request (its `body` is still empty).
    func bodyLimit(_ head: HTTPRequest) async -> Int
    func respond(to r: HTTPRequest) async -> HTTPResponse
}

/// One browser connection: requests one after another, until it closes.
private actor HTTPConnection {
    private let conn: NWConnection
    private var buffer = Data()

    init(_ conn: NWConnection) { self.conn = conn }

    func run(_ app: any HTTPApp) async {
        defer { conn.cancel() }
        do {
            while true {
                // The first request comes at once; between requests a browser may wait a while.
                guard var r = try await head() else { return }
                let length = try HTTPParser.length(r)
                guard await length <= app.bodyLimit(r) else { throw HTTPError(status: 413) }
                if r.headers["expect"]?.lowercased() == "100-continue" { try await send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)) }
                while buffer.count < length {
                    guard let more = try await receive(within: 30) else { return }
                    buffer.append(more)
                }
                r.body = Data(buffer.prefix(length))
                buffer = Data(buffer.dropFirst(length))

                let answer = await app.respond(to: r)
                let keep = r.headers["connection"]?.lowercased() != "close"
                switch answer.body {
                case .data(let d):
                    try await send(answer.head(keepAlive: keep) + (r.method == "HEAD" ? Data() : d))
                    if !keep { return }
                case .stream(let chunks):
                    try await send(answer.head(keepAlive: false))
                    await pump(chunks)
                    return
                }
            }
        } catch let e as HTTPError {
            try? await send(HTTPResponse(status: e.status).head(keepAlive: false))
        } catch {
            // The browser went away.
        }
    }

    private func head() async throws -> HTTPRequest? {
        while true {
            if let r = try HTTPParser.head(&buffer) { return r }
            guard let more = try await receive(within: 60) else { return nil }
            buffer.append(more)
        }
    }

    /// Sends chunks until they end or the browser hangs up (which shows as the end of what it sends).
    private func pump(_ chunks: AsyncStream<Data>) async {
        let sending = Task {
            for await c in chunks { try await send(c) }
        }
        let listening = Task {
            while let d = try? await receive(within: nil), !d.isEmpty {}
            sending.cancel()
        }
        _ = await sending.result
        listening.cancel()
        conn.cancel()
    }

    /// The next bytes, or nil at the end. Taking longer than `seconds` closes the connection.
    private func receive(within seconds: Double?) async throws -> Data? {
        let conn = conn
        let timer = seconds.map { s in
            Task {
                try await Task.sleep(for: .seconds(s))
                conn.cancel()
            }
        }
        defer { timer?.cancel() }
        return try await withCheckedThrowingContinuation { c in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 256 << 10) { data, _, _, error in
                if let data, !data.isEmpty { c.resume(returning: data) } else if let error { c.resume(throwing: error) } else { c.resume(returning: nil) }
            }
        }
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            })
        }
    }
}

/// Listens on the local network and hands requests to an app.
actor HTTPServer {
    private let app: any HTTPApp
    private let loopback: Bool
    private let queue = DispatchQueue(label: "hermes.link")
    private var listener: NWListener?
    private var open: [ObjectIdentifier: NWConnection] = [:]
    private static let maxConnections = 60

    /// `loopback`: only this device can connect (tests).
    init(app: any HTTPApp, loopback: Bool = false) { self.app = app; self.loopback = loopback }

    /// Starts on the first free port of `ports` and returns it. `onStop` is called if the system
    /// takes the listener away later.
    func start(ports: [UInt16], onStop: @escaping @Sendable () -> Void) async throws -> UInt16 {
        stop()
        var last: Error = NWError.posix(.EADDRINUSE)
        for p in ports {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.prohibitedInterfaceTypes = [.cellular] // Wi-Fi and your own hotspot, never the phone network
            if loopback { params.requiredInterfaceType = .loopback }
            (params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
            do {
                let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: p) ?? .any)
                let port = try await ready(l, onStop: onStop)
                listener = l
                return port
            } catch {
                last = error
            }
        }
        throw last
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for c in open.values { c.cancel() }
        open = [:]
    }

    private func ready(_ l: NWListener, onStop: @escaping @Sendable () -> Void) async throws -> UInt16 {
        l.newConnectionHandler = { [weak self] c in
            guard let self else { return c.cancel() }
            Task { await self.accept(c) }
        }
        return try await withCheckedThrowingContinuation { c in
            nonisolated(unsafe) var waiting = true // only touched on `queue`
            l.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if waiting { waiting = false; c.resume(returning: l.port?.rawValue ?? 0) }
                case .failed(let e), .waiting(let e):
                    if waiting { waiting = false; l.cancel(); c.resume(throwing: e) } else if case .failed = state { onStop() }
                case .cancelled:
                    if waiting { waiting = false; c.resume(throwing: CancellationError()) }
                default: break
                }
            }
            l.start(queue: queue)
        }
    }

    private func accept(_ c: NWConnection) async {
        guard listener != nil, open.count < Self.maxConnections else { return c.cancel() }
        let id = ObjectIdentifier(c)
        open[id] = c
        c.start(queue: queue)
        await HTTPConnection(c).run(app)
        open[id] = nil
    }
}
