import Foundation
import Network
import HermesCore

// Looks through a mailbox for flights, straight from the phone to the mail provider (IMAP over TLS).
// The mailbox is opened read-only and emails are fetched without marking them read. Only emails that look
// like they're about a flight are opened, and only the flights in them are kept.

public struct MailAccount: Codable, Hashable, Sendable {
    public var email: String
    public var host: String
    public var port: Int
    /// The last time it was looked through to the end.
    public var checked: Date?

    public init(email: String, host: String, port: Int = 993, checked: Date? = nil) {
        self.email = email; self.host = host; self.port = port; self.checked = checked
    }

    /// Where to make the password that lets an app read mail, and how its provider names it.
    public struct Provider: Hashable, Sendable {
        public var name: String
        public var host: String
        public var passwordPage: String
    }

    public enum Lookup: Hashable, Sendable {
        case known(Provider)
        /// Its provider only lets in apps it has approved.
        case closed(String)
        case unknown(host: String)
    }

    public static func provider(for email: String) -> Lookup {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        switch domain {
        case "gmail.com", "googlemail.com":
            return .known(Provider(name: "Gmail", host: "imap.gmail.com", passwordPage: "https://myaccount.google.com/apppasswords"))
        case "icloud.com", "me.com", "mac.com":
            return .known(Provider(name: "iCloud", host: "imap.mail.me.com", passwordPage: "https://account.apple.com/account/manage"))
        case _ where domain.hasPrefix("yahoo.") || domain == "ymail.com" || domain == "rocketmail.com":
            return .known(Provider(name: "Yahoo", host: "imap.mail.yahoo.com", passwordPage: "https://login.yahoo.com/account/security"))
        case "aol.com":
            return .known(Provider(name: "AOL", host: "imap.aol.com", passwordPage: "https://login.aol.com/account/security"))
        case "fastmail.com", "fastmail.fm":
            return .known(Provider(name: "Fastmail", host: "imap.fastmail.com", passwordPage: "https://app.fastmail.com/settings/security/tokens"))
        case _ where domain.hasPrefix("outlook.") || domain.hasPrefix("hotmail.") || domain.hasPrefix("live.") || domain == "msn.com":
            return .closed("Outlook")
        case "proton.me", "protonmail.com", "pm.me":
            return .closed("Proton Mail")
        default:
            return .unknown(host: domain.isEmpty ? "" : "imap.\(domain)")
        }
    }
}

public struct MailProgress: Sendable, Hashable {
    public enum Step: Sendable, Hashable { case connecting, searching, sorting, reading }
    public var step: Step = .connecting
    /// Emails opened, of those worth opening.
    public var done = 0
    public var of = 0
    public var flights = 0
    public init() {}
}

public enum MailError: Error, LocalizedError, Equatable {
    case cannotReach(String), signIn(String), stopped(String)
    /// Google no longer lets Hermes in, and you can sign in again.
    case signedOut
    public var errorDescription: String? {
        switch self {
        case .cannotReach(let host): "Couldn't reach \(host). Check your connection and try again."
        case .signIn(let why): why
        case .stopped(let why): "The mail server stopped answering. \(why)"
        case .signedOut: "Google has signed Hermes out. Sign in again to carry on."
        }
    }
}

public enum MailReader {
    /// Every flight in a mailbox. `since` looks only at newer emails.
    public static func flights(in account: MailAccount, password: String, since: Date? = nil,
                               progress: @escaping @Sendable (MailProgress) -> Void) async throws -> [FoundFlight] {
        try await flights(in: account, password: password, since: since, plain: false, progress: progress)
    }

    /// `plain` is for the tests' stand-in, on this machine.
    static func flights(in account: MailAccount, password: String, since: Date?, plain: Bool,
                        progress: @escaping @Sendable (MailProgress) -> Void) async throws -> [FoundFlight] {
        let imap = IMAP(host: account.host, port: account.port, plain: plain)
        return try await withTaskCancellationHandler {
            do {
                let found = try await scan(imap, account, password, since, progress)
                await imap.close()
                return found
            } catch {
                await imap.close()
                if Task.isCancelled { throw CancellationError() }
                throw error
            }
        } onCancel: {
            Task { await imap.close() }
        }
    }

