import CryptoKit
import Foundation
import HermesCore

// Gmail through Google's own sign-in. The phone gets a key that can only read mail: it can't send, change or
// delete anything, and never sees a password. Emails go from Google straight to the phone.

/// Signing in with Google (OAuth 2.0 with PKCE, as it's done for apps on a phone).
public struct GoogleSignIn: Sendable {
    public static let scope = "https://www.googleapis.com/auth/gmail.readonly"

    public let clientID: String
    let places: Places

    /// Google's addresses.
    struct Places: Sendable {
        var page = "https://accounts.google.com/o/oauth2/v2/auth"
        var token = "https://oauth2.googleapis.com/token"
        var revoke = "https://oauth2.googleapis.com/revoke"
        var mail = "https://gmail.googleapis.com/gmail/v1/users/me"
    }

    /// Nil without a client ID of the kind Google gives an iPhone app. `standIn` is for trying it out against
    /// a copy of Google on this machine, and only there.
    public init?(clientID: String, standIn: URL? = nil) {
        let id = clientID.trimmingCharacters(in: .whitespaces)
        guard id.hasSuffix(Self.suffix), id.count > Self.suffix.count else { return nil }
        self.clientID = id
        if let standIn, ["localhost", "127.0.0.1"].contains(standIn.host()) {
            let at = standIn.absoluteString.trimmingCharacters(in: ["/"])
            places = Places(page: at + "/auth", token: at + "/token", revoke: at + "/revoke", mail: at + "/mail")
        } else {
            places = Places()
        }
    }

    private static let suffix = ".apps.googleusercontent.com"

    /// Where Google sends you back to: the client ID the other way round, which only this app answers to here.
    public var scheme: String { "com.googleusercontent.apps." + clientID.dropLast(Self.suffix.count) }
    private var back: String { scheme + ":/oauth2redirect" }

    /// One go at signing in.
    public struct Attempt: Sendable {
        /// Google's page.
        public let page: URL
        let state: String
        let verifier: String
    }

    public func begin() -> Attempt {
        let state = Self.random(), verifier = Self.random()
        var c = URLComponents(string: places.page)!
        c.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: back), .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scope), .init(name: "state", value: state),
            .init(name: "code_challenge", value: Data(SHA256.hash(data: Data(verifier.utf8))).base64URL), .init(name: "code_challenge_method", value: "S256"),
        ]
        return Attempt(page: c.url!, state: state, verifier: verifier)
    }

    /// Turns the address Google sent you back to into a key for reading mail.
    public func finish(_ url: URL, _ attempt: Attempt) async throws -> GoogleKey {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard item("state") == attempt.state else { throw MailError.signIn("That sign-in wasn't the one Hermes started. Try again.") }
        if let e = item("error") {
            throw MailError.signIn(e == "access_denied" ? "Hermes wasn't given permission to read your mail. Sign in again if you change your mind." : "Google couldn't sign you in (\(e)).")
        }
        guard let code = item("code") else { throw MailError.signIn("Google didn't finish signing you in. Try again.") }
        let t = try await ask(["code": code, "code_verifier": attempt.verifier, "grant_type": "authorization_code", "redirect_uri": back])
        // Google lets you leave the box unticked.
        guard (t.scope ?? "").split(separator: " ").contains(Substring(Self.scope)) else {
            throw MailError.signIn("Hermes can't see your mail yet. Sign in again and tick the box that lets it view your email.")
        }
        guard let refresh = t.refresh_token else { throw MailError.signIn("Google didn't finish signing you in. Try again.") }
        return GoogleKey(refresh: refresh, access: t.access_token)
    }

    /// A new hour's access.
    func renew(_ refresh: String) async throws -> String {
        try await ask(["refresh_token": refresh, "grant_type": "refresh_token"]).access_token
    }

    /// Tells Google to forget Hermes.
    public func forget(_ refresh: String) async {
        _ = try? await Self.session.data(for: form(places.revoke, ["token": refresh]))
    }

    // MARK: Asking

    private struct Token: Decodable { var access_token: String; var refresh_token: String?; var scope: String? }
    private struct Refusal: Decodable { var error: String?; var error_description: String? }

    private func ask(_ fields: [String: String]) async throws -> Token {
        let (data, code) = try await Self.fetch(form(places.token, fields.merging(["client_id": clientID]) { a, _ in a }))
        if code == 200, let t = try? JSONDecoder().decode(Token.self, from: data) { return t }
        let why = try? JSONDecoder().decode(Refusal.self, from: data)
        if why?.error == "invalid_grant" { throw MailError.signedOut }
        throw MailError.signIn("Google couldn't sign you in (\(why?.error_description ?? why?.error ?? "error \(code)")).")
    }

    private func form(_ to: String, _ fields: [String: String]) -> URLRequest {
        var r = URLRequest(url: URL(string: to)!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        r.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.sorted().joined(separator: "&").utf8)
        return r
    }

    /// Keeps nothing on disk: no emails, no cookies.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 45
        return URLSession(configuration: c)
    }()

    static func fetch(_ r: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, answer) = try await session.data(for: r)
            return (data, (answer as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw MailError.cannotReach("Google")
        }
    }

    /// 32 bytes nobody could guess.
    private static func random() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL }
}

