import Foundation
import HermesCore

/// Where the server is and how to prove who you are.
///
/// Sign-in happens at Cloudflare Access (an emailed code, docs/DECISIONS.md D17). Afterwards
/// the browser holds a `CF_Authorization` cookie for 30 days; the app keeps that token and
/// sends it as the same cookie, which Cloudflare's edge accepts like a browser's. A local dev
/// server (HERMES_DEV_EMAIL on loopback) needs no token.
public struct ServerConfig: Codable, Hashable, Sendable {
    public var baseURL: URL
    public var accessToken: String?

    public init(baseURL: URL, accessToken: String? = nil) {
        self.baseURL = baseURL
        self.accessToken = accessToken
    }

    /// scheme://host[:port], the Origin the server's CSRF check expects on every write.
    public var origin: String {
        var c = URLComponents()
        c.scheme = baseURL.scheme
        c.host = baseURL.host
        c.port = baseURL.port
        return c.string ?? baseURL.absoluteString
    }

    /// A short label for the server ("trips.example.com").
    public var host: String { baseURL.host ?? baseURL.absoluteString }
}

public enum APIError: Error, LocalizedError, Equatable, Sendable {
    /// Cloudflare Access wants a sign-in (no token, or it expired).
    case notSignedIn
    case http(status: Int, message: String)
    case offline(String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .notSignedIn: "You're signed out. Sign in again to keep going."
        case .http(_, let m): m
        case .offline(let m): m
        case .badResponse: "The server sent something unexpected."
        }
    }

    public var status: Int? { if case .http(let s, _) = self { s } else { nil } }
}

/// Refuses redirects: Cloudflare Access answers a signed-out request by redirecting to its login page.
final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

public struct APIClient: Sendable {
    public let config: ServerConfig
    let session: URLSession
    private let noRedirects = NoRedirects()

    public init(config: ServerConfig, session: URLSession? = nil) {
        self.config = config
        if let session {
            self.session = session
        } else {
            let c = URLSessionConfiguration.default
            c.httpCookieAcceptPolicy = .never
            c.httpShouldSetCookies = false
            c.waitsForConnectivity = false
            c.timeoutIntervalForRequest = 30
            self.session = URLSession(configuration: c)
        }
    }

    public func url(_ path: String, query: [String: String] = [:]) -> URL {
        var c = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false)!
        let base = c.path.hasSuffix("/") ? String(c.path.dropLast()) : c.path
        c.path = base + path
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    public func request(_ path: String, method: String = "GET", query: [String: String] = [:], body: Data? = nil,
                        contentType: String? = "application/json", timeout: TimeInterval? = nil) -> URLRequest {
        var r = URLRequest(url: url(path, query: query))
        r.httpMethod = method
        r.httpShouldHandleCookies = false
        if let token = config.accessToken, !token.isEmpty {
            r.setValue("CF_Authorization=\(token)", forHTTPHeaderField: "Cookie")
        }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" && method != "HEAD" {
            r.setValue(config.origin, forHTTPHeaderField: "Origin")
        }
        if let body {
            r.httpBody = body
            if let contentType { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        if let timeout { r.timeoutInterval = timeout }
        return r
    }

    /// Sends a request and checks the answer; returns the body.
    public func send(_ r: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: r, delegate: noRedirects)
        } catch let e as URLError {
            throw APIError.offline(e.code == .notConnectedToInternet ? "You're offline." : e.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        try Self.check(http, data)
        return data
    }

    static func check(_ http: HTTPURLResponse, _ data: Data) throws {
        if (300..<400).contains(http.statusCode) { throw APIError.notSignedIn }
        if http.statusCode == 403, (String(data: data, encoding: .utf8) ?? "").hasPrefix("Not signed in") {
            throw APIError.notSignedIn
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
                ?? String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).description
                ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw APIError.http(status: http.statusCode, message: msg.isEmpty ? "Error \(http.statusCode)" : msg)
        }
        // Cloudflare's login page is HTML with a 200 when redirects are followed elsewhere.
        if let type = http.value(forHTTPHeaderField: "Content-Type"), type.hasPrefix("text/html"), http.url?.path.hasPrefix("/api/") == true {
            throw APIError.notSignedIn
        }
    }