    private static func scan(_ imap: IMAP, _ account: MailAccount, _ password: String, _ since: Date?,
                             _ progress: @escaping @Sendable (MailProgress) -> Void) async throws -> [FoundFlight] {
        var p = MailProgress()
        progress(p)
        try await imap.connect()
        // Google shows its app passwords in four groups.
        let secret = account.host.hasSuffix("gmail.com") ? password.filter { !$0.isWhitespace } : password
        try await imap.logIn(account.email, secret)
        let gmail = try await imap.isGmail()

        p.step = .searching
        progress(p)
        var worth: [(box: String, uid: Int)] = [], ids: Set<String> = []
        for box in try await imap.mailboxes(gmail: gmail) {
            guard try await imap.open(box) else { continue }
            var uids: Set<Int> = []
            for q in searches(gmail: gmail, since: since) { uids.formUnion(try await imap.search(q)) }
            p.step = .sorting
            // The newest first: that's what someone watching will recognise.
            let sorted = uids.sorted(by: >)
            for batch in stride(from: 0, to: sorted.count, by: 200).map({ Array(sorted[$0..<min($0 + 200, sorted.count)]) }) {
                for (uid, head) in try await imap.headers(batch) {
                    let h = parseMailHeaders(head)
                    // The same email can be in two folders.
                    guard mayHaveFlight(subject: h.subject, from: h.from), h.id.isEmpty || ids.insert(h.id).inserted else { continue }
                    worth.append((box, uid))
                }
                p.of = worth.count
                progress(p)
            }
        }

        p.step = .reading
        progress(p)
        var read: [MailFlights] = [], at = 0
        while at < worth.count {
            let box = worth[at].box
            let batch = worth[at...].prefix(8).prefix { $0.box == box }.map(\.uid)
            _ = try await imap.open(box)
            for (uid, raw) in try await imap.messages(batch) {
                if let m = parseMail(raw, id: "\(box):\(uid)") {
                    let r = readFlights(m)
                    if !r.found.isEmpty || !r.cancelled.isEmpty || !r.cancelledCode.isEmpty { read.append(r) }
                }
            }
            at += batch.count
            p.done = at
            p.flights = settled(read).count
            progress(p)
        }
        await imap.logOut()
        return settled(read)
    }

    private static func searches(gmail: Bool, since: Date?) -> [String] {
        let words = ["flight", "itinerary", "ticket", "boarding pass", "trip", "travel", "reservation", "booking", "check-in", "airline", "airways", "confirmation"]
        if gmail { return gmailSearches(since: since).map { "X-GM-RAW \"\($0.replacingOccurrences(of: "\"", with: "\\\""))\"" } }
        let after = since.map { " SINCE \(day($0))" } ?? ""
        return words.map { "SUBJECT \"\($0)\"\(after)" }
    }

    /// "3-Jan-2027", in IMAP's English.
    private static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d-MMM-yyyy"
        return f.string(from: d)
    }
}

