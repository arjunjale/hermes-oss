import Foundation
import Network
import Testing
import HermesCore
@testable import HermesSync

private func folder() -> URL {
    let u = FileManager.default.temporaryDirectory.appending(path: "hermes-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

@MainActor @Suite("the flight book") struct FlightBookTests {
    @Test func keepsWhatYouAddAndUndoes() {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = FlightBook(root: root)
        #expect(book.stats().count == 0)
        book.change("Added a flight") { $0.flights.append(LoggedFlight(from: "SFO", to: "LAX", date: "2025-01-10")) }
        #expect(book.stats().count == 1 && book.stats(year: 2024).count == 0)
        #expect(FlightBook(root: root).log == book.log)
        book.change("Deleted a flight") { $0.remove([$0.flights[0].id]) }
        #expect(book.stats().count == 0 && book.undoTitle == "Deleted a flight")
        book.undo()
        #expect(book.stats().count == 1 && book.undoTitle == nil && FlightBook(root: root).log.flights.count == 1)
        // What an undone import brought in counts as turned down.
        var f = LoggedFlight(from: "LAX", to: "JFK", date: "2025-02-10")
        f.ref = "cal:9"
        book.change("Added 1 flight") { $0.flights.append(f) }
        book.undo()
        #expect(book.log.flights.count == 1 && book.log.dismissed == ["cal:9"])
        // An edit made while something can still be undone stays.
        book.change("Added 1 flight") { $0.flights.append(LoggedFlight(from: "JFK", to: "BOS", date: "2025-03-10")) }
        let shown = book.undoCount
        book.change { $0.flights[0].seat = "4A" }
        book.undo()
        #expect(book.log.flights.map(\.seat) == ["4A"])
        book.change("Added 1 flight") { $0.flights.append(LoggedFlight(from: "JFK", to: "BOS", date: "2025-03-10")) }
        #expect(book.undoCount == shown + 1)
    }

    @Test func aBrokenFileIsKept() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: "Hermes/Flights")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: dir.appending(path: "log.json"))
        let book = FlightBook(root: root)
        book.change { $0.flights.append(LoggedFlight(from: "SFO", to: "LAX", date: "2025-01-10")) }
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(kept.count == 2 && kept.contains { $0.hasPrefix("log-unreadable") })
    }
}

/// A mail server on this machine that knows a few answers, and refuses anything that would change the mailbox.
private final class MailStandIn: @unchecked Sendable {
    let listener: NWListener
    let gmail: Bool
    let mails: [(uid: Int, raw: String)]
    private let lock = NSLock()
    private var said: [String] = []
    var heard: [String] { lock.withLock { said } }

    init(gmail: Bool, mails: [(uid: Int, raw: String)]) throws {
        self.gmail = gmail; self.mails = mails
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
    }

    func start() async -> Int {
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            c.send(content: Data("* OK ready\r\n".utf8), completion: .idempotent)
            self.listen(c, Data())
        }
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { s in if case .ready = s { self.listener.stateUpdateHandler = nil; k.resume() } }
            listener.start(queue: .global())
        }
        return Int(listener.port!.rawValue)
    }

    private func listen(_ c: NWConnection, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, _, e in
            guard let d, !d.isEmpty, e == nil else { return }
            var b = have + d
            while let r = b.range(of: Data("\r\n".utf8)) {
                let line = String(decoding: b[..<r.lowerBound], as: UTF8.self)
                b.removeSubrange(..<r.upperBound)
                self.lock.withLock { self.said.append(line) }
                self.answer(c, line)
            }
            self.listen(c, b)
        }
    }

    private func answer(_ c: NWConnection, _ line: String) {
        let tag = line.prefix { $0 != " " }, what = String(line.dropFirst(tag.count + 1))
        var out = Data()
        func say(_ s: String) { out.append(Data((s + "\r\n").utf8)) }
        if what.hasPrefix("CAPABILITY") { say("* CAPABILITY IMAP4rev1\(gmail ? " X-GM-EXT-1" : "")") }
        if what.hasPrefix("LOGIN"), !what.hasSuffix("\"right \\\"one\\\"\"") { say("\(tag) NO [AUTHENTICATIONFAILED] Invalid credentials"); c.send(content: out, completion: .idempotent); return }
        if what.hasPrefix("LIST") {
            say("* LIST (\\HasNoChildren) \"/\" \"INBOX\"")
            if gmail { say("* LIST (\\All \\HasNoChildren) \"/\" \"[Gmail]/Tous les messages\"") }
            say("* LIST (\\HasNoChildren \\Trash) \"/\" \"Bin\"")
            say("* LIST (\\HasNoChildren) \"/\" {7}")
            out.removeLast(0); say("Travels")
        }
        if what.contains("SEARCH") { say("* SEARCH \(mails.map { String($0.uid) }.joined(separator: " "))") }
        if what.hasPrefix("UID FETCH") {
            let ids = Set(what.split(separator: " ")[2].split(separator: ",").compactMap { Int($0) })
            for m in mails where ids.contains(m.uid) {
                let raw = what.contains("HEADER") ? String(m.raw.prefix(upTo: m.raw.range(of: "\r\n\r\n")!.upperBound)) : m.raw
                say("* \(m.uid) FETCH (UID \(m.uid) BODY[] {\(raw.utf8.count)}")
                out.append(Data(raw.utf8)); say(")")
            }
        }
        say("\(tag) OK done")
        // In odd pieces, as a network does.
        for i in stride(from: 0, to: out.count, by: 700) { c.send(content: out.subdata(in: i..<min(i + 700, out.count)), completion: .contentProcessed { _ in }) }
    }
}

