import Foundation
import Observation
import HermesCore

/// One open trip: its state, who you are on it, and live sync with the server.
///
/// Mirrors SyncStore in design/src/sync.ts. Every edit applies locally at once (optimistic),
/// is diffed into per-entity field patches and POSTed as ops; the server applies them,
/// logs them and streams every change to every open client over SSE, which resumes from the
/// last seq after a reconnect. Undo only reverts this device's own edits.
///
/// Offline: the trip is cached on disk after every change, and ops that couldn't be sent wait
/// in a queue (also on disk) and go out when the connection is back. Op ids are made here,
/// so resending is harmless.
///
/// A local trip has no server at all: it lives in LocalTrips on this phone and is saved
/// after every change.
@MainActor
@Observable
public final class TripStore {
    public enum Connection: Sendable, Equatable { case live, connecting, offline }
    public enum Mode: Sendable, Equatable {
        case server, demo
        /// On this phone only (LocalTrips).
        case local
    }

    public private(set) var state: TripState
    public private(set) var me: TripMe
    public private(set) var slug: String
    public private(set) var site: JSONObject
    public private(set) var conn: Connection
    /// Member ids connected right now.
    public private(set) var online: [String] = []
    public private(set) var canUndo = false
    public private(set) var canRedo = false
    /// A short message to show briefly ("Not saved: ...").
    public var toast: String?
    /// The message is about an edit you can take back.
    public private(set) var toastUndo = false
    /// Set when the server says we're signed out; the app shows sign-in.
    public private(set) var signedOut = false
    /// Edits waiting to reach the server.
    public var pendingCount: Int { queue.count }

    public let mode: Mode
    public let clientId = "c" + String(UInt64.random(in: 0..<UInt64(1) << 41), radix: 36)

    @ObservationIgnored private let api: APIClient?
    @ObservationIgnored private let cache: TripCache?
    @ObservationIgnored private let local: LocalTrips?
    @ObservationIgnored private var seq: Int
    @ObservationIgnored private var past: [[Change]] = []
    @ObservationIgnored private var future: [[Change]] = []
    @ObservationIgnored private var coalesce: (key: String, at: Date)?
    @ObservationIgnored private var queue: [Op] = []
    @ObservationIgnored private var pending: [String: Int] = [:]
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var retry = 0
    /// Why the server turned down edits since `replace` last looked.
    @ObservationIgnored private var refusals: [String] = []
    /// A local trip that was deleted or moved to a server: never save it again.
    @ObservationIgnored private var discarded = false
    @ObservationIgnored private var active = false
    /// Told about every edit made here to a local trip, so a computer linked to it sees it too
    /// (Link/TripLink.swift). nil changes: something else about the trip changed (who you are on it).
    @ObservationIgnored var onLocalEdit: (([Change]?) -> Void)?

    private static let maxHistory = 200

    // MARK: - Opening

    /// A trip from the server. Shows the cached copy at once if there is one, then catches up.
    public init(api: APIClient, slug: String, cache: TripCache? = nil, initial: TripSnapshot? = nil) {
        self.api = api
        self.cache = cache
        self.local = nil
        self.mode = .server
        let cached = initial ?? cache?.load(slug: slug)
        self.slug = cached?.slug.isEmpty == false ? cached!.slug : slug
        self.state = cached?.state ?? TripState(trip: Trip(id: "", name: "", startDate: "", endDate: "", tz: "UTC"))
        self.me = cached?.me ?? TripMe(email: "", memberId: "", role: "viewer", can: Caps())
        self.site = cached?.site ?? [:]
        self.seq = cached?.seq ?? 0
        self.conn = .connecting
        self.queue = cache?.loadQueue(slug: slug) ?? []
        for op in queue { pending["\(op.kind.rawValue):\(op.entity)", default: 0] += 1 }
    }