/// Just enough IMAP (RFC 3501) to look without touching: EXAMINE rather than SELECT, BODY.PEEK rather than BODY.
actor IMAP {
    /// One line of an answer, with the data it carried in place of each {123}.
    struct Line { var text: String; var data: [Data] }

    private let host: String
    private let connection: NWConnection
    private var buffer = Data()
    private var tag = 0
    private var closed = false
    private var opened: String?
    private static let quiet: Duration = .seconds(45)

    init(host: String, port: Int, plain: Bool) {
        self.host = host
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 993, using: plain ? .tcp : .tls)
    }

    func connect() async throws {
        let states = AsyncStream<NWConnection.State> { c in
            connection.stateUpdateHandler = { s in
                c.yield(s)
                switch s { case .ready, .failed, .cancelled: c.finish(); default: break }
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        // No connection waits for one; a person is watching this.
        let timer = Task { try await Task.sleep(for: .seconds(20)); connection.cancel() }
        defer { timer.cancel() }
        for await s in states {
            if case .ready = s {
                guard let hello = try? await line(), hello.text.hasPrefix("* OK") || hello.text.hasPrefix("* PREAUTH") else { break }
                return
            }
            if case .waiting = s { break }
        }
        connection.cancel()
        throw MailError.cannotReach(host)
    }

    func close() {
        guard !closed else { return }
        closed = true
        connection.cancel()
    }

    func logOut() async { _ = try? await run("LOGOUT") }

    func logIn(_ user: String, _ password: String) async throws {
        let (ok, text, _) = try await run("LOGIN \(quoted(user)) \(quoted(password))")
        guard !ok else { return }
        let why = text.lowercased()
        if why.contains("application-specific") || why.contains("app password") || why.contains("app-specific") {
            throw MailError.signIn("That's your usual password. It needs an app password, made just for this.")
        }
        if why.contains("disabled") || why.contains("not enabled") { throw MailError.signIn("IMAP is turned off for this mailbox. Turn it on in your mail's settings on the web, then try again.") }
        if why.contains("too many") || why.contains("limit") { throw MailError.signIn("The mail server says there have been too many tries. Wait a few minutes.") }
        throw MailError.signIn("The email address or app password wasn't accepted.")
    }

    func isGmail() async throws -> Bool {
        try await run("CAPABILITY").lines.contains { $0.text.uppercased().contains("X-GM-EXT-1") }
    }

    /// Everything but the bin, spam, drafts and what you've sent. Gmail has one that holds it all.
    func mailboxes(gmail: Bool) async throws -> [String] {
        var all: [(name: String, flags: String)] = []
        for l in try await run("LIST \"\" \"*\"").lines where l.text.hasPrefix("* LIST") {
            guard let m = l.text.firstMatch(of: /^\* LIST \(([^)]*)\) (?:"(?:[^"\\]|\\.)*"|NIL) (.*)$/) else { continue }
            var name = String(m.2).trimmingCharacters(in: .whitespaces)
            if let d = l.data.first, name.hasPrefix("{") { name = String(decoding: d, as: UTF8.self) } else if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 {
                name = String(name.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            }
            all.append((name, m.1.lowercased()))
        }
        if gmail, let everything = all.first(where: { $0.flags.contains("\\all") }) { return [everything.name] }
        let skip = ["\\noselect", "\\nonexistent", "\\trash", "\\junk", "\\drafts", "\\sent", "\\all", "\\flagged"]
        let named: Set<String> = ["trash", "deleted messages", "deleted items", "deleted", "junk", "junk e-mail", "spam", "bulk", "bulk mail", "drafts", "draft", "sent", "sent messages", "sent items", "outbox", "notes"]
        let keep = all.filter { b in !skip.contains { b.flags.contains($0) } && !named.contains((b.name.split(whereSeparator: { "/.".contains($0) }).last.map(String.init) ?? b.name).lowercased()) }.map(\.name)
        return keep.isEmpty ? ["INBOX"] : Array(keep.sorted { ($0.uppercased() == "INBOX" ? 0 : 1, $0) < ($1.uppercased() == "INBOX" ? 0 : 1, $1) }.prefix(60))
    }

    /// Opens a mailbox to read only.
    func open(_ box: String) async throws -> Bool {
        if opened == box { return true }
        let ok = try await run("EXAMINE \(quoted(box))").ok
        opened = ok ? box : nil
        return ok
    }

    func search(_ criteria: String) async throws -> [Int] {
        try await run("UID SEARCH \(criteria)").lines.filter { $0.text.hasPrefix("* SEARCH") }.flatMap { $0.text.dropFirst(8).split(separator: " ").compactMap { Int($0) } }
    }

    func headers(_ uids: [Int]) async throws -> [(Int, Data)] {
        try await fetch(uids, "(UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)])")
    }

    /// The emails themselves. A ticket's PDF comes last, so the first part is enough.
    func messages(_ uids: [Int]) async throws -> [(Int, Data)] {
        try await fetch(uids, "(UID BODY.PEEK[]<0.900000>)")
    }

    private func fetch(_ uids: [Int], _ what: String) async throws -> [(Int, Data)] {
        guard !uids.isEmpty else { return [] }
        let got = try await run("UID FETCH \(uids.map(String.init).joined(separator: ",")) \(what)").lines.compactMap { l -> (Int, Data)? in
            guard l.text.contains(" FETCH "), let d = l.data.first, let m = l.text.firstMatch(of: /\bUID (\d+)/), let uid = Int(m.1) else { return nil }
            return (uid, d)
        }
        let place = Dictionary(uids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return got.sorted { (place[$0.0] ?? 0) < (place[$1.0] ?? 0) }
    }

    // MARK: The conversation

    private func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").filter { !$0.isNewline } + "\""
    }

    private func run(_ command: String) async throws -> (ok: Bool, text: String, lines: [Line]) {
        tag += 1
        let mine = "h\(tag)"
        try await send(Data("\(mine) \(command)\r\n".utf8))
        var lines: [Line] = []
        while true {
            let l = try await line()
            if l.text.hasPrefix("\(mine) ") {
                let rest = l.text.dropFirst(mine.count + 1)
                return (rest.uppercased().hasPrefix("OK"), String(rest), lines)
            }
            if l.text.hasPrefix("* BYE"), !command.hasPrefix("LOGOUT") { throw MailError.stopped(String(l.text.dropFirst(6))) }
            lines.append(l)
        }
    }

    private func send(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: d, completion: .contentProcessed { e in
                if e != nil { c.resume(throwing: MailError.stopped("Try again.")) } else { c.resume() }
            })
        }
    }

    /// A line, and any data blocks it announces with {123} at its end.
    private func line() async throws -> Line {
        var out = Line(text: "", data: [])
        while true {
            let end = try await endOfLine()
            let text = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex..<buffer.index(end, offsetBy: 2))
            out.text += text
            guard let m = text.firstMatch(of: /\{(\d+)\}$/), let n = Int(m.1), n <= 20_000_000 else { return out }
            while buffer.count < n { try await more() }
            out.data.append(Data(buffer.prefix(n)))
            buffer.removeFirst(n)
        }
    }

    private func endOfLine() async throws -> Data.Index {
        let crlf = Data("\r\n".utf8)
        var from = buffer.startIndex
        while true {
            if let r = buffer.range(of: crlf, in: from..<buffer.endIndex) { return r.lowerBound }
            let seen = max(0, buffer.count - 1)
            try await more()
            from = buffer.index(buffer.startIndex, offsetBy: seen)
        }
    }

    private func more() async throws {
        let timer = Task { try await Task.sleep(for: Self.quiet); connection.cancel() }
        defer { timer.cancel() }
        let d: Data = try await withCheckedThrowingContinuation { c in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, _, error in
                if let data, !data.isEmpty { c.resume(returning: data) } else { c.resume(throwing: MailError.stopped(error == nil ? "It closed the connection." : "Try again.")) }
            }
        }
        buffer.append(d)
    }
}
