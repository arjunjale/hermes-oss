import Foundation
import HermesCore

/// Server trips saved whole on the device (plans, bookings, people, files), so they open and can
/// be edited without the server, plus each trip's queue of edits that haven't reached it yet.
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

    /// Every trip saved here, by slug.
    public func slugs() -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return all.filter { $0.hasSuffix(".json") && !$0.hasSuffix(".ops.json") && $0 != "me.json" }.map { String($0.dropLast(5)) }.sorted()
    }

    public func has(_ slug: String) -> Bool { FileManager.default.fileExists(atPath: file(slug, ".json").path) }

    /// Forgets one trip. Its files stay until `clear`: another trip may have the same ones.
    public func remove(_ slug: String) {
        for ext in [".json", ".ops.json"] { try? FileManager.default.removeItem(at: file(slug, ext)) }
    }

    // MARK: Attached files, by their sha256 as on the server

    private func fileURL(_ a: Attachment) -> URL {
        let id = a.id.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let name = a.name.replacingOccurrences(of: "/", with: "-")
        return directory.appending(path: "files/\(id.isEmpty ? "x" : id)/\(name.isEmpty || name.allSatisfy { $0 == "." } ? "file" : name)")
    }

    /// An attachment's file, if it's saved here.
    public func savedFile(_ a: Attachment) -> URL? {
        let url = fileURL(a)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @discardableResult
    public func saveFile(_ data: Data, for a: Attachment) throws -> URL {
        let url = fileURL(a)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    // MARK: Keeping up with the server

    /// Saves the server's current version of a trip nobody has open here, edits still waiting to
    /// be sent on top. Returns false when the server says there's no such trip (any more);
    /// throws when it can't be asked.
    public func update(_ slug: String, from api: APIClient) async throws -> Bool {
        var snap: TripSnapshot
        do { snap = try await api.tripState(slug) } catch let e as APIError where e.status == 404 { return false }
        let waiting = loadQueue(slug: slug)
        if !waiting.isEmpty { snap.state = TripStore.applyQueued(waiting, to: snap.state) }
        if snap.slug.isEmpty { snap.slug = slug }
        save(snap)
        if snap.slug != slug, has(snap.slug) { // renamed on the server
            if !waiting.isEmpty { saveQueue(waiting + loadQueue(slug: snap.slug), slug: snap.slug) }
            remove(slug)
        }
        return true
    }

    /// Downloads a trip's files that aren't saved here yet, on Wi-Fi, if you may download them.
    /// What can't be fetched now waits for the next time.
    public func updateFiles(_ slug: String, from api: APIClient) async {
        guard let snap = load(slug: slug), snap.me.can.download else { return }
        for a in snap.state.items.values.flatMap({ $0.attachments ?? [] }) where savedFile(a) == nil {
            if Task.isCancelled { return }
            guard let data = try? await api.file(slug: snap.slug, sha: a.id, ahead: true) else { continue }
            _ = try? saveFile(data, for: a)
        }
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