    /// The offline demo trip: edits stay on this device.
    public init(demo state: TripState, me: TripMe) {
        self.api = nil
        self.cache = nil
        self.local = nil
        self.mode = .demo
        self.slug = "demo"
        self.state = state
        self.me = me
        self.site = [:]
        self.seq = 0
        self.conn = .live
    }

    /// A trip on this phone. Every change is saved to `storage`.
    public init(local saved: LocalTrips.Saved, storage: LocalTrips) {
        self.api = nil
        self.cache = nil
        self.local = storage
        self.mode = .local
        self.slug = saved.id
        self.state = saved.state
        self.me = TripMe(email: "", memberId: saved.me, role: "admin", can: .local)
        self.site = [:]
        self.seq = 0
        self.conn = .live
    }

    /// Whether there's anything to show yet (a cached or loaded trip).
    public var isLoaded: Bool { !state.trip.id.isEmpty }

    /// Start syncing: send anything queued, load the trip fresh and follow live changes.
    public func start() async {
        guard mode == .server, !active else { return }
        active = true
        if !queue.isEmpty { await flush() }
        await reload()
    }

    /// Whether the trip is open on screen (and following the server).
    public var isActive: Bool { active }

    /// Sends what's waiting and saves the server's current version, without opening the trip.
    public func catchUp() async {
        guard mode == .server, !active else { return }
        if !queue.isEmpty { await flush() }
        await reload()
    }

    /// Stop the live stream (the app went to the background). Queued edits stay queued.
    public func stop() {
        saveNow()
        active = false
        streamTask?.cancel()
        streamTask = nil
        if mode == .server { conn = .offline }
    }

    // MARK: - Editing

    public var memberId: String { me.memberId }
    public var can: Caps { me.can }

    /// Applies an edit locally and sends it. Refused (with a message) if you may not make it.
    public func dispatch(_ a: Action) {
        let own: Bool = if case .updateMember(let id, _, _) = a { id == me.memberId && !id.isEmpty } else { false }
        let isVote: Bool = if case .vote = a { true } else { false }
        let isTrip: Bool = if case .updateTrip = a { true } else { false }
        guard can.edit || (isVote && can.vote) || (isTrip && can.manageTrip) || own else {
            show(readOnlyMessage)
            return
        }
        let prev = state
        let next = applyAction(prev, a)
        if next == prev { return }
        let changes = diff(prev, next)
        if changes.isEmpty { return }
        if toastUndo { show(nil) } // its Undo would take back this edit instead
        let now = Date()
        let key = a.coalesceKey
        if let key, let c = coalesce, c.key == key, now.timeIntervalSince(c.at) < 1.5, var last = past.popLast() {
            // Typing in a field: one undo step for the whole burst.
            for ch in changes {
                if let i = last.firstIndex(where: { $0.kind == ch.kind && $0.id == ch.id }) {
                    last[i].after = ch.after
                } else {
                    last.append(ch)
                }
            }
            past.append(last)
        } else {
            past.append(changes)
            if past.count > Self.maxHistory { past.removeFirst(past.count - Self.maxHistory) }
        }
        coalesce = key.map { ($0, now) }
        future = []
        send(changes)
        state = next
        canUndo = true
        canRedo = false
        saveCache()
    }

    public func undo() {
        guard let entry = past.popLast() else { return }
        state = applyChanges(entry, before: true)
        future.append(entry)
        canUndo = !past.isEmpty
        canRedo = true
        coalesce = nil
        saveCache()
    }

    public func redo() {
        guard let entry = future.popLast() else { return }
        state = applyChanges(entry, before: false)
        past.append(entry)
        canUndo = true
        canRedo = !future.isEmpty
        saveCache()
    }

    private func applyChanges(_ changes: [Change], before: Bool) -> TripState {
        var s = state
        var applied: [Change] = []
        for c in before ? changes.reversed() : changes {
            let cur = entityJSON(s, c.kind, c.id)
            let target = before ? c.before : c.after
            s = setEntity(s, c.kind, c.id, target)
            applied.append(Change(kind: c.kind, id: c.id, before: cur, after: target))
        }
        send(applied)
        return s
    }

