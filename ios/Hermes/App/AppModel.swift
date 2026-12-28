import Foundation
import Observation
import HermesCore
import HermesSync

/// A trip in your list: on this phone, or on a Hermes server.
enum TripRef: Hashable, Identifiable {
    case local(String)
    case server(String)

    var id: String {
        switch self {
        case .local(let id): "local:\(id)"
        case .server(let slug): "server:\(slug)"
        }
    }
}

/// A trip that was just added from a file, for the list to show (and open).
struct ImportResult: Identifiable {
    let id = UUID()
    var tripId: String
    var name: String
    var plans: Int
    var ideas: Int
    var people: Int
    var notes: [String]
}

/// A trip that's both on this phone and on the server, where the two don't match.
struct TwoVersions: Identifiable {
    var saved: LocalTrips.Saved
    var server: TripSnapshot
    var comparison: CopyComparison

    var id: String { saved.id }
    var slug: String { server.slug }
}

/// A problem in a sentence for the person.
struct Problem: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The app's top-level state: your trips on this phone, and optionally a Hermes server
/// (who you are there, its trips) for sharing trips live.
@Observable
final class AppModel {
    enum ServerPhase: Equatable {
        /// No server: everything is on this phone.
        case none
        /// The server wants a Cloudflare Access sign-in.
        case signIn
        case ready
    }

    private(set) var server: ServerConfig?
    private(set) var serverPhase: ServerPhase = .none
    /// You on the server, and its trips (cached, so the list shows them offline too).
    private(set) var me: MeInfo?
    private(set) var loading = false
    /// The server's last problem ("offline", ...), shown under the trip list.
    var error: String?
    /// Trips on this phone, most recently changed first.
    private(set) var localTrips: [LocalTrips.Saved] = []
    /// A trip just imported (the list shows what was added and offers to open it).
    var imported: ImportResult?
    /// Why the last import failed, in a sentence.
    var importError: String?
    /// Something the list should say for a moment.
    var notice: String?
    /// Server trips that aren't saved whole on this phone yet.
    private(set) var unsaved = 0
    /// Trips with a copy here and one on the server that don't match, waiting for you to say which
    /// is up to date.
    private(set) var twoVersions: [TwoVersions] = []
    /// Phone copies the server's trip already matches here, with edits still on their way to the
    /// server. The list leaves them out; they're put away once everything has arrived.
    private(set) var settling: Set<String> = []
    /// Phone trips you said are different from one on the server that looks the same.
    private(set) var keptApart: Set<String> = []
    /// A trip the list should open (after it's been put on a server, say).
    var openRequest: TripRef?

