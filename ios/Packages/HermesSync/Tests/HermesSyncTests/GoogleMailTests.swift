import CryptoKit
import Foundation
import HermesCore
import Network
import Testing
@testable import HermesSync

/// A copy of Google on this machine: a sign-in, and a mailbox that can only be read.
private final class GoogleStandIn: @unchecked Sendable {
    struct Ask { var verb: String; var path: String; var query: [String: String]; var form: [String: String]; var key: String }

    let listener: NWListener
    let answer: @Sendable (Ask, Int) -> (Int, String)
    private let lock = NSLock()
    private var said: [Ask] = []
    var heard: [Ask] { lock.withLock { said } }

    /// `answer` is given how many times that path was asked for before.
    init(_ answer: @escaping @Sendable (Ask, Int) -> (Int, String)) throws {
        self.answer = answer
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
    }

    func start() async -> GoogleSignIn {
        listener.newConnectionHandler = { c in c.start(queue: .global()); self.listen(c, Data()) }
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { s in if case .ready = s { self.listener.stateUpdateHandler = nil; k.resume() } }
            listener.start(queue: .global())
        }
        return GoogleSignIn(clientID: "123-abc.apps.googleusercontent.com", standIn: URL(string: "http://127.0.0.1:\(listener.port!.rawValue)"))!
    }

    private func listen(_ c: NWConnection, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, _, e in
            guard let d, !d.isEmpty, e == nil else { return }
            let b = have + d
            guard let end = b.range(of: Data("\r\n\r\n".utf8)) else { return self.listen(c, b) }
            let head = String(decoding: b[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            func header(_ n: String) -> String { head.first { $0.lowercased().hasPrefix(n + ":") }.map { $0.dropFirst(n.count + 1).trimmingCharacters(in: .whitespaces) } ?? "" }
            let body = b[end.upperBound...]
            guard body.count >= Int(header("content-length")) ?? 0 else { return self.listen(c, b) }
            let line = head[0].split(separator: " ").map(String.init), at = URLComponents(string: line[1])!
            func fields(_ q: String?) -> [String: String] {
                var c = URLComponents(); c.percentEncodedQuery = q
                return Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
            }
            let ask = Ask(verb: line[0], path: at.path, query: fields(at.percentEncodedQuery), form: fields(String(decoding: body, as: UTF8.self)), key: header("authorization"))
            let before = self.lock.withLock { let n = self.said.count { $0.path == ask.path }; self.said.append(ask); return n }
            let (code, text) = self.answer(ask, before)
            c.send(content: Data("HTTP/1.1 \(code) x\r\nContent-Type: application/json\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)".utf8), completion: .contentProcessed { _ in c.cancel() })
        }
    }
}

@Suite("signing in with Google") struct GoogleSignInTests {
    private let plain = GoogleSignIn(clientID: "123-abc.apps.googleusercontent.com")!