/// What Google hands over once you've signed in. Only `refresh` is worth keeping, in the Keychain.
public struct GoogleKey: Sendable, Hashable {
    public var refresh: String
    var access: String?

    public init(refresh: String) { self.refresh = refresh }
    init(refresh: String, access: String?) { self.refresh = refresh; self.access = access }
}

extension MailAccount {
    static let googleHost = "gmail.googleapis.com"

    /// Signed in with Google, rather than with a password.
    public var isGoogle: Bool { host == Self.googleHost }

    public static func google(_ email: String) -> MailAccount { MailAccount(email: email, host: googleHost, port: 443) }
}

public enum GmailReader {
    /// Whose mail the key opens.
    public static func address(_ google: GoogleSignIn, _ key: GoogleKey) async throws -> String {
        struct Profile: Decodable { var emailAddress: String }
        return try await Gmail(google, key).get("/profile", cost: 1, as: Profile.self).emailAddress
    }

    /// Every flight in a Gmail account. `since` looks only at newer emails.
    public static func flights(_ google: GoogleSignIn, _ key: GoogleKey, since: Date? = nil,
                               progress: @escaping @Sendable (MailProgress) -> Void) async throws -> [FoundFlight] {
        var p = MailProgress()
        progress(p)
        let gmail = Gmail(google, key)

        p.step = .searching
        progress(p)
        var ids: [String] = [], seen: Set<String> = []
        for q in gmailSearches(since: since) {
            var page: String?
            repeat {
                let l = try await gmail.list(q, page: page)
                ids += (l.messages ?? []).map(\.id).filter { seen.insert($0).inserted }
                page = l.nextPageToken
                p.of = ids.count
                progress(p)
            } while page != nil
        }

        p.step = .reading
        progress(p)
        var read: [MailFlights] = []
        try await withThrowingTaskGroup(of: MailFlights?.self) { group in
            var next = ids.makeIterator()
            for _ in 0..<6 { if let id = next.next() { group.addTask { try await gmail.flights(in: id) } } }
            while let r = try await group.next() {
                if let r { read.append(r) }
                p.done += 1
                p.flights = settled(read).count
                progress(p)
                if let id = next.next() { group.addTask { try await gmail.flights(in: id) } }
            }
        }
        return settled(read)
    }
}

/// What to look for, in Gmail's own search. Opening emails is slow, so taxi rides, restaurants and adverts are left out here.
func gmailSearches(since: Date?) -> [String] {
    let travel = "subject:{flight flights itinerary ticket tickets eticket e-ticket \"boarding pass\" trip travel reservation booking \"check-in\" \"check in\" airline airlines airways departure}"
    let sure = "subject:{confirm confirmation confirmed itinerary eticket e-ticket receipt}"
    let adverts = "-subject:{sale deal deals offer offers bonus survey feedback earn sweepstakes statement newsletter} -category:promotions -category:social"
    // Somewhere in the email. A ride's "trip" and a table's "reservation" don't have one.
    let flying = "{flight flights airline airlines airways boarding vuelo flug}"
    let airlines = airlineDomains.filter { $0.contains(".") && !$0.contains("/") }.joined(separator: " ")
    // A ticket's PDF is never this big.
    let rest = " smaller:8M" + (since.map { " after:\(Int($0.timeIntervalSince1970))" } ?? "")
    return ["{category:reservations \(travel)} \(flying) \(adverts)",
            // A confirmation counts wherever Gmail filed it, whatever else its subject says.
            "\(travel) \(sure) \(flying)",
            "from:{\(airlines)} subject:{confirmation receipt purchase order schedule change changed}"].map { $0 + rest }
}