    let local = LocalTrips()
    /// Every flight you've been on, whichever trip it was for, or none.
    let flights = FlightBook()
    /// Your pictures of the airports.
    let pictures = AirportPictures()
    /// Notices flights from where the phone is, if you've turned it on.
    let airportWatch = AirportWatch()
    /// Flights from a file that was opened with Hermes, for the flights screen to show.
    var openedFlights: Findings?
    /// The globe is playing flights back, so the screen stays on.
    var playing = false
    /// Editing a trip from a computer on the same Wi-Fi.
    let link = TripLink(loadKeys: { id in
        Keychain.token(for: "link:\(id)").flatMap { try? JSONDecoder().decode(LinkKeys.self, from: Data($0.utf8)) }
    }, saveKeys: { id, keys in
        Keychain.setToken(keys.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }, for: "link:\(id)")
    })
    @ObservationIgnored private var stores: [TripRef: TripStore] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var checking = false
    private(set) var calendarAllowed = CalendarReader.allowed
    /// What you've said about following your calendar; nil if you haven't.
    private var calendarChoice = UserDefaults.standard.object(forKey: "calendarAutoCheck") as? Bool
    private var serverTripNames: [(String, String)] = []
    /// The trip that's open: its copy isn't put away while you're looking at it.
    @ObservationIgnored var onScreen: TripRef?
    @ObservationIgnored private var publishing: String?
    /// Phone copies that were put away, and the server trip each one is now.
    @ObservationIgnored private var movedTo: [String: String] = [:]

    private static let serverKey = "serverURL"
    static let myNameKey = "myName"

    init() {
        if let s = UserDefaults.standard.string(forKey: Self.serverKey), let url = URL(string: s) {
            let config = ServerConfig(baseURL: url, accessToken: Keychain.token(for: url.host ?? s))
            server = config
            serverPhase = .ready
            me = TripCache(server: config).loadMe() // its trips show offline too
        }
        reloadLocal()
        airportWatch.noticed = { [weak self] in self?.flights.notice($0) }
    }

    var api: APIClient? { server.map { APIClient(config: $0) } }
    var cache: TripCache? { server.map { TripCache(server: $0) } }
    var serverReady: Bool { serverPhase == .ready && server != nil }

    // MARK: - Server and sign-in (optional)

    /// Tries a server address. A dev server answers at once; a real one asks for sign-in.
    func connect(to raw: String) async {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = (text.hasPrefix("localhost") || text.hasPrefix("127.") ? "http://" : "https://") + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host != nil else {
            error = "That doesn't look like a web address."
            return
        }
        let config = ServerConfig(baseURL: url, accessToken: Keychain.token(for: url.host!))
        server = config
        serverPhase = .signIn
        UserDefaults.standard.set(url.absoluteString, forKey: Self.serverKey)
        await refresh()
    }

    /// Called by the sign-in page once Cloudflare has set its cookie.
    func signedIn(token: String) async {
        guard var config = server else { return }
        config.accessToken = token
        Keychain.setToken(token, for: config.host)
        server = config
        dropServerStores()
        await refresh()
    }

    /// Server trips with a copy on this phone: what signing out has to decide about.
    var savedServerTrips: Int { cache?.slugs().count ?? 0 }
    /// Whether some of them have changes the server hasn't got.
    var unsentChanges: Bool { cache.map { c in c.slugs().contains { !c.loadQueue(slug: $0).isEmpty } } ?? false }

    /// `keep` turns the phone's copies of the server's trips into trips of their own here
    /// (edits that never reached the server included); otherwise they're removed.
    func signOut(keep: Bool) {
        saving?.cancel()
        dropServerStores() // saves what's open
        if let server {
            let cache = TripCache(server: server)
            if keep { for slug in cache.slugs() { keepCopy(slug, from: cache) } }
            Keychain.setToken(nil, for: server.host)
            cache.clear()
        }
        reloadLocal()
        me = nil
        twoVersions = []
        settling = []
        keptApart = []
        server = server.map { ServerConfig(baseURL: $0.baseURL) }
        serverPhase = server == nil ? .none : .signIn
    }

    /// Forget the server entirely. Trips on this phone stay.
    func forgetServer(keep: Bool) {
        signOut(keep: keep)
        UserDefaults.standard.removeObject(forKey: Self.serverKey)
        server = nil
        serverPhase = .none
        error = nil
    }

    private func dropServerStores() {
        for (ref, s) in stores {
            if case .server = ref { s.stop(); s.discard(); stores[ref] = nil }
        }
    }

    // MARK: - Server trips, saved on this phone

    /// Brings the phone's copies of the server's trips up to date, opened or not, so losing the
    /// server never means losing a trip. One the server no longer has becomes a phone trip.
    private func saveServerTrips() {
        saving?.cancel()
        guard let api, let cache, let me else { return }
        let listed = me.trips.filter { !$0.archived }.map(\.slug)
        unsaved = listed.count { !cache.has($0) }
        saving = Task {
            var gone: [String] = []
            for slug in listed + cache.slugs().filter({ !listed.contains($0) }) {
                if Task.isCancelled { return }
                let ref = TripRef.server(slug)
                if stores[ref]?.isActive == true { continue } // on screen: it keeps itself up to date
                if stores[ref] != nil || !cache.loadQueue(slug: slug).isEmpty { await store(for: ref)?.catchUp() }
                // Offline: nothing to learn, and the copies we have stay.
                guard let there = try? await cache.update(slug, from: api) else { continue }
                if !there { gone.append(slug) }
            }
            if Task.isCancelled { return }
            var kept: [String] = []
            for slug in gone where stores[.server(slug)]?.isActive != true {
                stores[.server(slug)]?.saveNow()
                guard let name = keepCopy(slug, from: cache) else { continue }
                stores[.server(slug)]?.discard()
                stores[.server(slug)] = nil
                cache.remove(slug)
                kept.append(name)
            }
            if !kept.isEmpty {
                reloadLocal()
                notice = "\(ListFormatter.localizedString(byJoining: kept)) \(kept.count == 1 ? "isn't" : "aren't") on \(server?.host ?? "the server") any more. Your copy is on this phone."
            }
            unsaved = listed.count { !cache.has($0) }
            matchCopies()
            followTrips()
            for slug in cache.slugs() { await cache.updateFiles(slug, from: api) }
        }
    }

    /// Makes a phone trip out of the saved copy of a server trip. Returns its name.
    @discardableResult
    private func keepCopy(_ slug: String, from cache: TripCache) -> String? {
        guard let snap = cache.load(slug: slug) else { return nil }
        return local.adopt(snap, from: cache).saved.state.trip.name
    }

    /// Makes a trip of its own on this phone from a server trip, which stays where it is.
    func copyToPhone(_ slug: String) {
        guard let cache else { return }
        stores[.server(slug)]?.saveNow()
        guard let snap = cache.load(slug: slug) else {
            notice = "That trip isn't saved on this phone yet. Open it once while you're connected."
            return
        }
        // Asked for, so it isn't the same trip twice: it gets its own name and is left alone.
        let (copy, missing) = local.adopt(snap, from: cache, name: snap.state.trip.name + " copy")
        setApart(copy.id, from: snap.state.trip.id)
        reloadLocal()
        notice = "Copied to this phone." + (missing == 0 ? "" : " \(missing) \(missing == 1 ? "file isn't" : "files aren't") on it.")
    }

    // MARK: - One trip, two copies

    private static let apartKey = "apartTrips"

    /// Trips you said are different ones, however alike: phone trip id → server trip ids.
    private func setApart(_ id: String, from serverId: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.apartKey) as? [String: [String]] ?? [:]
        all[id, default: []].append(serverId)
        UserDefaults.standard.set(all, forKey: Self.apartKey)
    }

    /// Finds phone trips that are also on the server, so each shows once. A copy that says the same
    /// as the server's is put away; one that doesn't waits in `twoVersions`.
    func matchCopies() {
        guard let cache, let me else { twoVersions = []; settling = []; keptApart = []; return }
        let there = me.trips.filter { !$0.archived }.compactMap { cache.load(slug: $0.slug) }
        let apart = UserDefaults.standard.dictionary(forKey: Self.apartKey) as? [String: [String]] ?? [:]
        var found: [TwoVersions] = []
        var waiting: Set<String> = [], told: Set<String> = []
        for saved in localTrips where saved.id != publishing && onScreen != .local(saved.id) {
            let related = there.filter { CopyComparison.related(saved.state, $0.state) }
            let alike = related.filter { !(apart[saved.id] ?? []).contains($0.state.trip.id) }
            if alike.count < related.count { told.insert(saved.id) }
            func shared(_ s: TripSnapshot) -> Int { saved.state.items.keys.count { s.state.items[$0] != nil } }
            guard let snap = alike.max(by: { shared($0) < shared($1) }) else { continue }
            let c = CopyComparison(saved, server: snap, storage: local)
            if !c.same {
                found.append(TwoVersions(saved: saved, server: snap, comparison: c))
            } else if !cache.loadQueue(slug: snap.slug).isEmpty {
                waiting.insert(saved.id)
            } else if link.store?.slug != saved.id || !link.isOn {
                putAway(saved, for: snap.slug, cache: cache)
            }
        }
        twoVersions = found
        settling = waiting
        keptApart = told
    }

    /// Removes a phone copy whose trip is the server's, keeping its files with that one.
    private func putAway(_ saved: LocalTrips.Saved, for slug: String, cache: TripCache) {
        let files = cache.load(slug: slug)?.state.items.values.flatMap { $0.attachments ?? [] } ?? []
        for a in files where cache.savedFile(a) == nil {
            if let data = try? Data(contentsOf: local.fileURL(trip: saved.id, attachment: a)) { _ = try? cache.saveFile(data, for: a) }
        }
        movedTo[saved.id] = slug
        deleteLocal(saved.id)
    }

    /// Where a trip is now, if its phone copy was put away.
    func current(_ ref: TripRef) -> TripRef {
        if case .local(let id) = ref, let slug = movedTo[id], local.load(id) == nil { return .server(slug) }
        return ref
    }

    /// The server's is up to date: the phone's copy goes.
    func keepServers(_ v: TwoVersions) async throws {
        guard let api, let cache else { return }
        // The newest if it can be had; what's saved here will do without a connection.
        if (try? await cache.update(v.slug, from: api)) == false {
            throw Problem("That trip isn't on \(server?.host ?? "the server") any more, so this phone's copy stays.")
        }
        putAway(v.saved, for: v.slug, cache: cache)
        matchCopies()
        notice = "Kept the \(v.server.state.trip.name) on \(server?.host ?? "the server")."
        Task { await cache.updateFiles(v.slug, from: api) }
    }

    /// The phone's is up to date: the server's is changed to match, then the phone's copy goes. If
    /// anything didn't make it, both stay.
    func keepPhones(_ v: TwoVersions) async throws {
        guard let cache, let store = store(for: .server(v.slug)), let saved = local.load(v.id) else { return }
        do {
            let problems = try await CopyComparison.update(store, to: saved, seen: v.comparison, storage: local)
            store.saveNow()
            if store.slug != v.slug { // a new name or year is a new address
                stores[.server(v.slug)] = nil
                stores[.server(store.slug)] = store
            }
            guard problems.isEmpty else { throw Problem(problems.joined(separator: " ") + " This phone's copy stays.") }
        } catch {
            store.saveNow()
            matchCopies()
            guard settling.contains(v.id) else { throw error }
            // Everything is on its way; it was the connection that went.
            notice = "The rest of \(saved.state.trip.name) is sent when \(server?.host ?? "the server") can be reached."
            return
        }
        putAway(saved, for: store.slug, cache: cache)
        await refresh()
        matchCopies()
        notice = "\(saved.state.trip.name) is now up to date on \(server?.host ?? "the server") too."
    }

    /// They only look alike.
    func keepBoth(_ v: TwoVersions) {
        setApart(v.id, from: v.server.state.trip.id)
        matchCopies()
    }

    /// They're the same trip after all.
    func compareAgain(_ id: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.apartKey) as? [String: [String]] ?? [:]
        all[id] = nil
        UserDefaults.standard.set(all, forKey: Self.apartKey)
        matchCopies()
    }

    // MARK: - Display preferences

    /// Preferences shared with the web app through your account (`/api/me/prefs`), under the
    /// same keys and values (settings.schema.json, user section). Kept in UserDefaults so
    /// `@AppStorage` views update, and so they apply with no server at all.
    static let syncedPrefs = ["theme", "timeFormat"]

    /// On sign-in and refresh the account's copy wins, as on the web.
    private func applyServerPrefs(_ prefs: JSONObject) {
        for key in Self.syncedPrefs {
            if let value = prefs[key]?.string { UserDefaults.standard.set(value, forKey: key) }
        }
    }

    /// Sets a preference on this phone and, when signed in to a server, saves it there too.
    func setPref(_ key: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: key)
        guard serverReady, let api else { return }
        Task { try? await api.savePrefs([key: .string(value)]) }
    }

    // MARK: - Server trips

    func refresh() async {
        reloadLocal()
        guard let api else { serverPhase = .none; return }
        loading = true
        defer { loading = false }
        do {
            let me = try await api.me()
            self.me = me
            applyServerPrefs(me.prefs)
            cache?.saveMe(me)
            serverPhase = .ready
            error = nil
            saveServerTrips()
        } catch APIError.notSignedIn {
            serverPhase = .signIn
        } catch {
            // Offline: keep showing the saved list.
            if me != nil { serverPhase = .ready }
            self.error = error.localizedDescription
            if let me, let cache { unsaved = me.trips.count { !$0.archived && !cache.has($0.slug) } }
        }
    }

    /// The store for a trip, kept while the app runs so reopening is instant.
    func store(for ref: TripRef) -> TripStore? {
        if let s = stores[ref] { return s }
        let s: TripStore
        switch ref {
        case .local(let id):
            guard let saved = local.load(id) else { return nil }
            s = TripStore(local: saved, storage: local)
        case .server(let slug):
            guard let api else { return nil }
            s = TripStore(api: api, slug: slug, cache: cache)
        }
        stores[ref] = s
        return s
    }

    /// A trip on the server (`live`) or on this phone. Returns where it is.
    func createTrip(name: String, start: String, end: String, tz: String, myName: String, live: Bool) async throws -> TripRef {
        let me = myName.trimmingCharacters(in: .whitespaces)
        if !me.isEmpty { UserDefaults.standard.set(me, forKey: Self.myNameKey) }
        if live {
            guard let api else { throw APIError.notSignedIn }
            let slug = try await api.createTrip(name: name, startDate: start, endDate: end, tz: tz, myName: me.isEmpty ? nil : me)
            await refresh()
            return .server(slug)
        }
        let member = Member(id: "m1", name: me.isEmpty ? "Me" : me, color: memberColors[0])
        let state = TripState(trip: Trip(id: newID("t"), name: name, startDate: start, endDate: end, tz: tz), members: [member])
        local.save(LocalTrips.Saved(state: state, me: member.id))
        reloadLocal()
        return .local(state.trip.id)
    }

    // MARK: - Trips on this phone

    func reloadLocal() {
        localTrips = local.all()
        followTrips()
    }

    /// Keeps the flight log up to date with the flights booked in your trips, here and on the server.
    func followTrips() {
        guard UserDefaults.standard.object(forKey: "flightsFromTrips") as? Bool ?? true else {
            flights.follow([])
            return
        }
        let server = cache.map { c in c.slugs().compactMap { c.load(slug: $0) }.map { (state: $0.state, me: $0.me.memberId) } } ?? []
        let names = server.map { ($0.state.trip.id, $0.state.trip.name) }
        if !names.elementsEqual(serverTripNames, by: ==) { serverTripNames = names }
        flights.follow(localTrips.map { (state: $0.state, me: $0.me) } + server)
    }

    /// Your flights as trips, called what they are in your trips.
    var flightTrips: [FlightTrip] { flights.trips(names: tripNames) }

    /// Your trips' names, here and on the server, by id.
    private var tripNames: [String: String] {
        Dictionary(localTrips.map { ($0.id, $0.state.trip.name) } + serverTripNames, uniquingKeysWith: { a, _ in a })
    }

    /// The trip in the list with this id.
    func tripRef(_ id: String) -> TripRef? {
        if localTrips.contains(where: { $0.id == id }) { return .local(id) }
        return cache.flatMap { c in c.slugs().first { c.load(slug: $0)?.state.trip.id == id } }.map { .server($0) }
    }

    /// Asks to read the calendar, if you haven't been asked yet.
    func askForCalendar() async -> Bool {
        if !CalendarReader.allowed { _ = await CalendarReader.ask() }
        calendarAllowed = CalendarReader.allowed
        return calendarAllowed
    }

    /// Whether flights in your calendar are added by themselves: yes, once Hermes may read it, unless you've said no.
    var followsCalendar: Bool {
        get { calendarAllowed && calendarChoice ?? true }
        set {
            calendarChoice = newValue
            UserDefaults.standard.set(newValue, forKey: "calendarAutoCheck")
            if newValue { Task { await checkCalendar(after: 0) } }
        }
    }

    /// Adds the new flights in your calendar, from a few months back to those coming up, and keeps those still ahead the
    /// same as there. Not more than every so many seconds.
    func checkCalendar(after wait: Double = 5) async {
        if calendarAllowed != CalendarReader.allowed { calendarAllowed = CalendarReader.allowed }
        guard followsCalendar, !checking else { return }
        let d = UserDefaults.standard
        let last = d.double(forKey: "calendarChecked"), now = Date()
        guard now.timeIntervalSince1970 - last > wait else { return }
        checking = true
        defer { checking = false }
        d.set(now.timeIntervalSince1970, forKey: "calendarChecked")
        let skip = Set((d.string(forKey: "skippedCalendars") ?? "").split(separator: "\n").map(String.init))
        // Since it last looked, if that's longer ago than usual.
        let from = max(now.addingTimeInterval(-3 * 365 * 86_400), min(now.addingTimeInterval(-90 * 86_400), last > 0 ? Date(timeIntervalSince1970: last - 7 * 86_400) : now))
        let to = now.addingTimeInterval(400 * 86_400)
        let (found, calendars) = await CalendarReader.flights(skipping: skip, from: from, to: to) { _, _, _ in }
        // A day in from either end, where an event may be half in view.
        flights.follow(calendar: found, calendars: calendars, from: addDays(today(now: from), 1), to: addDays(today(now: to), -1))
    }

    /// Called when a trip screen closes: what it changed shows in the list.
    func closed(_ ref: TripRef) {
        stores[ref]?.saveNow()
        reloadLocal()
    }

    func renameLocal(_ id: String, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let store = store(for: .local(id)) else { return }
        store.dispatch(.updateTrip { $0.name = name })
        closed(.local(id))
    }

    func deleteLocal(_ id: String) {
        stores[.local(id)]?.discard() // an open screen mustn't save it back
        stores[.local(id)] = nil
        Task { await link.forget(id) }
        local.delete(id)
        reloadLocal()
    }

    /// Adds a trip from a file's bytes or pasted text. Throws a sentence for the person.
    @discardableResult
    func importTrip(data: Data) throws -> ImportResult {
        let out = try TripFile.read(data, tripID: newID("t"))
        let state = out.state
        local.save(LocalTrips.Saved(state: state, me: whoAmI(in: state)))
        reloadLocal()
        let items = state.items.values
        let result = ImportResult(tripId: state.trip.id, name: state.trip.name,
                                  plans: items.filter(\.isScheduled).count, ideas: items.filter { !$0.isScheduled }.count,
                                  people: state.members.count, notes: out.notes)
        imported = result
        return result
    }

    /// A file shared to the app or picked in Files.
    func importFile(_ url: URL) {
        // Sent from Hermes to Hermes: iOS has already thrown the copy away, and it's all here anyway.
        let own = FileManager.default.temporaryDirectory.standardizedFileURL.path
        if url.standardizedFileURL.path.hasPrefix(own), !FileManager.default.fileExists(atPath: url.path) { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            // iOS hands over a copy in the app's own inbox, and leaves it there.
            if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
        }
        do {
            let data = try Data(contentsOf: url)
            do { try importTrip(data: data) } catch let e as TripFileError {
                // Not a trip: maybe it's flights.
                guard let f = try? readFlightFile(data, name: url.lastPathComponent), !f.found.isEmpty else {
                    throw ["csv", "tsv", "eml", "ics"].contains(url.pathExtension.lowercased()) ? TripFileError("There are no flights in \(url.lastPathComponent).") : e
                }
                openedFlights = Findings(found: f.found, skipped: f.skipped, from: url.lastPathComponent)
            }
        } catch let e as TripFileError {
            importError = e.message
        } catch {
            importError = "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// The sixteen-day Japan trip the app ships with, as a trip of your own to play with.
    func addSample() {
        guard let url = Bundle.main.url(forResource: "demo-trip", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return }
        _ = try? importTrip(data: data)
    }

    /// The member who is you: the one with your name (Settings → Your name), else the first.
    private func whoAmI(in s: TripState) -> String {
        let mine = (UserDefaults.standard.string(forKey: Self.myNameKey) ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        if !mine.isEmpty {
            if let m = s.members.first(where: { $0.name.lowercased() == mine }) { return m.id }
            let first = mine.split(separator: " ").first.map(String.init) ?? mine
            if let m = s.members.first(where: { $0.name.lowercased().split(separator: " ").first.map(String.init) == first }) { return m.id }
        }
        return s.members.first?.id ?? ""
    }

    /// Puts a phone trip on the server. The live trip then replaces the phone's, but only once
    /// it's saved whole on this phone too, files included; if anything didn't make it, both stay.
    func publish(_ id: String, me: String, emails: [String: String], progress: @escaping (String) -> Void) async throws -> Publish.Result {
        guard let api, serverReady else { throw APIError.notSignedIn }
        let store = store(for: .local(id))
        store?.saveNow()
        guard let saved = local.load(id) else { throw APIError.offline("That trip isn't on this phone any more.") }
        publishing = id
        defer { publishing = nil }
        let storage = local
        var result = try await Publish.trip(saved.state, me: me, emails: emails, api: api, files: { a in
            try? Data(contentsOf: storage.fileURL(trip: id, attachment: a))
        }, progress: progress)
        progress("Saving it on this phone…")
        if let cache, (try? await cache.update(result.slug, from: api)) == true {
            for a in saved.state.items.values.flatMap({ $0.attachments ?? [] }) {
                if let data = try? Data(contentsOf: storage.fileURL(trip: id, attachment: a)) { _ = try? cache.saveFile(data, for: a) }
            }
            if result.incomplete {
                result.notes.append("The original stays on this phone as well, since not everything made it.")
            } else {
                deleteLocal(id)
            }
        } else {
            result.notes.append("The live trip couldn't be saved on this phone yet, so the original stays in your list as well.")
        }
        await refresh()
        return result
    }
}
