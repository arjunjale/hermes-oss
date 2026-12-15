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
    /// A local trip that was deleted or moved to a server: never save it again.
    @ObservationIgnored private var discarded = false
    @ObservationIgnored private var active = false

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

    public func show(_ message: String?) {
        toast = message
        toastTask?.cancel()
        guard let message else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.toast == message { self?.toast = nil }
        }
    }

    // MARK: - Sending

    private func key(_ kind: EntityKind, _ entity: String) -> String { "\(kind.rawValue):\(entity)" }

    private func send(_ changes: [Change]) {
        guard mode == .server else { return }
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
            queue.removeFirst(min(batch.count, queue.count))
            cache?.saveQueue(queue, slug: slug)
            retry = 0
            let byId = Dictionary(batch.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var rejected = 0
            for r in results {
                guard let op = byId[r.id] else { continue }
                if r.error != nil || r.dup == true { settle(op.kind, op.entity) } // no event will come for these
                if let e = r.error {
                    rejected += 1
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
            queue.removeFirst(min(batch.count, queue.count))
            cache?.saveQueue(queue, slug: slug)
            batch.forEach { settle($0.kind, $0.entity) }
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

    // MARK: - Receiving

    /// Re-reads the whole trip (after a rejected change, a role change, or a long absence).
    public func reload() async {
        guard let api else { return }
        do {
            let snap = try await api.tripState(slug)
            pending = [:]
            for op in queue { pending[key(op.kind, op.entity), default: 0] += 1 }
            var s = snap.state
            // Edits still waiting to be sent stay visible on top of the fresh copy.
            if !queue.isEmpty { s = Self.applyQueued(queue, to: s) }
            state = s
            me = snap.me
            slug = snap.slug.isEmpty ? slug : snap.slug
            site = snap.site
            seq = snap.seq
            signedOut = false
            saveCache()
            if active { connect() }
        } catch APIError.notSignedIn {
            signedOut = true
            conn = .offline
        } catch {
            conn = .offline
            if isLoaded { show("Offline: showing your saved copy.") } else { show(error.localizedDescription) }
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
        guard let cache, mode == .server else { return }
        saveTask?.cancel()
        let snap = TripSnapshot(state: state, me: me, seq: seq, slug: slug, site: site)
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            cache.save(snap)
        }
    }

    /// Saves a local trip now (before closing it or sharing it).
    public func saveNow() {
        guard let local, mode == .local else { return }
        saveTask?.cancel()
        guard !discarded else { return }
        local.save(LocalTrips.Saved(state: state, me: me.memberId))
    }

    // MARK: - Local trips

    /// The trip was deleted from this phone (or moved to a server): stop saving it.
    public func discardLocal() {
        discarded = true
        saveTask?.cancel()
    }

    /// Who you are on a local trip: whose votes you cast and whose plans you add.
    public func setMe(_ memberId: String) {
        guard mode == .local else { return }
        me.memberId = memberId
        saveNow()
    }

    /// Keeps a file for a plan on this phone (local trips).
    public func addLocalFile(_ data: Data, name: String, mime: String, width: Int? = nil, height: Int? = nil) throws -> Attachment {
        guard let local else { throw APIError.offline("Files need a Hermes server.") }
        return try local.addFile(trip: slug, data: data, name: name, mime: mime, by: me.memberId, width: width, height: height)
    }

    /// Where a local trip keeps an attachment's file, if it's here.
    public func localFile(_ a: Attachment) -> URL? {
        guard let local else { return nil }
        let url = local.fileURL(trip: slug, attachment: a)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Server calls that aren't edits

    public var client: APIClient? { api }
}
