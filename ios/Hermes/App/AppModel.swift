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
    /// A trip the list should open (after it's been put on a server, say).
    var openRequest: TripRef?

    let local = LocalTrips()
    @ObservationIgnored private var stores: [TripRef: TripStore] = [:]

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

    func signOut() {
        if let server {
            Keychain.setToken(nil, for: server.host)
            TripCache(server: server).clear()
        }
        dropServerStores()
        me = nil
        server = server.map { ServerConfig(baseURL: $0.baseURL) }
        serverPhase = server == nil ? .none : .signIn
    }

    /// Forget the server entirely. Trips on this phone stay.
    func forgetServer() {
        signOut()
        UserDefaults.standard.removeObject(forKey: Self.serverKey)
        server = nil
        serverPhase = .none
        error = nil
    }

    private func dropServerStores() {
        for (ref, s) in stores {
            if case .server = ref { s.stop(); stores[ref] = nil }
        }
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
        } catch APIError.notSignedIn {
            serverPhase = .signIn
        } catch {
            // Offline: keep showing the saved list.
            if me != nil { serverPhase = .ready }
            self.error = error.localizedDescription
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
    }

    /// Called when a trip screen closes: what it changed shows in the list.
    func closed(_ ref: TripRef) {
        stores[ref]?.saveNow()
        reloadLocal()
    }

    func deleteLocal(_ id: String) {
        stores[.local(id)]?.discardLocal() // an open screen mustn't save it back
        stores[.local(id)] = nil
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
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try importTrip(data: data)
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
        try? importTrip(data: data)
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

    /// Puts a phone trip on the server. On success the server copy replaces the phone copy
    /// (it stays readable offline from the server cache).
    func publish(_ id: String, me: String, emails: [String: String], progress: @escaping (String) -> Void) async throws -> Publish.Result {
        guard let api, serverReady else { throw APIError.notSignedIn }
        let store = store(for: .local(id))
        store?.saveNow()
        guard let saved = local.load(id) else { throw APIError.offline("That trip isn't on this phone any more.") }
        let storage = local
        let result = try await Publish.trip(saved.state, me: me, emails: emails, api: api, files: { a in
            try? Data(contentsOf: storage.fileURL(trip: id, attachment: a))
        }, progress: progress)
        deleteLocal(id)
        await refresh()
        return result
    }
}