    public var readOnlyMessage: String {
        switch me.can.readOnlyReason {
        case "paused": "Editing is paused for now."
        case "locked": "This trip is locked; only trip admins can change it."
        default: "You have view-only access to this trip."
        }
    }

    /// `undo` offers to take back the edit the message is about.
    public func show(_ message: String?, undo: Bool = false) {
        toast = message
        toastUndo = undo && message != nil
        toastTask?.cancel()
        guard let message else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undo ? 7 : 4))
            if self?.toast == message { self?.toast = nil }
        }
    }

    // MARK: - Sending

    private func key(_ kind: EntityKind, _ entity: String) -> String { "\(kind.rawValue):\(entity)" }

    private func send(_ changes: [Change]) {
        guard mode == .server else {
            onLocalEdit?(changes)
            return
        }
        for c in changes {
            guard let op = toOp(c) else { continue }
            queue.append(op)
            pending[key(op.kind, op.entity), default: 0] += 1
        }
        cache?.saveQueue(queue, slug: slug)
        scheduleFlush(after: .milliseconds(40))
    }

    private func scheduleFlush(after delay: Duration) {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    /// Settles one in-flight op; returns how many are still in flight for that entity.
    @discardableResult
    private func settle(_ kind: EntityKind, _ entity: String) -> Int {
        let k = key(kind, entity)
        let n = (pending[k] ?? 1) - 1
        if n > 0 { pending[k] = n } else { pending[k] = nil }
        return n
    }

    private func flush() async {
        flushTask = nil
        guard let api, !queue.isEmpty else { return }
        let batch = Array(queue.prefix(100))
        do {
            let results = try await api.sendOps(slug, client: clientId, ops: batch)
            unqueue(batch)
            retry = 0
            let byId = Dictionary(batch.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var rejected = 0
            for r in results {
                guard let op = byId[r.id] else { continue }
                if r.error != nil || r.dup == true { settle(op.kind, op.entity) } // no event will come for these
                if let e = r.error {
                    rejected += 1
                    refusals.append(e)
                    show("Not saved: \(e)")
                }
            }
            if rejected > 0 { await reload() }
            if conn == .offline && active { conn = .connecting }
        } catch APIError.notSignedIn {
            signedOut = true
            conn = .offline
        } catch let e as APIError where (e.status ?? 500) < 500 && e.status != 429 && e.status != nil {
            // Refused as a whole (e.g. no longer allowed): drop it and show the truth.
            unqueue(batch)
            batch.forEach { settle($0.kind, $0.entity) }
            refusals.append(e.localizedDescription)
            show(e.localizedDescription)
            await reload()
            return
        } catch {
            // Network trouble: keep the ops (same ids, so retries are safe) and try again.
            conn = .offline
            retry += 1
            scheduleFlush(after: .seconds(min(15, 1 << min(retry, 4))))
            return
        }
        if !queue.isEmpty { scheduleFlush(after: .milliseconds(40)) }
    }

    /// Takes sent edits off the queue. By id, since another send may have finished in the meantime:
    /// the front of the queue can already be edits made after these.
    private func unqueue(_ batch: [Op]) {
        let sent = Set(batch.map(\.id))
        queue.removeAll { sent.contains($0.id) }
        cache?.saveQueue(queue, slug: slug)
    }

    /// Sends everything that's waiting. Throws when the server can't be reached; what's left
    /// stays queued.
    private func sendAll() async throws {
        while let next = queue.first?.id {
            flushTask?.cancel()
            await flush()
            if signedOut { throw APIError.notSignedIn }
            if queue.contains(where: { $0.id == next }) { throw APIError.offline("Can't reach the server.") }
        }
    }

    /// The server's copy as it is this minute, after sending what's waiting here. Throws when it
    /// can't be reached.
    public func fresh() async throws -> TripSnapshot {
        guard let api, mode == .server else { throw APIError.offline("This trip isn't on a server.") }
        try await sendAll()
        take(try await api.tripState(slug))
        return snapshot
    }

    /// Makes the trip say what `target` says and waits until the server has it. It's one edit, so
    /// one Undo takes it back. Returns what the server turned down.
    public func replace(with target: TripState) async throws -> [String] {
        let changes = diff(state, target)
        guard !changes.isEmpty else { return [] }
        refusals = []
        past.append(changes)
        future = []
        coalesce = nil
        canUndo = true
        canRedo = false
        send(changes)
        state = target
        saveNow()
        try await sendAll()
        return refusals
    }

    // MARK: - Receiving

    private func take(_ snap: TripSnapshot) {
        pending = [:]
        for op in queue { pending[key(op.kind, op.entity), default: 0] += 1 }
        // Edits still waiting to be sent stay visible on top of the fresh copy.
        state = queue.isEmpty ? snap.state : Self.applyQueued(queue, to: snap.state)
        me = snap.me
        slug = snap.slug.isEmpty ? slug : snap.slug
        site = snap.site
        seq = snap.seq
        signedOut = false
        saveCache()
    }

    /// Re-reads the whole trip (after a rejected change, a role change, or a long absence).
    public func reload() async {
        guard let api else { return }
        do {
            take(try await api.tripState(slug))
            if active { connect() }
        } catch APIError.notSignedIn {
            signedOut = true
            conn = .offline
        } catch let e as APIError where e.status == 404 && isLoaded {
            conn = .offline // nothing to reconnect to
            if active { show("This trip isn't on the server any more. Your copy stays on this phone.") }
        } catch {
            conn = .offline
            if !isLoaded { show(error.localizedDescription) } else if active { show("Offline: showing your saved copy.") }
            if active { scheduleReconnect() }
        }
    }

    nonisolated static func applyQueued(_ ops: [Op], to s: TripState) -> TripState {
        var s = s
        for op in ops {
            if op.delete == true {
                s = setEntity(s, op.kind, op.entity, nil)
            } else {
                var obj = entityJSON(s, op.kind, op.entity) ?? [:]
                for (k, v) in op.patch ?? [:] { if v.isNull { obj[k] = nil } else { obj[k] = v } }
                s = setEntity(s, op.kind, op.entity, obj)
            }
        }
        return s
    }

    private func connect() {
        streamTask?.cancel()
        guard let api else { return }
        let after = seq
        streamTask = Task { [weak self, slug, clientId] in
            do {
                for try await event in api.events(slug: slug, client: clientId, after: after) {
                    guard let self, !Task.isCancelled else { return }
                    self.handle(event)
                }
                guard let self, !Task.isCancelled else { return }
                self.conn = .connecting
                self.scheduleReconnect()
            } catch APIError.notSignedIn {
                guard let self, !Task.isCancelled else { return }
                self.signedOut = true
                self.conn = .offline
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.conn = .offline
                self.scheduleReconnect()
            }
        }
    }

    private func scheduleReconnect() {
        guard active else { return }
        retry += 1
        let delay = min(15, 1 << min(retry, 4))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.active, self.conn != .live else { return }
            if !self.queue.isEmpty { await self.flush() }
            if self.isLoaded && self.seq > 0 { self.connect() } else { await self.reload() }
        }
    }

    private func handle(_ e: ServerEvent) {
        switch e.name {
        case "open":
            conn = .live
            retry = 0
        case "put", "del":
            if let id = e.id { seq = max(seq, id) }
            guard let d = try? JSONDecoder().decode(EntityEvent.self, from: Data(e.data.utf8)) else { return }
            if d.client == clientId && settle(d.kind, d.id) > 0 { return } // newer local edits in flight
            state = setEntity(state, d.kind, d.id, e.name == "del" ? nil : d.data)
            saveCache()
        case "presence":
            struct P: Decodable { var online: [String]? }
            online = (try? JSONDecoder().decode(P.self, from: Data(e.data.utf8)))?.online ?? []
        case "reset":
            Task { await reload() }
        default:
            break
        }
    }

    // MARK: - Cache

    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private func saveCache() {
        if let local, mode == .local {
            saveTask?.cancel()
            guard !discarded else { return }
            let saved = LocalTrips.Saved(state: state, me: me.memberId)
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                local.save(saved)
            }
            return
        }
        guard let cache, mode == .server, !discarded else { return }
        saveTask?.cancel()
        let snap = snapshot
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            cache.save(snap)
        }
    }

    private var snapshot: TripSnapshot { TripSnapshot(state: state, me: me, seq: seq, slug: slug, site: site) }

    /// Saves the trip on this phone now (before closing it, sharing it or leaving the app).
    public func saveNow() {
        guard !discarded, isLoaded else { return }
        saveTask?.cancel()
        if mode == .local { local?.save(LocalTrips.Saved(state: state, me: me.memberId)) }
        if mode == .server { cache?.save(snapshot) }
    }

    // MARK: - Local trips

    /// The trip was deleted from this phone (or moved to or from a server): stop saving it.
    public func discard() {
        discarded = true
        saveTask?.cancel()
    }

    /// Who you are on a local trip: whose votes you cast and whose plans you add.
    public func setMe(_ memberId: String) {
        guard mode == .local else { return }
        me.memberId = memberId
        saveNow()
        onLocalEdit?(nil)
    }

    /// Applies an edit made on a linked computer to this local trip. It isn't yours to undo here:
    /// undo takes back only what this phone did, as with anyone else's edits. Returns what the
    /// edit touched as it now is (nil when it was deleted); throws a sentence if it's refused.
    func applyLinked(_ op: Op) throws -> JSONObject? {
        guard mode == .local, !discarded else { throw LinkedEditError("This trip isn't on the phone any more.") }
        let after = try linkedEdit(op, to: state, me: me.memberId)
        state = setEntity(state, op.kind, op.entity, after)
        saveCache()
        return entityJSON(state, op.kind, op.entity)
    }

    /// Keeps a file for a plan on this phone (local trips).
    public func addLocalFile(_ data: Data, name: String, mime: String, width: Int? = nil, height: Int? = nil) throws -> Attachment {
        guard let local else { throw APIError.offline("Files need a Hermes server.") }
        return try local.addFile(trip: slug, data: data, name: name, mime: mime, by: me.memberId, width: width, height: height)
    }

    /// An attachment's file: the one on this phone, else the server's, which is then kept here.
    public func file(_ a: Attachment) async throws -> URL {
        if let mine = localFile(a) { return mine }
        guard let api, let cache else { throw APIError.offline("That file isn't on this phone.") }
        return try cache.saveFile(try await api.file(slug: slug, sha: a.id), for: a)
    }

    /// Adds a file to a server trip, and keeps it here too.
    public func upload(_ data: Data, name: String, mime: String) async throws -> Attachment {
        guard let api else { throw APIError.offline("Files need a Hermes server.") }
        let a = try await api.upload(slug: slug, data: data, filename: name, mime: mime)
        _ = try? cache?.saveFile(data, for: a)
        return a
    }

    /// Where this phone keeps an attachment's file, if it's here.
    public func localFile(_ a: Attachment) -> URL? {
        if mode == .server { return cache?.savedFile(a) }
        guard let local else { return nil }
        let url = local.fileURL(trip: slug, attachment: a)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A file of this local trip by its id alone (just uploaded, and not on a plan yet).
    func localFile(id: String) -> URL? { local?.anyFile(trip: slug, id: id) }

    // MARK: - Server calls that aren't edits

    public var client: APIClient? { api }
}
