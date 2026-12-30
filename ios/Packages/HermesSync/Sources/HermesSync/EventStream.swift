import Foundation
import HermesCore

/// One Server-Sent Event from GET /api/t/{slug}/events.
public struct ServerEvent: Sendable, Equatable {
    public var name: String // put | del | presence | reset | ping
    public var id: Int?
    public var data: String
}

/// The body of a `put` or `del` event.
public struct EntityEvent: Decodable, Sendable {
    public var kind: EntityKind
    public var id: String
    public var data: JSONObject?
    public var by: String?
    public var client: String?
    public var op: String?
}

/// Parses an SSE byte stream into events (the text/event-stream format: `event:`, `id:`,
/// `data:` lines, a blank line ends an event, `:` lines are comments).
public struct SSEParser: Sendable {
    private var name = ""
    private var id: Int?
    private var data: [String] = []
    private var line: [UInt8] = []

    public init() {}

    /// Feeds one byte; returns an event when one completes.
    public mutating func feed(_ byte: UInt8) -> ServerEvent? {
        if byte == UInt8(ascii: "\r") { return nil }
        if byte != UInt8(ascii: "\n") {
            line.append(byte)
            return nil
        }
        let text = String(decoding: line, as: UTF8.self)
        line.removeAll(keepingCapacity: true)
        if text.isEmpty {
            defer { name = ""; id = nil; data = [] }
            if data.isEmpty && name.isEmpty { return nil }
            return ServerEvent(name: name.isEmpty ? "message" : name, id: id, data: data.joined(separator: "\n"))
        }
        if text.hasPrefix(":") { return nil }
        let field: Substring, value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            var v = text[text.index(after: colon)...]
            if v.hasPrefix(" ") { v = v.dropFirst() }
            value = v
        } else {
            field = Substring(text)
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": data.append(String(value))
        case "id": id = Int(value)
        default: break
        }
        return nil
    }
}

extension APIClient {
    /// The live stream of a trip's changes, resuming after `after` (the last seq seen).
    /// Ends when the connection drops; the caller reconnects.
    public func events(slug: String, client: String, after: Int) -> AsyncThrowingStream<ServerEvent, Error> {
        var r = request("/api/t/\(slug)/events", query: ["client": client, "after": String(after)])
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 90 // the server pings every 25 s
        let request = r
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
                    guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
                    if !(200..<300).contains(http.statusCode) {
                        var body = Data()
                        for try await b in bytes.prefix(2048) { body.append(b) }
                        try APIClient.check(http, body)
                        throw APIError.http(status: http.statusCode, message: "Live updates failed")
                    }
                    continuation.yield(ServerEvent(name: "open", id: nil, data: ""))
                    var parser = SSEParser()
                    for try await byte in bytes {
                        if let e = parser.feed(byte) { continuation.yield(e) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
