import Foundation
import CryptoKit
import HermesCore

/// Trips that live only on this phone, with no server: one JSON file per trip under
/// Application Support/Hermes/Local, saved after every change, plus the files attached to
/// their plans. Nothing here leaves the device unless you share the trip.
public struct LocalTrips: Sendable {
    public let directory: URL

    public init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appending(path: "Hermes/Local", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// One trip as saved.
    public struct Saved: Codable, Sendable, Identifiable {
        public var state: TripState
        /// The member who is you on this trip ("" when nobody is).
        public var me: String
        public var modified: Date

        public var id: String { state.trip.id }

        public init(state: TripState, me: String, modified: Date = Date()) {
            self.state = state; self.me = me; self.modified = modified
        }
    }

    private func file(_ id: String) -> URL {
        directory.appending(path: safe(id) + ".json")
    }

    private func safe(_ s: String) -> String {
        s.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    /// Every trip on this phone, most recently changed first.
    public func all() -> [Saved] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: $0)) }
            .filter { !$0.id.isEmpty }
            .sorted { $0.modified > $1.modified }
    }

    public func load(_ id: String) -> Saved? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// Saving a trip nobody changed keeps the time it was last changed.
    public func save(_ s: Saved) {
        if let was = load(s.id), was.state == s.state, was.me == s.me { return }
        guard !s.id.isEmpty, let data = try? JSONCoding.encoder.encode(s) else { return }
        try? data.write(to: file(s.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Removes the trip and its files.
    public func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(id))
        try? FileManager.default.removeItem(at: filesDirectory(id))
    }

    /// Makes a trip of its own here out of a server trip's saved copy: everything in it, with
    /// nothing tying it to the server. Files come along if they're saved and you may download
    /// them; `missing` counts the ones that don't. `name` gives it another name.
    @discardableResult
    public func adopt(_ s: TripSnapshot, from cache: TripCache, name: String? = nil) -> (saved: Saved, missing: Int) {
        var state = s.state
        var missing = 0
        state.trip.id = newID("t")
        if let name { state.trip.name = name }
        for (id, it) in state.items {
            guard let files = it.attachments, !files.isEmpty else { continue }
            let kept = files.filter { a in
                guard s.me.can.download, let from = cache.savedFile(a) else { return false }
                let to = fileURL(trip: state.trip.id, attachment: a)
                try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: from, to: to)
                return FileManager.default.fileExists(atPath: to.path)
            }
            missing += files.count - kept.count
            state.items[id]?.attachments = kept.isEmpty ? nil : kept
        }
        // "Private" is the server's mark for what it left out; here you can fill it in.
        for id in state.bookings.keys { state.bookings[id]?.isPrivate = nil }
        let me = state.member(s.me.memberId) != nil ? s.me.memberId : state.members.first?.id ?? ""
        let saved = Saved(state: state, me: me)
        save(saved)
        return (saved, missing)
    }

    // MARK: - Attached files

    private func filesDirectory(_ trip: String) -> URL {
        directory.appending(path: "files/\(safe(trip))", directoryHint: .isDirectory)
    }

    /// Where an attachment's file is kept, named for Quick Look.
    public func fileURL(trip: String, attachment a: Attachment) -> URL {
        let name = a.name.replacingOccurrences(of: "/", with: "-")
        return filesDirectory(trip).appending(path: "\(safe(a.id))/\(name.isEmpty ? "file" : name)")
    }

    /// The file kept under an id, whatever it's called.
    func anyFile(trip: String, id: String) -> URL? {
        let dir = filesDirectory(trip).appending(path: safe(id), directoryHint: .isDirectory)
        return try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first
    }

    /// Keeps a file for a plan and describes it the way the server would: its id is the
    /// sha256 of its bytes, so the same file uploaded later keeps its id.
    public func addFile(trip: String, data: Data, name: String, mime: String, by member: String,
                        width: Int? = nil, height: Int? = nil) throws -> Attachment {
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let iso = ISO8601DateFormatter().string(from: Date())
        let a = Attachment(id: sha, name: name, mime: mime, size: data.count, width: width, height: height, addedBy: member, addedAt: iso)
        let url = fileURL(trip: trip, attachment: a)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return a
    }
}

extension Caps {
    /// A trip on this phone: you can do everything except what needs a server.
    public static let local = Caps(edit: true, vote: true, manageTrip: true, managePeople: true, seeAttachments: true,
                                   download: true, seeCosts: true, deleteOthers: true, editBookings: true)
}

/// Colors for people, in the order the server hands them out (server/people.go).
public let memberColors = ["#3b6cf6", "#d9622b", "#1f9d6b", "#a43fd1", "#c2410c", "#0e7490", "#be185d", "#4d7c0f"]
