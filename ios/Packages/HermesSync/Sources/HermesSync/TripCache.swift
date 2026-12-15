import Foundation
import HermesCore

/// Trips saved on the device, so they open offline (on a plane, abroad without data), plus
/// each trip's queue of edits that haven't reached the server yet.
public struct TripCache: Sendable {
    public let directory: URL

    /// One folder per server, under Application Support.
    public init(server: ServerConfig, root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = server.host.replacingOccurrences(of: "/", with: "_") + (server.baseURL.port.map { "_\($0)" } ?? "")
        directory = base.appending(path: "Hermes/\(name)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func file(_ slug: String, _ ext: String) -> URL {
        directory.appending(path: slug.replacingOccurrences(of: "/", with: "_") + ext)
    }

    struct Stored: Codable {
        var state: TripState
        var me: TripMe
        var seq: Int
        var slug: String
        var site: JSONObject
    }

    public func save(_ s: TripSnapshot) {
        let stored = Stored(state: s.state, me: s.me, seq: s.seq, slug: s.slug, site: s.site)
        guard let data = try? JSONCoding.encoder.encode(stored) else { return }
        try? data.write(to: file(s.slug, ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func load(slug: String) -> TripSnapshot? {
        guard let data = try? Data(contentsOf: file(slug, ".json")),
              let s = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        return TripSnapshot(state: s.state, me: s.me, seq: s.seq, slug: s.slug, site: s.site)
    }

    public func saveQueue(_ ops: [Op], slug: String) {
        let url = file(slug, ".ops.json")
        if ops.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONCoding.encoder.encode(ops) {
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    public func loadQueue(slug: String) -> [Op] {
        guard let data = try? Data(contentsOf: file(slug, ".ops.json")) else { return [] }
        return (try? JSONDecoder().decode([Op].self, from: data)) ?? []
    }

    /// The trip list, for opening the app offline.
    public func saveMe(_ me: MeInfo) {
        guard let data = try? JSONCoding.encoder.encode(me) else { return }
        try? data.write(to: directory.appending(path: "me.json"), options: .atomic)
    }

    public func loadMe() -> MeInfo? {
        guard let data = try? Data(contentsOf: directory.appending(path: "me.json")) else { return nil }
        return try? JSONDecoder().decode(MeInfo.self, from: data)
    }

    /// Forget everything for this server (sign out).
    public func clear() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