    private func fields(_ u: URL) -> [String: String] { Dictionary(URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") }) { a, _ in a } }

    private func back(_ a: GoogleSignIn.Attempt, _ rest: String) -> URL { URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?state=\(fields(a.page)["state"]!)&\(rest)")! }

    @Test func asksToReadAndNothingElse() {
        let a = plain.begin(), b = plain.begin(), f = fields(a.page)
        #expect(a.page.absoluteString.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth?"))
        #expect(f["scope"] == "https://www.googleapis.com/auth/gmail.readonly")
        #expect(f["redirect_uri"] == "com.googleusercontent.apps.123-abc:/oauth2redirect" && plain.scheme == "com.googleusercontent.apps.123-abc")
        #expect(f["code_challenge_method"] == "S256" && f["code_challenge"] == Data(SHA256.hash(data: Data(a.verifier.utf8))).base64URL)
        // Google wants 43 characters or more, and each go has its own.
        #expect(a.verifier.count == 43 && a.verifier != b.verifier && a.state != b.state)
        #expect(!a.page.absoluteString.contains(a.verifier))
    }

    @Test func needsAClientID() {
        #expect(GoogleSignIn(clientID: "") == nil && GoogleSignIn(clientID: ".apps.googleusercontent.com") == nil && GoogleSignIn(clientID: "hello") == nil)
        // A stand-in is only ever this machine.
        #expect(GoogleSignIn(clientID: "1.apps.googleusercontent.com", standIn: URL(string: "https://example.com"))?.places.token == "https://oauth2.googleapis.com/token")
    }

    @Test(.timeLimit(.minutes(1))) func getsAKey() async throws {
        let s = try GoogleStandIn { _, _ in (200, #"{"access_token":"now","refresh_token":"later","scope":"https://www.googleapis.com/auth/gmail.readonly","expires_in":3599}"#) }
        let g = await s.start(), a = g.begin()
        defer { s.listener.cancel() }
        #expect(try await g.finish(back(a, "code=4%2Fxyz"), a).refresh == "later")
        #expect(s.heard.first?.form == ["client_id": g.clientID, "code": "4/xyz", "code_verifier": a.verifier, "grant_type": "authorization_code", "redirect_uri": "com.googleusercontent.apps.123-abc:/oauth2redirect"])
    }

    @Test(.timeLimit(.minutes(1))) func saysWhatWentWrong() async throws {
        let s = try GoogleStandIn { ask, _ in
            ask.form["code"] == "unticked" ? (200, #"{"access_token":"now","refresh_token":"later","scope":"openid"}"#) : (400, #"{"error":"invalid_client","error_description":"The OAuth client was not found."}"#)
        }
        let g = await s.start(), a = g.begin()
        defer { s.listener.cancel() }
        func why(_ u: URL) async -> String { do { _ = try await g.finish(u, a); return "" } catch { return error.localizedDescription } }
        #expect(await why(URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?state=other&code=1")!).contains("wasn't the one"))
        #expect(await why(back(a, "error=access_denied")).contains("Hermes wasn't given permission"))
        #expect(s.heard.isEmpty)
        #expect(await why(back(a, "code=unticked")).contains("tick the box"))
        #expect(await why(back(a, "code=1")).contains("The OAuth client was not found."))
    }
}

@Suite("reading Gmail") struct GmailReaderTests {
    private static let mails = [
        "a": "Message-ID: <1@x>\r\nFrom: Delta <a@delta.com>\r\nSubject: Your Flight Receipt\r\nDate: Tue, 3 Jun 2025 10:00:00 +0000\r\n\r\nConfirmation code: GH4T9K\r\nSat, Aug 2, 2025\r\nDL 420  New York (JFK) 8:05 AM  Los Angeles (LAX) 11:20 AM\r\n",
        "b": "Message-ID: <2@x>\r\nFrom: Hotel <h@example.com>\r\nSubject: Booking for two\r\nDate: Tue, 3 Jun 2025 10:00:00 +0000\r\n\r\nSee you on Friday\r\n",
        "c": "Message-ID: <3@x>\r\nFrom: Delta <a@delta.com>\r\nSubject: Your flight has a new time\r\nDate: Tue, 1 Jul 2025 10:00:00 +0000\r\n\r\nConfirmation code: GH4T9K\r\nSat, Aug 2, 2025\r\nDL 420  New York (JFK) 8:35 AM  Los Angeles (LAX) 11:50 AM\r\n",
    ]

    /// Two pages of results, a key that runs out, a moment of "too many", and an email that's gone.
    @Test(.timeLimit(.minutes(1))) func findsTheFlightsAndOnlyReads() async throws {
        let s = try GoogleStandIn { ask, before in
            if ask.path == "/token" { return (200, #"{"access_token":"key\#(before)"}"#) }
            if ask.key == "Bearer key0", before > 0 || ask.path != "/mail/messages" { return (401, #"{"error":{"code":401,"message":"Invalid Credentials"}}"#) }
            if ask.path == "/mail/profile" { return (200, #"{"emailAddress":"sam@example.com"}"#) }
            if ask.path == "/mail/messages" {
                if ask.query["pageToken"] == "two" { return (200, #"{"messages":[{"id":"c"},{"id":"gone"}]}"#) }
                return (200, before == 0 ? #"{"messages":[{"id":"a"},{"id":"b"}],"nextPageToken":"two"}"# : #"{"resultSizeEstimate":0}"#)
            }
            let id = String(ask.path.split(separator: "/").last!)
            if id == "a", before == 0 { return (403, #"{"error":{"message":"User-rate limit exceeded.","errors":[{"reason":"userRateLimitExceeded"}]}}"#) }
            guard let m = Self.mails[id] else { return (404, #"{"error":{"message":"Requested entity was not found."}}"#) }
            return (200, #"{"raw":"\#(Data(m.utf8).base64URL)"}"#)
        }
        let g = await s.start()
        defer { s.listener.cancel() }
        let last = LastProgress()
        let found = try await GmailReader.flights(g, GoogleKey(refresh: "later"), since: Date(timeIntervalSince1970: 1_700_000_000)) { last.set($0) }
        #expect(found.map { "\($0.flight.number) \($0.flight.from) \($0.flight.to) \($0.flight.date) \($0.flight.depMin ?? 0) \($0.flight.code)" } == ["DL 420 JFK LAX 2025-08-02 515 GH4T9K"])
        #expect(last.value.done == 4 && last.value.of == 4 && last.value.flights == 1)
        // Everything asked of the mailbox was a question, and only the key was renewed.
        #expect(s.heard.filter { $0.path.hasPrefix("/mail") }.allSatisfy { $0.verb == "GET" })
        #expect(s.heard.filter { $0.verb == "POST" }.allSatisfy { $0.path == "/token" && $0.form == ["client_id": g.clientID, "grant_type": "refresh_token", "refresh_token": "later"] })
        #expect(s.heard.filter { $0.path == "/mail/messages" }.allSatisfy { $0.query["q"]!.hasSuffix(" smaller:8M after:1700000000") })
        #expect(try await GmailReader.address(g, GoogleKey(refresh: "later")) == "sam@example.com")
    }

    @Test(.timeLimit(.minutes(1))) func saysWhenItsSignedOutOrNotSetUp() async throws {
        let out = try GoogleStandIn { _, _ in (400, #"{"error":"invalid_grant","error_description":"Token has been expired or revoked."}"#) }
        let g = await out.start()
        defer { out.listener.cancel() }
        await #expect(throws: MailError.signedOut) { try await GmailReader.flights(g, GoogleKey(refresh: "old")) { _ in } }

        let off = try GoogleStandIn { ask, _ in
            ask.path == "/token" ? (200, #"{"access_token":"k"}"#) : (403, #"{"error":{"message":"Gmail API has not been used in project 1 before or it is disabled.","errors":[{"reason":"accessNotConfigured"}],"details":[{"reason":"SERVICE_DISABLED"}]}}"#)
        }
        let h = await off.start()
        defer { off.listener.cancel() }
        do { _ = try await GmailReader.address(h, GoogleKey(refresh: "x")); Issue.record("it should have failed") } catch { #expect(error.localizedDescription.contains("Gmail API isn't turned on")) }
    }
}

private final class LastProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var p = MailProgress()
    var value: MailProgress { lock.withLock { p } }
    func set(_ n: MailProgress) { lock.withLock { p = n } }
}
