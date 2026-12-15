import Foundation
import Observation
import HermesCore
import HermesSync

/// The app's top-level state: which server, who you are there, your trips, and open trips.
@Observable
final class AppModel {
    enum Phase: Equatable {
        /// No server chosen yet.
        case setup
        /// The server wants a Cloudflare Access sign-in.
        case signIn
        case ready
    }

    private(set) var server: ServerConfig?
    private(set) var phase: Phase = .setup
    private(set) var me: MeInfo?
    private(set) var loading = false
    var error: String?
    /// The offline demo trip is open instead of a server.
    private(set) var demo: TripStore?

    @ObservationIgnored private var stores: [String: TripStore] = [:]

    private static let serverKey = "serverURL"

    init() {
        if let s = UserDefaults.standard.string(forKey: Self.serverKey), let url = URL(string: s) {
            let config = ServerConfig(baseURL: url, accessToken: Keychain.token(for: url.host ?? s))
            server = config
            phase = .ready
            me = TripCache(server: config).loadMe() // the trip list opens offline too
        }
    }

    var api: APIClient? { server.map { APIClient(config: $0) } }
    var cache: TripCache? { server.map { TripCache(server: $0) } }

    // MARK: - Server and sign-in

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
        UserDefaults.standard.set(url.absoluteString, forKey: Self.serverKey)
        await refresh()
    }

    /// Called by the sign-in page once Cloudflare has set its cookie.
    func signedIn(token: String) async {
        guard var config = server else { return }
        config.accessToken = token
        Keychain.setToken(token, for: config.host)
        server = config
        stores = [:]
        await refresh()
    }

    func signOut() {
        if let server {
            Keychain.setToken(nil, for: server.host)
            TripCache(server: server).clear()
        }
        stores.values.forEach { $0.stop() }
        stores = [:]
        me = nil
        server = server.map { ServerConfig(baseURL: $0.baseURL) }
        phase = .signIn
    }

    /// Forget this server entirely and choose another.
    func changeServer() {
        signOut()
        UserDefaults.standard.removeObject(forKey: Self.serverKey)
        server = nil
        phase = .setup
    }

    // MARK: - Trips

    func refresh() async {
        guard let api else { phase = .setup; return }
        loading = true
        defer { loading = false }
        do {
            let me = try await api.me()
            self.me = me
            cache?.saveMe(me)
            phase = .ready
            error = nil
        } catch APIError.notSignedIn {
            phase = .signIn
        } catch {
            // Offline with a saved trip list: keep showing it.
            if me != nil { phase = .ready }
            self.error = error.localizedDescription
        }
    }

    /// The store for a trip, kept while the app runs so reopening is instant.
    func store(for slug: String) -> TripStore? {
        if let s = stores[slug] { return s }
        guard let api else { return nil }
        let s = TripStore(api: api, slug: slug, cache: cache)
        stores[slug] = s
        return s
    }

    func createTrip(name: String, start: String, end: String, tz: String) async throws -> String {
        guard let api else { throw APIError.notSignedIn }
        let slug = try await api.createTrip(name: name, startDate: start, endDate: end, tz: tz)
        await refresh()
        return slug
    }

    // MARK: - Demo

    func openDemo() {
        guard let url = Bundle.main.url(forResource: "demo-trip", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(TripState.self, from: data) else { return }
        let me = TripMe(email: "sam@example.com", memberId: state.members.first?.id ?? "", role: "admin", can: .demo)
        demo = TripStore(demo: state, me: me)
    }

    func closeDemo() { demo = nil }
}