@Suite("reading a mailbox") struct MailReaderTests {
    private let mails: [(uid: Int, raw: String)] = [
        (3, "Message-ID: <1@x>\r\nFrom: Delta <a@delta.com>\r\nSubject: Your Flight Receipt\r\nDate: Tue, 3 Jun 2025 10:00:00 +0000\r\n\r\nConfirmation code: GH4T9K\r\nSat, Aug 2, 2025\r\nDL 420  New York (JFK) 8:05 AM  Los Angeles (LAX) 11:20 AM\r\n"),
        (5, "Message-ID: <2@x>\r\nFrom: Sam <s@example.com>\r\nSubject: Lunch?\r\nDate: Tue, 3 Jun 2025 10:00:00 +0000\r\n\r\nDL 420 is what I'm on\r\n"),
        (9, "Message-ID: <3@x>\r\nFrom: Delta <a@delta.com>\r\nSubject: Your flight has a new time\r\nDate: Tue, 1 Jul 2025 10:00:00 +0000\r\n\r\nConfirmation code: GH4T9K\r\nSat, Aug 2, 2025\r\nDL 420  New York (JFK) 8:35 AM  Los Angeles (LAX) 11:50 AM\r\n"),
    ]

    private func read(gmail: Bool, password: String = "right \"one\"", since: Date? = nil) async throws -> ([FoundFlight], [String]) {
        let s = try MailStandIn(gmail: gmail, mails: mails)
        let port = await s.start()
        defer { s.listener.cancel() }
        let got = try await MailReader.flights(in: MailAccount(email: "sam@example.com", host: "127.0.0.1", port: port), password: password, since: since, plain: true) { _ in }
        return (got, s.heard)
    }

    @Test(.timeLimit(.minutes(1))) func findsTheFlightsAndTouchesNothing() async throws {
        for gmail in [true, false] {
            let (found, heard) = try await read(gmail: gmail, since: gmail ? nil : Date(timeIntervalSince1970: 1_700_000_000))
            #expect(found.map { "\($0.flight.number) \($0.flight.from) \($0.flight.to) \($0.flight.date) \($0.flight.depMin ?? 0) \($0.flight.code)" } == ["DL 420 JFK LAX 2025-08-02 515 GH4T9K"])
            let verbs = Set(heard.map { $0.split(separator: " ").dropFirst().first == "UID" ? $0.split(separator: " ")[2] : $0.split(separator: " ")[1] }.map(String.init))
            #expect(verbs == ["LOGIN", "CAPABILITY", "LIST", "EXAMINE", "SEARCH", "FETCH", "LOGOUT"])
            #expect(!heard.contains { $0.contains(" BODY[") })
            let boxes = Set(heard.filter { $0.contains("EXAMINE") }.map { $0.split(separator: "\"")[1] }.map(String.init))
            #expect(boxes == (gmail ? ["[Gmail]/Tous les messages"] : ["INBOX", "Travels"]))
            // The lunch email isn't opened.
            #expect(!heard.contains { $0.contains("BODY.PEEK[]") && $0.split(separator: " ")[3].split(separator: ",").contains("5") })
            if !gmail { #expect(heard.contains { $0.hasSuffix("SUBJECT \"flight\" SINCE 14-Nov-2023") }) }
        }
    }

    @Test(.timeLimit(.minutes(1))) func saysWhenThePasswordIsWrong() async throws {
        await #expect(throws: MailError.signIn("The email address or app password wasn't accepted.")) { try await read(gmail: true, password: "nope") }
    }

    @Test(.timeLimit(.minutes(1))) func saysWhenNobodyAnswers() async throws {
        let s = try MailStandIn(gmail: false, mails: [])
        let port = await s.start()
        s.listener.cancel()
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: MailError.cannotReach("127.0.0.1")) {
            try await MailReader.flights(in: MailAccount(email: "a@b.c", host: "127.0.0.1", port: port), password: "x", since: nil, plain: true) { _ in }
        }
    }

    @Test func whoseMailItIs() {
        func host(_ e: String) -> String {
            switch MailAccount.provider(for: e) { case .known(let p): p.host; case .closed(let n): "closed \(n)"; case .unknown(let h): "? \(h)" }
        }
        #expect(host("a@gmail.com") == "imap.gmail.com" && host("a@ICLOUD.com") == "imap.mail.me.com" && host("a@yahoo.co.uk") == "imap.mail.yahoo.com")
        #expect(host("a@outlook.com") == "closed Outlook" && host("a@example.org") == "? imap.example.org")
    }
}