    public func get<T: Decodable>(_ type: T.Type, _ path: String, query: [String: String] = [:]) async throws -> T {
        let data = try await send(request(path, query: query))
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw APIError.badResponse }
    }

    public func post<T: Decodable, B: Encodable>(_ type: T.Type, _ path: String, method: String = "POST", body: B,
                                                timeout: TimeInterval? = nil) async throws -> T {
        let data = try await send(request(path, method: method, body: try JSONCoding.encoder.encode(body), timeout: timeout))
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw APIError.badResponse }
    }

    // MARK: - Endpoints

    public func me() async throws -> MeInfo { try await get(MeInfo.self, "/api/me") }

    public func tripState(_ slug: String) async throws -> TripSnapshot {
        try await get(TripSnapshot.self, "/api/t/\(slug)/state")
    }

    public struct OpResult: Decodable, Sendable {
        public var id: String
        public var seq: Int?
        public var dup: Bool?
        public var error: String?
    }

    struct OpsBody: Encodable {
        var client: String
        var ops: [Op]
    }

    struct OpsAnswer: Decodable {
        var results: [OpResult]?
    }

    public func sendOps(_ slug: String, client: String, ops: [Op]) async throws -> [OpResult] {
        try await post(OpsAnswer.self, "/api/t/\(slug)/ops", body: OpsBody(client: client, ops: ops)).results ?? []
    }

    public struct CreatedTrip: Decodable, Sendable { public var slug: String }

    /// Creates a trip with you on it as its admin (`myName` is your name there).
    public func createTrip(name: String, startDate: String, endDate: String, tz: String, myName: String? = nil) async throws -> String {
        struct Body: Encodable { var name, startDate, endDate, tz: String; var myName: String? }
        return try await post(CreatedTrip.self, "/api/trips",
                              body: Body(name: name, startDate: startDate, endDate: endDate, tz: tz, myName: myName)).slug
    }

    /// Gives an email access to a trip. `memberId` keeps an existing person's id (and so their
    /// votes and bookings); the server creates them if they aren't on the trip yet.
    public func invite(slug: String, email: String, name: String, role: String = "member", memberId: String? = nil) async throws {
        struct Body: Encodable { var email, name, role: String; var memberId: String? }
        _ = try await post(JSONObject.self, "/api/t/\(slug)/people", body: Body(email: email, name: name, role: role, memberId: memberId))
    }

    public func savePrefs(_ patch: JSONObject) async throws {
        _ = try await send(request("/api/me/prefs", method: "PUT", body: try JSONCoding.encoder.encode(patch)))
    }

    /// A file's address. `download` asks for it as an attachment instead of inline.
    public func fileURL(slug: String, sha: String, name: String? = nil, download: Bool = false) -> URL {
        var q: [String: String] = [:]
        if let name { q["name"] = name }
        if download { q["download"] = "1" }
        return url("/api/t/\(slug)/files/\(sha)", query: q)
    }

    /// `ahead`: fetched in case it's wanted later, so not over mobile data or in Low Data Mode.
    public func file(slug: String, sha: String, ahead: Bool = false) async throws -> Data {
        var r = request("/api/t/\(slug)/files/\(sha)")
        if ahead {
            r.allowsExpensiveNetworkAccess = false
            r.allowsConstrainedNetworkAccess = false
        }
        return try await send(r)
    }

    /// Uploads one file; the answer is its attachment record (id = sha256).
    public func upload(slug: String, data: Data, filename: String, mime: String) async throws -> Attachment {
        let boundary = "hermes-" + UUID().uuidString
        var body = Data()
        let safeName = filename.replacingOccurrences(of: "\"", with: "'")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let r = request("/api/t/\(slug)/files", method: "POST", body: body, contentType: "multipart/form-data; boundary=\(boundary)", timeout: 300)
        let answer = try await send(r)
        do { return try JSONDecoder().decode(Attachment.self, from: answer) } catch { throw APIError.badResponse }
    }

    // MARK: Google places (server-side key)

    public struct Suggestion: Decodable, Sendable, Identifiable, Hashable {
        public var id: String
        public var name: String
        public var detail: String?
        public var kind: Kind
    }

    public func suggestPlaces(slug: String, query: String, session: String, near: (Double, Double)?) async throws -> [Suggestion] {
        struct Answer: Decodable { var suggestions: [Suggestion]? }
        var q = ["q": query, "s": session]
        if let near { q["near"] = "\(near.0),\(near.1)" }
        return try await get(Answer.self, "/api/t/\(slug)/places/suggest", query: q).suggestions ?? []
    }

    public func placeDetail(slug: String, id: String, session: String) async throws -> PlaceDetail {
        try await get(PlaceDetail.self, "/api/t/\(slug)/places/detail", query: ["id": id, "s": session])
    }

    // MARK: AI (a model on the server; never called from the phone directly)

    /// Asks the server's model for travel times between plans. The new legs arrive as live updates.
    public func askTravel(slug: String, pairs: [(from: String, to: String)], replace: Bool) async throws -> Int {
        struct Pair: Encodable { var from, to: String }
        struct Body: Encodable { var pairs: [Pair]; var replace: Bool }
        struct Answer: Decodable { var updated: Int?; var note: String? }
        let a = try await post(Answer.self, "/api/t/\(slug)/ask-travel",
                               body: Body(pairs: pairs.map { Pair(from: $0.from, to: $0.to) }, replace: replace), timeout: 200)
        return a.updated ?? 0
    }

    /// Reads pasted text (a confirmation email, a message) into a plan draft. Site owner only.
    public func parseBooking(slug: String, text: String) async throws -> JSONObject {
        struct Body: Encodable { var text: String }
        return try await post(JSONObject.self, "/api/t/\(slug)/parse-booking", body: Body(text: text), timeout: 200)
    }
}