/// Just enough of Gmail's interface to search and read.
actor Gmail {
    struct List: Decodable { struct Item: Decodable { var id: String }; var messages: [Item]?; var nextPageToken: String? }
    private struct Raw: Decodable { var raw: String? }
    private struct Refusal: Decodable {
        struct Detail: Decodable { var reason: String? }
        struct Body: Decodable { var message: String?; var errors: [Detail]?; var details: [Detail]? }
        var error: Body
    }

    private let google: GoogleSignIn
    private let refresh: String
    private var access: String?
    private var renewing: Task<String, Error>?
    private var spent: [(at: ContinuousClock.Instant, units: Int)] = []

    /// Google allows an app 6,000 units a minute for each person. Opening an email takes 60.
    static let allowance = 5_800

    init(_ google: GoogleSignIn, _ key: GoogleKey) { self.google = google; refresh = key.refresh; access = key.access }

    func list(_ q: String, page: String?) async throws -> List {
        try await get("/messages", ["q": q, "maxResults": "500", "pageToken": page], cost: 5, as: List.self)
    }

    /// The flights in an email. The rest of it isn't kept.
    nonisolated func flights(in id: String) async throws -> MailFlights? {
        guard let raw = try await get("/messages/\(id)", ["format": "raw"], cost: 60, as: Raw.self, missing: Raw()).raw,
              let data = Data(base64URL: raw), let m = parseMail(data.prefix(900_000), id: id), mayHaveFlight(subject: m.subject, from: m.from) else { return nil }
        let r = readFlights(m)
        return r.found.isEmpty && r.cancelled.isEmpty && r.cancelledCode.isEmpty ? nil : r
    }

    /// `missing` is the answer for something that's been deleted since.
    func get<T: Decodable & Sendable>(_ path: String, _ query: [String: String?] = [:], cost: Int, as: T.Type, missing: T? = nil) async throws -> T {
        var c = URLComponents(string: google.places.mail + path)!
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        if !items.isEmpty { c.queryItems = items }
        // A plus in a query means a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var tries = 0, renewed = false
        while true {
            try await wait(for: cost)
            let key = try await token()
            var r = URLRequest(url: c.url!)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (data, code) = try await GoogleSignIn.fetch(r)
            if code == 200 {
                guard let v = try? JSONDecoder().decode(T.self, from: data) else { throw MailError.stopped("Its answer didn't make sense.") }
                return v
            }
            if code == 404, let missing { return missing }
            if code == 401, !renewed {
                renewed = true
                if access == key { access = nil }
                continue
            }
            let why = try? JSONDecoder().decode(Refusal.self, from: data).error
            let reasons = ((why?.errors ?? []) + (why?.details ?? [])).compactMap { $0.reason?.lowercased() }
            let busy = code == 429 || code >= 500 || reasons.contains { $0.contains("ratelimit") || $0.contains("rate_limit") }
            if busy, tries < 6 {
                tries += 1
                try await Task.sleep(for: Self.pause(tries))
                continue
            }
            if reasons.contains(where: { $0 == "accessnotconfigured" || $0 == "service_disabled" }) {
                throw MailError.signIn("The Gmail API isn't turned on in the Google project this app signs in with. Turn it on there, wait a few minutes and try again.")
            }
            if code == 401 { throw MailError.signedOut }
            if code == 403, reasons.contains(where: { $0.contains("insufficient") || $0.contains("scope") }) { throw MailError.signedOut }
            throw MailError.stopped(why?.message ?? "Error \(code).")
        }
    }

    /// Two seconds, then four, eight… and a little apart from the others waiting.
    private static func pause(_ n: Int) -> Duration { .seconds(min(pow(2, Double(n)), 32) * .random(in: 0.8...1.2)) }

    /// One renewal, however many are waiting for it.
    private func token() async throws -> String {
        if let access { return access }
        let t = renewing ?? Task { [google, refresh] in try await google.renew(refresh) }
        renewing = t
        defer { renewing = nil }
        let new = try await t.value
        access = new
        return new
    }

    /// Holds back until the last minute's use leaves room.
    private func wait(for units: Int) async throws {
        while true {
            let now = ContinuousClock.now
            spent.removeAll { now - $0.at >= .seconds(61) }
            if spent.reduce(0, { $0 + $1.units }) + units <= Self.allowance { spent.append((now, units)); return }
            guard let first = spent.first else { return }
            try await Task.sleep(until: first.at + .seconds(61), clock: .continuous)
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL s: String) {
        let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").filter { $0 != "=" }
        self.init(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }
}