/// GET /api/t/{slug}/state.
public struct TripSnapshot: Decodable, Sendable {
    public var state: TripState
    public var me: TripMe
    public var seq: Int
    public var slug: String
    public var site: JSONObject

    enum Keys: String, CodingKey { case me, seq, slug, site }

    public init(from decoder: Decoder) throws {
        state = try TripState(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        me = try c.decode(TripMe.self, forKey: .me)
        seq = (try? c.decode(Int.self, forKey: .seq)) ?? 0
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        site = (try? c.decode(JSONObject.self, forKey: .site)) ?? [:]
    }

    public init(state: TripState, me: TripMe, seq: Int, slug: String, site: JSONObject = [:]) {
        self.state = state; self.me = me; self.seq = seq; self.slug = slug; self.site = site
    }
}

/// GET /api/t/{slug}/places/detail: a picked Google place, ready to become a plan.
public struct PlaceDetail: Decodable, Sendable, Hashable {
    /// Google's place id.
    public var gid: String?
    public var name: String
    public var address: String?
    public var area: String?
    public var city: String?
    public var lat: Double?
    public var lng: Double?
    public var hours: [[[Int]]]?
    public var tz: String?
    public var kind: Kind
    public var durationMin: Int
    public var link: String?

    enum CodingKeys: String, CodingKey { case gid, name, address, area, city, lat, lng, hours, tz, kind, durationMin, link }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gid = try? c.decode(String.self, forKey: .gid)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        address = try? c.decode(String.self, forKey: .address)
        area = try? c.decode(String.self, forKey: .area)
        city = try? c.decode(String.self, forKey: .city)
        lat = try? c.decode(Double.self, forKey: .lat)
        lng = try? c.decode(Double.self, forKey: .lng)
        hours = try? c.decode([[[Int]]].self, forKey: .hours)
        tz = try? c.decode(String.self, forKey: .tz)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .sights
        durationMin = (try? c.decode(Int.self, forKey: .durationMin)) ?? 60
        link = try? c.decode(String.self, forKey: .link)
    }
}
