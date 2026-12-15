import Foundation

// Trip files: a whole trip as one JSON file, to share a trip with friends or to import one that
// someone's own Claude wrote (it follows ios/Hermes/Resources/TripFileGuide.md).
//
// The format is the server's import/export format (server/admin.go importedTrip; `hermes import
// file.json` reads it): {trip, members, places, bookings, items, legs, facts}, shaped like
// TripState's JSON. Members carry their ids; the other collections are maps from id to object.
//
// Reading is forgiving, because people (and their Claude) write these by hand: the JSON may sit
// in a chat reply, collections may be lists, ids may be missing or odd, people may be named
// instead of referenced, times may read "9:05 pm". Every fix is explained in plain sentences in
// `notes`. Only a file with no trip in it, or a trip with no name or real dates, fails.

/// Why a trip file couldn't be read, in a sentence for people.
public struct TripFileError: LocalizedError, Sendable, Hashable {
    public var message: String

    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { message }
}

public enum TripFile {
    public struct Imported: Sendable {
        public var state: TripState
        /// What was fixed or left out, in plain sentences (at most about 20).
        public var notes: [String]

        public init(state: TripState, notes: [String]) {
            self.state = state; self.notes = notes
        }
    }

    /// The longest trip a file may hold, in days. The server sets no limit of its own; the apps
    /// lay out at most 120 days of a trip (`datesOf`).
    public static let maxDays = 120

    /// Notes past this many are counted ("…and 4 more").
    public static let maxNotes = 20

    /// Lenient import. `tripID` becomes state.trip.id (a fresh id is generated when nil).
    public static func read(_ data: Data, tripID: String? = nil) throws -> Imported {
        guard !data.isEmpty else { throw TripFileError("The file is empty.") }
        guard let text = decodeText(data) else {
            throw TripFileError("This file isn't text, so it can't be a trip file.")
        }
        return try read(text: text, tripID: tripID)
    }

    /// Lenient import of a file's text, or of a chat reply with the file in it.
    public static func read(text: String, tripID: String? = nil) throws -> Imported {
        let bytes = Array(text.utf8)
        let range = try locateJSON(bytes)
        var parser = LooseJSON(bytes, range)
        let root: JV
        do {
            root = try parser.parse()
        } catch let failure as LooseJSON.Failure {
            throw syntaxError(failure, bytes)
        }
        return try TripReader(tripID: tripID).run(root)
    }

    /// Export in the Hermes import format: pretty-printed, keys sorted. Attachments (the files
    /// aren't in it), legs' `simulated` and bookings' `private` are left out. Without
    /// `includePrivate`, every booking's confirmation code is blanked and its details dropped.
    public static func write(_ state: TripState, includePrivate: Bool) -> Data {
        var s = state
        for (id, item) in state.items where item.attachments != nil {
            s.items[id]?.attachments = nil
        }
        for (id, leg) in state.legs where leg.simulated != nil {
            s.legs[id]?.simulated = nil
        }
        for id in state.bookings.keys {
            s.bookings[id]?.isPrivate = nil
            if !includePrivate {
                s.bookings[id]?.confirmation = ""
                s.bookings[id]?.details = nil
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(s)) ?? Data()
    }

    // MARK: - Finding the JSON

    private static func decodeText(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(3))
        if head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if head == [0xEF, 0xBB, 0xBF] { return String(data: data.dropFirst(3), encoding: .utf8) }
        return String(data: data, encoding: .utf8)
    }

    /// Where the trip's JSON is: a ```json block if there is one (a pasted chat reply), else
    /// another fenced block that holds an object, else the outermost { … }.
    private static func locateJSON(_ b: [UInt8]) throws -> Range<Int> {
        var blocks: [(lang: String, range: Range<Int>)] = []
        var open: (lang: String, start: Int)?
        var lineStart = 0
        while lineStart < b.count {
            var lineEnd = lineStart
            while lineEnd < b.count && b[lineEnd] != 0x0A { lineEnd += 1 }
            var p = lineStart
            while p < lineEnd && (b[p] == 0x20 || b[p] == 0x09) { p += 1 }
            if lineEnd - p >= 3 && b[p] == 0x60 && b[p + 1] == 0x60 && b[p + 2] == 0x60 {
                if let o = open {
                    blocks.append((o.lang, o.start..<lineStart))
                    open = nil
                } else {
                    var q = p + 3
                    while q < lineEnd && b[q] == 0x60 { q += 1 }
                    let info = String(decoding: b[q..<lineEnd], as: UTF8.self).lowercased()
                    let lang = info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                    open = (lang, min(lineEnd + 1, b.count))
                }
            }
            lineStart = lineEnd + 1
        }
        if let o = open { blocks.append((o.lang, o.start..<b.count)) } // never closed: the rest
        func firstByte(_ r: Range<Int>) -> UInt8? {
            r.lazy.map { b[$0] }.first { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }
        }
        let filled = blocks.filter { firstByte($0.range) != nil }
        if let j = filled.first(where: { ["json", "jsonc", "json5"].contains($0.lang) }) { return j.range }
        if let j = filled.first(where: { firstByte($0.range) == UInt8(ascii: "{") }) { return j.range }
        guard let first = b.firstIndex(of: UInt8(ascii: "{")), let last = b.lastIndex(of: UInt8(ascii: "}")),
              first < last else {
            throw TripFileError("This isn't a trip file: there's no JSON in it (a trip file starts with { and ends with }).")
        }
        return first..<(last + 1)
    }

    private static func syntaxError(_ f: LooseJSON.Failure, _ b: [UInt8]) -> TripFileError {
        var msg = "This trip file isn't valid JSON: "
        if f.atEnd {
            msg += "it ends before every { and [ is closed. Was the end cut off?"
        } else {
            let line = b[..<min(f.offset, b.count)].reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
            msg += "on line \(line), \(f.message)."
        }
        // “ ” and ‘ ’: a text editor's quotes where JSON needs straight ones.
        let at = f.offset
        if at + 2 < b.count, b[at] == 0xE2, b[at + 1] == 0x80, (0x98...0x9D).contains(b[at + 2]) {
            msg += " It has curly quotes (“ ”) where JSON needs straight ones (\")."
        }
        return TripFileError(msg)
    }
}

// MARK: - Loose JSON

/// A JSON value that keeps object keys in file order (the order plans are listed in matters).
private enum JV {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JV])
    case object(JO)
}

private struct JO {
    var pairs: [(key: String, value: JV)]

    init(_ pairs: [(key: String, value: JV)]) { self.pairs = pairs }

    /// The value of the first of `keys` that is there, not null and not blank text ("" means
    /// "don't know"). A repeated key: its last value.
    func get(_ keys: String...) -> JV? {
        for k in keys {
            guard let v = pairs.last(where: { $0.key == k })?.value, !v.isNull else { continue }
            if case .string(let s) = v, s.trimmed.isEmpty { continue }
            return v
        }
        return nil
    }
}

private func numberText(_ n: Double) -> String {
    n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// For matching names: trimmed, lowercased, inner runs of spaces as one.
    var folded: String { split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
}

private extension JV {
    var isNull: Bool { if case .null = self { true } else { false } }
    var object: JO? { if case .object(let o) = self { o } else { nil } }
    var array: [JV]? { if case .array(let a) = self { a } else { nil } }
    var isNumber: Bool { if case .number = self { true } else { false } }

    /// Text that isn't blank: a string as written, or a number as text.
    var text: String? {
        switch self {
        case .string(let s): s.trimmed.isEmpty ? nil : s
        case .number(let n): numberText(n)
        default: nil
        }
    }

    /// A number, or text that is one ("1,480.50").
    var number: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s):
            guard let n = Double(s.trimmed.replacingOccurrences(of: ",", with: "")), n.isFinite else { return nil }
            return n
        default: return nil
        }
    }

    /// A number rounded to a whole one.
    var rounded: Int? {
        guard let n = number, abs(n) < 1e12 else { return nil }
        return Int(jsRound(n))
    }

    var bool: Bool? {
        switch self {
        case .bool(let b): b
        case .string(let s): ["true", "yes"].contains(s.folded) ? true : ["false", "no"].contains(s.folded) ? false : nil
        case .number(let n): n == 1 ? true : n == 0 ? false : nil
        default: nil
        }
    }

    /// Any value as one line of text (booking details and facts are text).
    var flat: String? {
        switch self {
        case .null: nil
        case .bool(let b): b ? "true" : "false"
        case .number(let n): numberText(n)
        case .string(let s): s
        case .array(let a): a.compactMap(\.flat).joined(separator: ", ")
        case .object(let o): o.pairs.compactMap { p in p.value.flat.map { "\(p.key): \($0)" } }.joined(separator: ", ")
        }
    }

    /// How a value reads in a note.
    var shown: String {
        switch self {
        case .string(let s): "\"\(s.count > 40 ? String(s.prefix(40)) + "…" : s)\""
        case .number(let n): numberText(n)
        case .bool(let b): b ? "true" : "false"
        case .null: "null"
        case .array: "a list"
        case .object: "a { … } section"
        }
    }

    var json: JSONValue {
        switch self {
        case .null: .null
        case .bool(let b): .bool(b)
        case .number(let n): .number(n)
        case .string(let s): .string(s)
        case .array(let a): .array(a.map(\.json))
        case .object(let o): .object(Dictionary(o.pairs.map { ($0.key, $0.value.json) }, uniquingKeysWith: { _, b in b }))
        }
    }
}

/// JSON as people and chat replies write it: standard JSON, plus // and /* */ comments,
/// trailing commas, 'single quotes' and bare keys. Offsets are into the whole text, so errors
/// can name the line.
private struct LooseJSON {
    struct Failure: Error {
        var offset: Int
        var message: String
        var atEnd = false
    }

    let b: [UInt8]
    let end: Int
    var i: Int
    var depth = 0

    init(_ bytes: [UInt8], _ range: Range<Int>) {
        b = bytes; i = range.lowerBound; end = range.upperBound
    }

    mutating func parse() throws -> JV {
        skip()
        let v = try value()
        skip()
        if i < end { throw Failure(offset: i, message: "there's more after the end of the trip, at \(near(i))") }
        return v
    }

    private func near(_ at: Int) -> String {
        var e = at
        while e < end && e - at < 24 && b[e] != 0x0A && b[e] != 0x0D { e += 1 }
        let s = String(decoding: b[at..<e], as: UTF8.self)
        return s.isEmpty ? "the end of the line" : "“\(s)”"
    }

    private func ended() -> Failure { Failure(offset: end, message: "", atEnd: true) }

    private mutating func skip() {
        while i < end {
            let c = b[i]
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
                i += 1
            } else if c == 0xEF, i + 2 < end, b[i + 1] == 0xBB, b[i + 2] == 0xBF { // byte order mark
                i += 3
            } else if c == 0xC2, i + 1 < end, b[i + 1] == 0xA0 { // no-break space
                i += 2
            } else if c == UInt8(ascii: "/"), i + 1 < end, b[i + 1] == UInt8(ascii: "/") {
                while i < end && b[i] != 0x0A { i += 1 }
            } else if c == UInt8(ascii: "/"), i + 1 < end, b[i + 1] == UInt8(ascii: "*") {
                i += 2
                while i < end && !(b[i] == UInt8(ascii: "*") && i + 1 < end && b[i + 1] == UInt8(ascii: "/")) { i += 1 }
                i = min(i + 2, end)
            } else {
                return
            }
        }
    }

    private mutating func value() throws -> JV {
        guard i < end else { throw ended() }
        switch b[i] {
        case UInt8(ascii: "{"): return try object()
        case UInt8(ascii: "["): return try array()
        case UInt8(ascii: "\""), UInt8(ascii: "'"): return .string(try string())
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return try number()
        default:
            let start = i
            switch word() {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default:
                throw Failure(offset: start,
                              message: "a value (text in quotes, a number, true, false, a list or a { } section) should start at \(near(start))")
            }
        }
    }

    private mutating func object() throws -> JV {
        i += 1
        depth += 1
        if depth > 64 { throw Failure(offset: i, message: "it nests sections too deeply") }
        var pairs: [(key: String, value: JV)] = []
        while true {
            skip()
            guard i < end else { throw ended() }
            if b[i] == UInt8(ascii: "}") { i += 1; break }
            let key: String
            if b[i] == UInt8(ascii: "\"") || b[i] == UInt8(ascii: "'") {
                key = try string()
            } else {
                let start = i
                key = word()
                if key.isEmpty {
                    throw Failure(offset: start, message: "a field name in quotes should start at \(near(start))")
                }
            }
            skip()
            guard i < end else { throw ended() }
            guard b[i] == UInt8(ascii: ":") else {
                throw Failure(offset: i, message: "a colon (:) is missing after \"\(key)\"")
            }
            i += 1
            skip()
            pairs.append((key, try value()))
            let after = i
            skip()
            guard i < end else { throw ended() }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "}") { i += 1; break }
            throw Failure(offset: after, message: "a comma (or a closing }) is missing before \(near(i))")
        }
        depth -= 1
        return .object(JO(pairs))
    }

    private mutating func array() throws -> JV {
        i += 1
        depth += 1
        if depth > 64 { throw Failure(offset: i, message: "it nests lists too deeply") }
        var out: [JV] = []
        while true {
            skip()
            guard i < end else { throw ended() }
            if b[i] == UInt8(ascii: "]") { i += 1; break }
            out.append(try value())
            let after = i
            skip()
            guard i < end else { throw ended() }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "]") { i += 1; break }
            throw Failure(offset: after, message: "a comma (or a closing ]) is missing before \(near(i))")
        }
        depth -= 1
        return .array(out)
    }

    /// Letters, digits, _ and $: true/false/null, or a bare key.
    private mutating func word() -> String {
        let start = i
        while i < end {
            let c = b[i]
            let letter = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)
            guard letter || (c >= 0x30 && c <= 0x39) || c == 0x5F || c == 0x24 else { break }
            i += 1
        }
        return String(decoding: b[start..<i], as: UTF8.self)
    }

    private mutating func number() throws -> JV {
        let start = i
        i += 1
        while i < end {
            let c = b[i]
            let ok = (c >= 0x30 && c <= 0x39) || c == UInt8(ascii: ".") || c == UInt8(ascii: "e") || c == UInt8(ascii: "E")
                || c == UInt8(ascii: "+") || c == UInt8(ascii: "-")
            if !ok { break }
            i += 1
        }
        let s = String(decoding: b[start..<i], as: UTF8.self)
        guard let n = Double(s), n.isFinite else {
            throw Failure(offset: start, message: "\(near(start)) isn't a number")
        }
        return .number(n)
    }

    private mutating func hex4() -> UInt32? {
        guard i + 4 <= end, let v = UInt32(String(decoding: b[i..<(i + 4)], as: UTF8.self), radix: 16) else { return nil }
        i += 4
        return v
    }

    private mutating func string() throws -> String {
        let quote = b[i]
        let start = i
        i += 1
        var buf: [UInt8] = []
        while i < end {
            let c = b[i]
            if c == quote {
                i += 1
                return String(decoding: buf, as: UTF8.self)
            }
            guard c == UInt8(ascii: "\\") else {
                buf.append(c)
                i += 1
                continue
            }
            i += 1
            guard i < end else { break }
            let e = b[i]
            i += 1
            switch e {
            case UInt8(ascii: "n"): buf.append(0x0A)
            case UInt8(ascii: "t"): buf.append(0x09)
            case UInt8(ascii: "r"): buf.append(0x0D)
            case UInt8(ascii: "b"): buf.append(0x08)
            case UInt8(ascii: "f"): buf.append(0x0C)
            case UInt8(ascii: "u"):
                guard var u = hex4() else {
                    throw Failure(offset: i - 2, message: "a text value has a broken \\u code")
                }
                if (0xD800..<0xDC00).contains(u), i + 1 < end, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") {
                    let save = i
                    i += 2
                    if let lo = hex4(), (0xDC00..<0xE000).contains(lo) {
                        u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
                    } else {
                        i = save
                    }
                }
                buf.append(contentsOf: Array(String(Character(Unicode.Scalar(u) ?? "\u{FFFD}")).utf8))
            default: buf.append(e) // \" \\ \/ \' and anything else, as written
            }
        }
        throw Failure(offset: start, message: "the text that starts at \(near(start)) never ends (a closing quote is missing)")
    }
}

// MARK: - Reading a trip

private struct Entry {
    /// The key in a map ("places": {"louvre": {…}}), nil in a list.
    var key: String?
    var obj: JO
    var rawID: String? { obj.get("id")?.text?.trimmed ?? key }
}

/// What a booking made inline on a plan takes from that plan when it doesn't say.
private struct PlanHint {
    var title: String
    var day: String?
    var start: Int?
    var endDay: String?
    var endMin: Int?
    var placeId: String?
    var kind: Kind?
}

/// A flight or train leg as read, before missing zones are filled in.
private struct RawSegment {
    var number = "", from = "", to = "", depDate = "", depTime = "", arrDate = "", arrTime = ""
    var fromTz: String?
    var toTz: String?
}

private let memberPalette = ["#3b6cf6", "#d9622b", "#1f9d6b", "#a43fd1", "#c2410c", "#0e7490", "#be185d", "#4d7c0f"]

private enum Fields {
    static let top: Set<String> = ["trip", "members", "people", "places", "bookings", "items", "plans", "legs", "facts"]
    static let trip: Set<String> = ["id", "name", "startDate", "endDate", "tz", "timezone", "timeZone", "dayZones", "settings"]
    static let member: Set<String> = ["id", "name", "color"]
    static let place: Set<String> = ["id", "name", "lat", "lng", "city", "area", "address", "gid", "hours", "tz"]
    static let booking: Set<String> = ["id", "type", "title", "provider", "confirmation", "startDate", "startTime", "startTz",
                                       "endDate", "endTime", "endTz", "city", "placeId", "place", "costCents", "cost",
                                       "currency", "cancelBy", "travelers", "details", "segments", "private"]
    static let segment: Set<String> = ["number", "from", "to", "depDate", "depTime", "fromTz", "arrDate", "arrTime", "toTz",
                                       "fromPlaceId", "toPlaceId"]
    static let item: Set<String> = ["id", "kind", "type", "title", "name", "notes", "day", "dayNumber", "startMin", "start",
                                    "startTime", "time", "durationMin", "duration", "end", "endTime", "orderKey", "placeId",
                                    "place", "bookingId", "booking", "locked", "status", "city", "votes", "createdBy", "link",
                                    "costCents", "cost", "currency", "attachments", "role", "padBefore", "padAfter"]
    static let leg: Set<String> = ["id", "from", "to", "mode", "minutes", "source", "note", "simulated", "inputsHash"]
    static let fact: Set<String> = ["id", "item", "member", "rows"]
}

private let kindWords: [String: Kind] = [
    "sight": .sights, "sightseeing": .sights, "attraction": .sights, "activity": .sights, "viewpoint": .sights,
    "restaurant": .food, "meal": .food, "breakfast": .food, "brunch": .food, "lunch": .food, "dinner": .food,
    "cafe": .food, "café": .food, "coffee": .food,
    "museum": .culture, "temple": .culture, "shrine": .culture, "gallery": .culture, "church": .culture,
    "bar": .nightlife, "club": .nightlife, "pub": .nightlife,
    "hike": .nature, "park": .nature, "beach": .nature, "garden": .nature,
    "shop": .shopping, "market": .shopping, "mall": .shopping,
    "flight": .transit, "train": .transit, "bus": .transit, "ferry": .transit, "transfer": .transit,
    "hotel": .stay, "lodging": .stay, "check-in": .stay, "checkin": .stay,
]

private let bookingWords: [String: BookingType] = [
    "plane": .flight, "lodging": .hotel, "accommodation": .hotel, "airbnb": .hotel, "stay": .hotel, "rail": .train,
    "rental": .car, "reservation": .restaurant, "dinner": .restaurant, "tour": .ticket, "activity": .ticket,
    "event": .ticket,
]

private let legWords: [String: LegMode] = [
    "metro": .transit, "subway": .transit, "bus": .transit, "tram": .transit, "car": .drive, "plane": .flight,
    "walking": .walk, "driving": .drive, "cab": .taxi, "rail": .train,
]

private let everyoneWords: Set<String> = ["everyone", "everybody", "all"]

/// Zone ids by lowercase, for names written in another case or with spaces.
private let knownZones: [(lower: String, id: String)] = TimeZone.knownTimeZoneIdentifiers.map { ($0.lowercased(), $0) }

/// The IANA zone a text names: "Asia/Tokyo" (any case), "JST", "Tokyo". nil when none.
private func ianaZone(_ raw: String) -> String? {
    let s = raw.trimmed
    guard !s.isEmpty, s.utf8.count <= 64 else { return nil }
    // The server takes IANA names (Go's time.LoadLocation): "Area/City", or UTC. Foundation also
    // takes abbreviations like "JST" as ids, which the server doesn't.
    if s.contains("/") || s == "UTC" || s == "GMT", TimeZone(identifier: s) != nil { return s }
    let lower = s.lowercased().replacingOccurrences(of: " ", with: "_")
    if lower == "utc" || lower == "gmt" { return lower.uppercased() }
    if let z = knownZones.first(where: { $0.lower == lower }) { return z.id }
    if !s.contains("/"), let id = TimeZone(abbreviation: s.uppercased())?.identifier, id.contains("/") { return id }
    if !s.contains("/"), let z = knownZones.first(where: { $0.lower.hasSuffix("/" + lower) }) { return z.id }
    return nil
}

/// A real calendar date written YYYY-MM-DD (a time after it is ignored).
private func realDate(_ raw: String) -> String? {
    var s = raw.trimmed
    if s.count > 10 {
        let at = s.index(s.startIndex, offsetBy: 10)
        guard s[at] == "T" || s[at] == " " else { return nil }
        s = String(s[..<at])
    }
    guard let day = epochDay(s), isoDate(day) == s else { return nil }
    return s
}

/// Minutes after midnight of a clock time: "09:05", "9:05", "9.05", "21:05:00", "9:05 pm",
/// "9pm", "noon". 24:00 is 1440. nil when it isn't one.
private func clockMinutes(_ raw: String) -> Int? {
    var s = raw.folded
    if s == "noon" { return 720 }
    if s == "midnight" { return 0 }
    var pm: Bool?
    for (suffix, isPM) in [("a.m.", false), ("p.m.", true), ("am", false), ("pm", true)] where s.hasSuffix(suffix) {
        pm = isPM
        s = String(s.dropLast(suffix.count)).trimmed
        break
    }
    let parts = s.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "." || $0 == "h" })
    guard (1...3).contains(parts.count),
          parts.allSatisfy({ !$0.isEmpty && $0.count <= 2 && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
          parts.dropFirst().allSatisfy({ $0.count == 2 }),
          let h = Int(parts[0]) else { return nil }
    let m = parts.count > 1 ? Int(parts[1]) ?? 99 : 0
    guard m < 60 else { return nil }
    if let pm {
        guard (1...12).contains(h) else { return nil }
        return (h % 12 + (pm ? 12 : 0)) * 60 + m
    }
    guard parts.count > 1 else { return nil } // a bare "9" could be either
    if h == 24 && m == 0 { return 1440 }
    return h < 24 ? h * 60 + m : nil
}

/// A date and time in one ("2027-03-21T09:00", "2027-03-21 9:00 pm").
private func dateAndClock(_ raw: String) -> (day: String, min: Int)? {
    let s = raw.trimmed
    guard s.count > 11, let day = realDate(String(s.prefix(10))) else { return nil }
    var rest = String(s.dropFirst(11))
    if let z = rest.firstIndex(where: { $0 == "Z" || $0 == "+" }) { rest = String(rest[..<z]) }
    guard let m = clockMinutes(rest), m < 1440 else { return nil }
    return (day, m)
}

/// Minutes of a length: 90, "90", "90m", "1h", "1h 30m", "1.5h", "2 hours", "1:30". nil when it isn't one.
private func durationMinutes(_ v: JV) -> Int? {
    if case .number(let n) = v { return n.isFinite && abs(n) < 1e9 ? Int(jsRound(n)) : nil }
    guard let s = v.text?.folded else { return nil }
    if let n = Double(s) { return n.isFinite && abs(n) < 1e9 ? Int(jsRound(n)) : nil }
    if s.contains(":") {
        let p = s.split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), m < 60 else { return nil }
        return h * 60 + m
    }
    let units: [String: Double] = ["h": 60, "hr": 60, "hrs": 60, "hour": 60, "hours": 60, "m": 1, "min": 1, "mins": 1,
                                   "minute": 1, "minutes": 1, "d": 1440, "day": 1440, "days": 1440]
    var total = 0.0
    var found = false
    var chars = Array(s.replacingOccurrences(of: " and ", with: " "))
    chars.removeAll { $0 == "," }
    var k = 0
    while k < chars.count {
        while k < chars.count && chars[k] == " " { k += 1 }
        if k == chars.count { break }
        let n0 = k
        while k < chars.count && (chars[k].isNumber || chars[k] == ".") { k += 1 }
        guard k > n0, let n = Double(String(chars[n0..<k])) else { return nil }
        while k < chars.count && chars[k] == " " { k += 1 }
        let u0 = k
        while k < chars.count && chars[k].isLetter { k += 1 }
        guard let unit = units[String(chars[u0..<k])] else { return nil }
        total += n * unit
        found = true
    }
    return found && total < 1e9 ? Int(jsRound(total)) : nil
}

/// A character the server allows in an id (`^[A-Za-z0-9_-]{1,64}$`).
private func isIDChar(_ u: Unicode.Scalar) -> Bool {
    u.isASCII && (u.properties.isAlphabetic || ("0"..."9").contains(u) || u == "_" || u == "-")
}

private func isValidID(_ s: String) -> Bool {
    !s.isEmpty && s.utf8.count <= 64 && s.unicodeScalars.allSatisfy(isIDChar)
}

/// The id with each run of other characters as one "-" ("my place!" is "my-place"), at most 64.
/// nil when nothing is left.
private func cleanID(_ raw: String) -> String? {
    var out = ""
    var gap = false
    for u in raw.unicodeScalars {
        if isIDChar(u) {
            if gap && !out.isEmpty && !out.hasSuffix("-") && u != "-" { out += "-" }
            out.unicodeScalars.append(u)
            gap = false
        } else {
            gap = true
        }
    }
    out = String(out.prefix(64))
    return out.isEmpty ? nil : out
}

private func kindOf(_ word: String) -> Kind? {
    let w = word.folded.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
    if let k = Kind(rawValue: w) ?? kindWords[w] { return k }
    if w.hasSuffix("s") { return Kind(rawValue: String(w.dropLast())) ?? kindWords[String(w.dropLast())] }
    return nil
}

private func bookingTypeOf(_ word: String) -> BookingType? {
    let w = word.folded
    if let t = BookingType(rawValue: w) ?? bookingWords[w] { return t }
    if w.hasSuffix("s") { return BookingType(rawValue: String(w.dropLast())) ?? bookingWords[String(w.dropLast())] }
    return nil
}

private func kindFor(_ t: BookingType) -> Kind {
    switch t {
    case .flight, .train, .car: .transit
    case .hotel: .stay
    case .restaurant: .food
    case .ticket: .sights
    }
}

private func typeName(_ t: BookingType) -> String { t.rawValue.prefix(1).uppercased() + t.rawValue.dropFirst() }

private func clip(_ s: String, _ n: Int) -> String {
    s.unicodeScalars.count <= n ? s : String(String.UnicodeScalarView(s.unicodeScalars.prefix(n)))
}

private final class TripReader {
    let tripID: String?
    var notes: [String] = []
    var unknownFields: [(what: String, fields: [String])] = []
    var renamed: [(from: String, to: String)] = []
    var counters: [String: Int] = [:]
    var attachmentsDropped = 0

    var trip = Trip(id: "", name: "", startDate: "", endDate: "", tz: "UTC")
    var currency = "USD"

    var members: [Member] = []
    var memberIDs: [String: String] = [:]
    var memberTaken = Set<String>()

    var places: [String: Place] = [:]
    var placeOrder: [String] = []
    var placeIDs: [String: String] = [:]
    var placeTaken = Set<String>()

    var bookings: [String: Booking] = [:]
    var bookingOrder: [String] = []
    var bookingIDs: [String: String] = [:]
    var bookingTaken = Set<String>()

    var items: [String: Item] = [:]
    var itemOrder: [String] = []
    var itemIDs: [String: String] = [:]
    var itemTaken = Set<String>()

    var legs: [String: Leg] = [:]
    var facts: [String: Fact] = [:]

    init(tripID: String?) { self.tripID = tripID }

    func note(_ s: String) { notes.append(s) }

    func run(_ root: JV) throws -> TripFile.Imported {
        guard let top = root.object else {
            throw TripFileError("This isn't a trip file: it should be one { … } section with the trip in it.")
        }
        let tripObj: JO
        if let t = top.get("trip") {
            guard let o = t.object else {
                throw TripFileError("This isn't a trip file: its \"trip\" section should be { … } with the trip's name and dates.")
            }
            tripObj = o
            check(top, "the file", Fields.top)
        } else if top.get("name") != nil, top.get("startDate") != nil {
            // The trip's own fields at the top, beside its collections.
            tripObj = JO(top.pairs.filter { Fields.trip.contains($0.key) })
            check(JO(top.pairs.filter { !Fields.trip.contains($0.key) }), "the file", Fields.top)
            note("The trip's name and dates weren't in a \"trip\" section, so they were read from the top of the file.")
        } else {
            throw TripFileError("This isn't a trip file: there's no \"trip\" section.")
        }
        try readTrip(tripObj, top)
        readMembers(top.get("members", "people"))
        readPlaces(top.get("places"))
        readBookings(top.get("bookings"))
        readItems(top.get("items", "plans"))
        readLegs(top.get("legs"))
        readFacts(top.get("facts"))

        if attachmentsDropped > 0 {
            note("Left out \(attachmentsDropped) attached \(attachmentsDropped == 1 ? "file" : "files"): a trip file doesn't carry the files themselves.")
        }
        if let first = renamed.first {
            let n = renamed.count
            note("Changed \(n) \(n == 1 ? "id" : "ids") to use only letters, digits, - and _ (\"\(first.from)\" is now \"\(first.to)\").")
        }
        for u in unknownFields {
            let shown = u.fields.prefix(6).map { "\"\($0)\"" }.joined(separator: ", ")
            let more = u.fields.count > 6 ? " and \(u.fields.count - 6) more" : ""
            note("Ignored fields Hermes doesn't use in \(u.what): \(shown)\(more).")
        }
        var out = notes
        if out.count > TripFile.maxNotes {
            let extra = out.count - TripFile.maxNotes
            out = Array(out.prefix(TripFile.maxNotes)) + ["…and \(extra) more."]
        }
        let state = TripState(trip: trip, members: members, places: places, bookings: bookings, items: items,
                              legs: legs, facts: facts)
        return TripFile.Imported(state: state, notes: out)
    }

    // MARK: Helpers

    func check(_ o: JO, _ what: String, _ known: Set<String>) {
        for (k, _) in o.pairs where !known.contains(k) {
            if let n = unknownFields.firstIndex(where: { $0.what == what }) {
                if !unknownFields[n].fields.contains(k) { unknownFields[n].fields.append(k) }
            } else {
                unknownFields.append((what, [k]))
            }
        }
    }

    /// A collection as entries in file order: a list of objects, or a map from id to object.
    /// `shorthand` names the field a bare text stands for (["Sam", "Maya"] are names).
    func entries(_ v: JV?, _ section: String, _ what: String, shorthand: String?) -> [Entry] {
        guard let v else { return [] }
        var out: [Entry] = []
        var bad = 0
        func add(_ key: String?, _ x: JV) {
            if let o = x.object {
                out.append(Entry(key: key, obj: o))
            } else if let s = shorthand, x.text != nil {
                out.append(Entry(key: key, obj: JO([(s, x)])))
            } else {
                bad += 1
            }
        }
        switch v {
        case .array(let a): for x in a { add(nil, x) }
        case .object(let o): for (k, x) in o.pairs { add(k, x) }
        default:
            note("\"\(section)\" should be a list [ … ] or a map { … }, so it was left out.")
            return []
        }
        if bad > 0 { note("Left out \(bad) \(what) that \(bad == 1 ? "wasn't" : "weren't") written as { … }.") }
        return out
    }

    func fresh(_ prefix: String, _ taken: inout Set<String>) -> String {
        var n = counters[prefix, default: 0]
        repeat { n += 1 } while taken.contains("\(prefix)\(n)")
        counters[prefix] = n
        taken.insert("\(prefix)\(n)")
        return "\(prefix)\(n)"
    }

    /// Ids for a collection: given ones first (cleaned, and made unique), so generated ones never
    /// take them; then generated ones. `map` takes every original id and key to the new id.
    func assignIDs(_ es: [Entry], prefix: String, what: String, taken: inout Set<String>,
                   map: inout [String: String]) -> [String] {
        var ids = [String?](repeating: nil, count: es.count)
        for (n, e) in es.enumerated() {
            guard let raw = e.rawID, var id = isValidID(raw) ? raw : cleanID(raw) else { continue }
            if id != raw { renamed.append((raw, id)) }
            if taken.contains(id) {
                let base = String(id.prefix(58))
                var k = 2
                while taken.contains("\(base)-\(k)") { k += 1 }
                note("Two \(what) had the id \"\(id)\", so the second is now \"\(base)-\(k)\".")
                id = "\(base)-\(k)"
            }
            taken.insert(id)
            ids[n] = id
            if map[raw] == nil { map[raw] = id }
            if let key = e.key, map[key] == nil { map[key] = id }
        }
        for n in es.indices where ids[n] == nil {
            let id = fresh(prefix, &taken)
            ids[n] = id
            if let raw = es[n].rawID, map[raw] == nil { map[raw] = id }
            if let key = es[n].key, map[key] == nil { map[key] = id }
        }
        return ids.map { $0 ?? "" }
    }

    /// An id given inline (a place or booking written inside a plan), or a fresh one.
    func inlineID(_ o: JO, prefix: String, taken: inout Set<String>, map: inout [String: String]) -> String {
        if let raw = o.get("id")?.text?.trimmed, let id = isValidID(raw) ? raw : cleanID(raw), !taken.contains(id) {
            if id != raw { renamed.append((raw, id)) }
            taken.insert(id)
            if map[raw] == nil { map[raw] = id }
            return id
        }
        return fresh(prefix, &taken)
    }

    func date(_ v: JV?, _ what: String) -> String? {
        guard let v else { return nil }
        if let s = v.text, let d = realDate(s) { return d }
        note("\(what) \(v.shown) isn't a real date written like 2027-03-20, so it was left out.")
        return nil
    }

    /// A clock time as stored ("HH:MM"), or nil (with a note when there was one that couldn't be read).
    func clockField(_ v: JV?, _ what: String) -> String? {
        guard let v else { return nil }
        if let s = v.text, let m = clockMinutes(s), m < 1440 { return hhmm(m) }
        note("\(what) \(v.shown) isn't a time like 09:30 or 9:30 pm, so it was left out.")
        return nil
    }

    func zone(_ v: JV?, _ what: String) -> String? {
        guard let v else { return nil }
        guard let s = v.text, let z = ianaZone(s) else {
            note("\(what) \(v.shown) isn't a time zone Hermes knows (like Europe/Paris), so it was left out.")
            return nil
        }
        if z.lowercased() != s.trimmed.lowercased().replacingOccurrences(of: " ", with: "_") {
            note("\(what) \"\(s)\" was read as \(z).")
        }
        return z
    }

    func memberRef(_ raw: String) -> String? {
        let s = raw.trimmed
        if let id = memberIDs[s], members.contains(where: { $0.id == id }) { return id }
        if members.contains(where: { $0.id == s }) { return s }
        let name = s.folded
        func first(_ n: String) -> String { String(n.folded.split(separator: " ").first ?? "") }
        return members.first { $0.name.folded == name }?.id
            ?? members.first { first($0.name) == name }?.id
            ?? members.first { first($0.name) == first(s) && !first(s).isEmpty }?.id
    }

    func memberRefs(_ v: JV?, _ owner: String, _ what: String) -> [String] {
        guard let v else { return [] }
        var out: [String] = []
        for x in v.array ?? [v] {
            guard let s = x.text else { continue }
            if everyoneWords.contains(s.folded) {
                for m in members where !out.contains(m.id) { out.append(m.id) }
            } else if let id = memberRef(s) {
                if !out.contains(id) { out.append(id) }
            } else {
                note("\(owner): \"\(s)\" isn't one of the trip's people, so they were left off its \(what).")
            }
        }
        return out
    }

    func placeNamed(_ name: String, city: String?) -> String? {
        let n = name.folded
        let same = placeOrder.filter { places[$0]?.name.folded == n }
        guard let city else { return same.first }
        return same.first { places[$0]?.city.folded == city.folded }
    }

    func placeRef(_ raw: String) -> String? {
        let s = raw.trimmed
        if let id = placeIDs[s], places[id] != nil { return id }
        if places[s] != nil { return s }
        return placeNamed(s, city: nil)
    }

    func bookingRef(_ raw: String) -> String? {
        let s = raw.trimmed
        if let id = bookingIDs[s], bookings[id] != nil { return id }
        if bookings[s] != nil { return s }
        return bookingOrder.first { bookings[$0]?.title.folded == s.folded }
    }

    func itemRef(_ raw: String) -> String? {
        let s = raw.trimmed
        if let id = itemIDs[s], items[id] != nil { return id }
        if items[s] != nil { return s }
        return itemOrder.first { items[$0]?.title.folded == s.folded }
    }

    func addPlace(_ p: Place) {
        places[p.id] = p
        placeOrder.append(p.id)
    }

    func addBooking(_ b: Booking) {
        bookings[b.id] = b
        bookingOrder.append(b.id)
    }

    /// A cost as stored: `costCents`, or `cost` in major units (12.5, "€12.50", "1,480 JPY"),
    /// with its currency. A currency with no amount means nothing, so it's dropped.
    func cost(_ o: JO, _ owner: String) -> (cents: Int?, currency: String?) {
        let amountV = o.get("costCents") ?? o.get("cost")
        guard let amountV else { return (nil, nil) }
        var cur: String?
        var curNoted = false
        if let cv = o.get("currency") {
            if let s = cv.text, let c = currencyCode(s) {
                cur = c
            } else {
                note("\(owner): \(cv.shown) isn't a 3-letter currency code like USD, so its cost is in the trip's currency (\(currency)).")
                curNoted = true
            }
        }
        var amount: Double?
        if o.get("costCents") != nil {
            if let n = amountV.number { return (Int(jsRound(n)), cur ?? defaultCurrency(owner, curNoted)) }
        } else if let n = amountV.number {
            amount = n
        } else if let s = amountV.text {
            // "€12.50", "1,480 JPY", "$20"
            var digits = ""
            var code = ""
            for ch in s where ch != "," && ch != " " {
                if ch.isNumber || ch == "." || ch == "-" { digits.append(ch) } else { code.append(ch) }
            }
            if let n = Double(digits), n.isFinite {
                amount = n
                if cur == nil, !curNoted, let c = currencyCode(code) { cur = c }
            }
        }
        guard let amount, abs(amount) < 1e13 else {
            note("\(owner): couldn't read the cost \(amountV.shown), so it was left out.")
            return (nil, nil)
        }
        let c = cur ?? defaultCurrency(owner, curNoted)
        return (toStored(amount, c), c)
    }

    func defaultCurrency(_ owner: String, _ noted: Bool) -> String {
        if !noted { note("\(owner): its cost has no currency, so it's in the trip's (\(currency)).") }
        return currency
    }

    func currencyCode(_ raw: String) -> String? {
        let s = raw.trimmed
        let symbols: [String: String] = ["$": "USD", "US$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "₹": "INR", "₩": "KRW"]
        if let c = symbols[s] { return c }
        let up = s.uppercased()
        return up.count == 3 && up.unicodeScalars.allSatisfy({ $0.isASCII && $0.properties.isAlphabetic }) ? up : nil
    }

    func rows(_ v: JV?, _ owner: String, _ what: String) -> [String: String]? {
        guard let v else { return nil }
        var out: [String: String] = [:]
        var fixed = false
        let pairs: [(String, JV)]
        switch v {
        case .object(let o): pairs = o.pairs.map { ($0.key, $0.value) }
        case .string: pairs = [("Details", v)]
        default: pairs = []; fixed = true
        }
        for (k, x) in pairs {
            let key = clip(k.trimmed, 60)
            guard !key.isEmpty, let val = x.flat else { fixed = true; continue }
            guard out.count < 30 else { fixed = true; break }
            if key.unicodeScalars.count < k.trimmed.unicodeScalars.count || val.unicodeScalars.count > 500 { fixed = true }
            out[key] = clip(val, 500)
        }
        if fixed { note("\(owner): some of its \(what) were shortened or left out (each needs a label and a value).") }
        return out.isEmpty ? nil : out
    }

    func webLink(_ v: JV?, _ owner: String) -> String? {
        guard let v else { return nil }
        guard let s0 = v.text?.trimmed else {
            note("\(owner): its link \(v.shown) isn't a web address, so it was left out.")
            return nil
        }
        var s = s0
        if !s.contains(":"), s.contains("."), !s.contains(" ") { s = "https://" + s }
        if let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
           let host = u.host, !host.isEmpty {
            return s
        }
        note("\(owner): its link \"\(s0)\" isn't a web address (http or https), so it was left out.")
        return nil
    }

    // MARK: Trip

    func readTrip(_ o: JO, _ top: JO) throws {
        check(o, "the trip", Fields.trip)
        guard let name = o.get("name")?.text else {
            throw TripFileError("The trip has no name. Add \"name\" to its \"trip\" section.")
        }
        func tripDate(_ key: String, _ which: String) throws -> String {
            guard let v = o.get(key), let s = v.text else {
                throw TripFileError("The trip has no \(which) date. Add \"\(key)\": \"YYYY-MM-DD\" to its \"trip\" section.")
            }
            guard let d = realDate(s) else {
                throw TripFileError("The trip's \(which) date, \(v.shown), isn't a real date written like 2027-03-20.")
            }
            return d
        }
        let start = try tripDate("startDate", "start")
        let end = try tripDate("endDate", "end")
        if end < start { throw TripFileError("The trip ends (\(end)) before it starts (\(start)).") }
        let days = daysBetween(start, end) + 1
        if days > TripFile.maxDays {
            throw TripFileError("The trip is \(days) days long; Hermes plans trips of up to \(TripFile.maxDays) days.")
        }
        trip = Trip(id: tripID ?? newTripID(), name: name, startDate: start, endDate: end, tz: "UTC")
        if let s = o.get("settings") {
            if s.object != nil, case .object(let obj) = s.json { trip.settings = obj } else {
                note("The trip's \"settings\" should be a { … } section, so they were left out.")
            }
        }
        currency = tripSettings(trip)["currency"]?.string ?? "USD"
        trip.tz = tripZone(o.get("tz", "timezone", "timeZone"), top)
        if let dz = o.get("dayZones") {
            var out: [String: String] = [:]
            var dropped = 0
            for (d, z) in dz.object?.pairs ?? [] {
                if let day = realDate(d), let s = z.text, let zone = ianaZone(s) { out[day] = zone } else { dropped += 1 }
            }
            if dz.object == nil { dropped += 1 }
            if dropped > 0 {
                note("Left out \(dropped) of the trip's day time zones: each should be a date and a time zone, like \"2027-03-20\": \"Asia/Tokyo\".")
            }
            trip.dayZones = out.isEmpty ? nil : out
        }
    }

    func newTripID() -> String {
        "t" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
    }

    /// The trip's zone, or one inferred from its first place or booking with a zone (else this device's).
    func tripZone(_ v: JV?, _ top: JO) -> String {
        if let v, let s = v.text, let z = ianaZone(s) {
            if z.lowercased() != s.trimmed.lowercased().replacingOccurrences(of: " ", with: "_") {
                note("The trip's time zone \"\(s)\" was read as \(z).")
            }
            return z
        }
        let why = v.map { "The trip's time zone \($0.shown) isn't one Hermes knows" } ?? "The trip had no time zone"
        var found: (zone: String, from: String)?
        let ps = top.get("places").flatMap { $0.array ?? $0.object?.pairs.map(\.value) } ?? []
        for p in ps.compactMap(\.object) where found == nil {
            if let z = p.get("tz")?.text.flatMap(ianaZone) {
                found = (z, "the place \"\(p.get("name")?.text ?? "?")\"")
            }
        }
        if found == nil {
            let bs = top.get("bookings").flatMap { $0.array ?? $0.object?.pairs.map(\.value) } ?? []
            for b in bs.compactMap(\.object) where found == nil {
                let type = b.get("type")?.text.flatMap(bookingTypeOf)
                let journey = type == .flight || type == .train
                let lastLeg = b.get("segments")?.array?.last?.object?.get("toTz")
                let candidates = journey ? [b.get("endTz"), lastLeg] : [b.get("startTz"), b.get("endTz")]
                if let z = candidates.compactMap({ $0?.text.flatMap(ianaZone) }).first {
                    found = (z, "the booking \"\(b.get("title")?.text ?? b.get("provider")?.text ?? "?")\"")
                }
            }
        }
        if let found {
            note("\(why), so it's \(found.zone), from \(found.from).")
            return found.zone
        }
        let here = localZone()
        note("\(why), so it's this device's, \(here).")
        return here
    }

    // MARK: People

    func readMembers(_ v: JV?) {
        var kept: [(entry: Entry, name: String)] = []
        for (n, e) in entries(v, "members", "people", shorthand: "name").enumerated() {
            check(e.obj, "people", Fields.member)
            guard let name = e.obj.get("name")?.text else {
                note("Person \(n + 1) has no name, so they were left out.")
                continue
            }
            kept.append((e, name))
        }
        let ids = assignIDs(kept.map(\.entry), prefix: "m", what: "people", taken: &memberTaken, map: &memberIDs)
        for (k, m) in kept.enumerated() {
            var color = memberPalette[k % memberPalette.count]
            if let c = m.entry.obj.get("color") {
                if let hex = c.text.flatMap(hexColor) {
                    color = hex
                } else {
                    note("\(m.name)'s color \(c.shown) isn't written like #3b6cf6, so it's \(color).")
                }
            }
            members.append(Member(id: ids[k], name: m.name, color: color))
        }
    }

    func hexColor(_ raw: String) -> String? {
        let s = raw.trimmed.lowercased()
        guard s.hasPrefix("#"), s.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        if s.count == 7 { return s }
        if s.count == 4 { return "#" + s.dropFirst().map { "\($0)\($0)" }.joined() }
        return nil
    }

    // MARK: Places

    func readPlaces(_ v: JV?) {
        var kept: [(entry: Entry, name: String)] = []
        for (n, e) in entries(v, "places", "places", shorthand: "name").enumerated() {
            check(e.obj, "places", Fields.place)
            guard let name = e.obj.get("name")?.text else {
                note("Place \(e.key.map { "\"\($0)\"" } ?? String(n + 1)) has no name, so it was left out.")
                continue
            }
            kept.append((e, name))
        }
        let ids = assignIDs(kept.map(\.entry), prefix: "p", what: "places", taken: &placeTaken, map: &placeIDs)
        for (k, p) in kept.enumerated() {
            addPlace(place(p.entry.obj, id: ids[k], name: p.name, city: nil))
        }
    }

    func place(_ o: JO, id: String, name: String, city: String?) -> Place {
        let owner = "Place \"\(name)\""
        var p = Place(id: id, name: name, city: o.get("city")?.text ?? city ?? "")
        let lat = o.get("lat"), lng = o.get("lng")
        if lat != nil || lng != nil {
            if let a = lat?.number, let b = lng?.number, (-90...90).contains(a), (-180...180).contains(b) {
                p.lat = a
                p.lng = b
            } else {
                note("\(owner): its coordinates aren't a valid lat and lng, so they were left out.")
            }
        }
        p.area = o.get("area")?.text
        p.address = o.get("address")?.text
        p.gid = o.get("gid")?.text
        if let h = o.get("hours") {
            if let wh = hours(h) { p.hours = wh } else {
                note("\(owner): its opening hours aren't 7 days of [open, close] minutes, so they were left out.")
            }
        }
        p.tz = zone(o.get("tz"), "\(owner): its time zone")
        return p
    }

    /// Opening hours as Place.hours stores them: 7 days (Sunday first), each [[open, close], …] in
    /// minutes, close after open and at most 48:00 (open past midnight).
    func hours(_ v: JV) -> WeekHours? {
        guard let days = v.array, days.count == 7 else { return nil }
        var out: WeekHours = []
        for d in days {
            guard let spans = d.array else { return nil }
            var day: [[Int]] = []
            for s in spans {
                guard let pair = s.array, pair.count == 2, let a = pair[0].number, let b = pair[1].number,
                      a == a.rounded(), b == b.rounded(), a >= 0, a <= 1440, a < b, b <= 2880 else { return nil }
                day.append([Int(a), Int(b)])
            }
            out.append(day)
        }
        return out
    }

    /// A place written inside a plan or booking: a name, or a { … } place. Reuses a place with
    /// that id, or with the same name (and city, when one is given); else makes one.
    func inlinePlace(_ v: JV, city: String?, owner: String) -> String? {
        if let o = v.object {
            check(o, "places", Fields.place)
            if let raw = o.get("id")?.text?.trimmed, let id = placeIDs[raw] ?? (places[raw] != nil ? raw : nil),
               places[id] != nil {
                return id
            }
            guard let name = o.get("name")?.text else {
                note("\(owner): its place has no name, so it was left out.")
                return nil
            }
            let c = o.get("city")?.text ?? city
            if let id = placeNamed(name, city: c) { return id }
            let p = place(o, id: inlineID(o, prefix: "p", taken: &placeTaken, map: &placeIDs), name: name, city: city)
            addPlace(p)
            return p.id
        }
        guard let s = v.text else {
            note("\(owner): its place \(v.shown) isn't a name or a { … } place, so it was left out.")
            return nil
        }
        if let id = placeIDs[s.trimmed] ?? (places[s.trimmed] != nil ? s.trimmed : nil) { return id }
        if let c = city, let id = placeNamed(s, city: c) { return id }
        if let id = placeNamed(s, city: nil) { return id }
        let p = Place(id: fresh("p", &placeTaken), name: s, city: city ?? "")
        addPlace(p)
        return p.id
    }

    // MARK: Bookings

    func readBookings(_ v: JV?) {
        let es = entries(v, "bookings", "bookings", shorthand: nil)
        let ids = assignIDs(es, prefix: "b", what: "bookings", taken: &bookingTaken, map: &bookingIDs)
        for (k, e) in es.enumerated() {
            check(e.obj, "bookings", Fields.booking)
            addBooking(booking(e.obj, id: ids[k], hint: nil))
        }
    }

    func booking(_ o: JO, id: String, hint: PlanHint?) -> Booking {
        let typeText = o.get("type")?.text
        let type = typeText.flatMap(bookingTypeOf)
            ?? hint?.kind.map { $0 == .food ? BookingType.restaurant : $0 == .stay ? .hotel : .ticket } ?? .ticket
        let provider = o.get("provider")?.text ?? ""
        let given = o.get("title")?.text
        let title = given ?? hint?.title ?? nonEmpty(provider) ?? typeName(type)
        let owner = "Booking \"\(title)\""
        if given == nil && hint == nil {
            note("\(owner) had no title, so it's named after its \(provider.isEmpty ? "type" : "provider").")
        }
        if let t = typeText, bookingTypeOf(t) == nil {
            note("\(owner): type \"\(t)\" isn't one Hermes knows, so it's a ticket.")
        } else if typeText == nil && hint == nil {
            note("\(owner) had no type, so it's a ticket.")
        }
        let journey = type == .flight || type == .train

        // Legs of a flight or train, in order.
        var segs: [RawSegment] = []
        if let sv = o.get("segments") {
            if let list = sv.array {
                for (n, x) in list.enumerated() {
                    guard let so = x.object else { continue }
                    check(so, "flight and train legs", Fields.segment)
                    let what = list.count == 1 ? owner : "\(owner), leg \(n + 1)"
                    var g = RawSegment()
                    g.number = clip(so.get("number")?.text?.trimmed ?? "", 40)
                    g.from = clip(so.get("from")?.text?.trimmed ?? "", 120)
                    g.to = clip(so.get("to")?.text?.trimmed ?? "", 120)
                    g.depDate = date(so.get("depDate"), "\(what): its departure date") ?? ""
                    g.depTime = clockField(so.get("depTime"), "\(what): its departure time") ?? ""
                    g.arrDate = date(so.get("arrDate"), "\(what): its arrival date") ?? ""
                    g.arrTime = clockField(so.get("arrTime"), "\(what): its arrival time") ?? ""
                    g.fromTz = zone(so.get("fromTz"), "\(what): its departure time zone")
                    g.toTz = zone(so.get("toTz"), "\(what): its arrival time zone")
                    segs.append(g)
                }
                if segs.count > 16 {
                    note("\(owner) has \(segs.count) legs; Hermes keeps the first 16.")
                    segs = Array(segs.prefix(16))
                }
            } else {
                note("\(owner): its \"segments\" should be a list of legs, so they were left out.")
            }
        }
        let first = segs.first, last = segs.last

        // Where.
        var placeId: String?
        if let pv = o.get("placeId"), let s = pv.text {
            placeId = placeRef(s)
            if placeId == nil { note("\(owner): there's no place \"\(s)\", so it isn't linked to one.") }
        }
        if placeId == nil, let pv = o.get("place") { placeId = inlinePlace(pv, city: o.get("city")?.text, owner: owner) }
        if placeId == nil { placeId = hint?.placeId }
        let placeTz = placeId.flatMap { places[$0]?.tz }

        // When: its own fields, else its legs, else the plan it was written in, else each other.
        var startDate = date(o.get("startDate"), "\(owner): its start date")
            ?? nonEmpty(first?.depDate) ?? hint?.day
        var endDate = date(o.get("endDate"), "\(owner): its end date")
            ?? nonEmpty(last?.arrDate) ?? hint?.endDay
        switch (startDate, endDate) {
        case (nil, nil):
            startDate = trip.startDate
            endDate = type == .hotel ? trip.endDate : trip.startDate
            note(type == .hotel ? "\(owner) had no dates, so it's for the whole trip."
                 : "\(owner) had no date, so it's on the trip's first day.")
        case (let s?, nil):
            endDate = type == .hotel ? addDays(s, 1) : s
            if type == .hotel { note("\(owner) had no check-out date, so it's for one night.") }
        case (nil, let e?):
            startDate = type == .hotel ? addDays(e, -1) : e
            if type == .hotel { note("\(owner) had no check-in date, so it's for one night.") }
        default: break
        }
        let startTime = clockField(o.get("startTime"), "\(owner): its start time")
            ?? nonEmpty(first?.depTime) ?? hint?.start.map(hhmm)
        let endTime = clockField(o.get("endTime"), "\(owner): its end time")
            ?? nonEmpty(last?.arrTime) ?? hint?.endMin.map(hhmm)

        // Zones: a flight or train's come from its legs; anything else is where its place is.
        let givenStart = zone(o.get("startTz"), "\(owner): its start time zone")
        let givenEnd = zone(o.get("endTz"), "\(owner): its end time zone")
        let startTz: String
        let endTz: String
        if journey {
            startTz = givenStart ?? first?.fromTz ?? trip.tz
            endTz = givenEnd ?? last?.toTz ?? placeTz ?? trip.tz
            if givenStart == nil && first?.fromTz == nil && o.get("startTz") == nil {
                note("\(owner) had no time zone for its departure, so it's \(startTz).")
            }
            if givenEnd == nil && last?.toTz == nil && o.get("endTz") == nil {
                note("\(owner) had no time zone for its arrival, so it's \(endTz).")
            }
        } else {
            startTz = givenStart ?? placeTz ?? trip.tz
            endTz = givenEnd ?? startTz
        }
        if startTz == endTz, let s = startDate, let e = endDate, e < s {
            note("\(owner) ended before it started, so its dates were swapped.")
            startDate = e
            endDate = s
        }

        var segments: [Segment]?
        if !segs.isEmpty {
            var out: [Segment] = []
            for (n, g) in segs.enumerated() {
                let fromTz = g.fromTz ?? (n == 0 ? startTz : out[n - 1].toTz)
                let toTz = g.toTz ?? (n == segs.count - 1 ? endTz : segs[n + 1].fromTz ?? trip.tz)
                out.append(Segment(number: g.number, from: g.from, to: g.to, depDate: g.depDate, depTime: g.depTime,
                                   fromTz: fromTz, arrDate: g.arrDate, arrTime: g.arrTime, toTz: toTz))
            }
            segments = out
        }

        let (cents, cur) = cost(o, owner)
        var cancelBy: String?
        if let cv = o.get("cancelBy") { cancelBy = date(cv, "\(owner): its cancel-by date") }
        var city = o.get("city")?.text
        if city == nil, type == .hotel, let c = placeId.flatMap({ places[$0]?.city }), !c.isEmpty { city = c }
        return Booking(
            id: id, type: type, title: title, provider: provider,
            confirmation: o.get("confirmation")?.text?.trimmed ?? "",
            startDate: startDate ?? trip.startDate, startTime: startTime, startTz: startTz,
            endDate: endDate ?? startDate ?? trip.startDate, endTime: endTime, endTz: endTz,
            city: city, placeId: placeId, costCents: cents, currency: cur, cancelBy: cancelBy,
            travelers: memberRefs(o.get("travelers"), owner, "travelers"),
            details: rows(o.get("details"), owner, "details"), segments: segments
        )
    }

    // MARK: Plans

    func readItems(_ v: JV?) {
        let es = entries(v, "items", "plans", shorthand: "title")
        let width = max(4, String(es.count).count)
        var kept: [(entry: Entry, position: Int, title: String)] = []
        for (n, e) in es.enumerated() {
            check(e.obj, "plans", Fields.item)
            guard let title = e.obj.get("title", "name")?.text else {
                note("Plan \(e.key.map { "\"\($0)\"" } ?? String(n + 1)) has no title, so it was left out.")
                continue
            }
            kept.append((e, n, title))
        }
        let ids = assignIDs(kept.map(\.entry), prefix: "i", what: "plans", taken: &itemTaken, map: &itemIDs)
        for (k, p) in kept.enumerated() {
            let orderKey = p.entry.obj.get("orderKey")?.text?.trimmed
                ?? String(repeating: "0", count: max(0, width - String(p.position + 1).count)) + String(p.position + 1)
            let it = item(p.entry.obj, id: ids[k], title: p.title, orderKey: orderKey)
            items[it.id] = it
            itemOrder.append(it.id)
        }
    }

    func item(_ o: JO, id: String, title: String, orderKey: String) -> Item {
        let owner = "Plan \"\(title)\""
        let city = o.get("city")?.text
        var noted = false // already explained why it isn't scheduled

        // Day: a date, or a day number within the trip.
        var day: String?
        if let dv = o.get("day") {
            if dv.isNumber, let n = dv.rounded {
                day = dayNumber(n, owner, &noted)
            } else if let s = dv.text, let d = realDate(s) {
                day = d
            } else {
                note("\(owner): \(dv.shown) isn't a date like 2027-03-20, so it's an idea for now.")
                noted = true
            }
        } else if let nv = o.get("dayNumber") {
            if let n = nv.rounded { day = dayNumber(n, owner, &noted) } else {
                note("\(owner): day number \(nv.shown) isn't a number, so it's an idea for now.")
                noted = true
            }
        }

        // Start: minutes after midnight, or a clock time.
        var start: Int?
        if let sv = o.get("startMin") {
            if sv.isNumber, let n = sv.rounded, (0..<1440).contains(n) {
                start = n
            } else if let s = sv.text, let m = clockMinutes(s), m < 1440 {
                start = m
            } else {
                note("\(owner): couldn't read the start \(sv.shown), so it's an idea for now.")
                noted = true
            }
        } else if let sv = o.get("start", "startTime", "time") {
            if let s = sv.text, let dc = dateAndClock(s) {
                if day == nil && !noted { day = dc.day }
                start = dc.min
            } else if let s = sv.text, !sv.isNumber, let m = clockMinutes(s), m < 1440 {
                start = m
            } else {
                note("\(owner): couldn't read the start time \(sv.shown) (write it like 14:30 or 2:30 pm), so it's an idea for now.")
                noted = true
            }
        }

        // Length: minutes, a duration, or an end time (at or before the start = past midnight).
        var dur = 60
        if let dv = o.get("durationMin", "duration") {
            if let m = durationMinutes(dv) { dur = m } else {
                note("\(owner): couldn't read the duration \(dv.shown) (write it like 90m or 1h 30m), so it's 1 hour.")
            }
        } else if let ev = o.get("end", "endTime") {
            if let s = ev.text, let m = dateAndClock(s)?.min ?? clockMinutes(s) {
                if let start { dur = m > start ? m - start : m + 1440 - start }
            } else {
                note("\(owner): couldn't read the end time \(ev.shown), so it's 1 hour long.")
            }
        }
        if dur < 5 || dur > 1440 {
            let fixed = clamp(dur, 5, 1440)
            note("\(owner): \(dur) minutes is too \(dur < 5 ? "short" : "long") for a plan, so it's \(fixed == 1440 ? "24 hours" : "5 minutes").")
            dur = fixed
        }

        // Scheduled = both a day and a start time (D16).
        if !noted && day != nil && start == nil {
            note("\(owner) has a day but no start time, so it's an idea for now (a plan goes on the calendar with both).")
            noted = true
        } else if !noted && start != nil && day == nil {
            note("\(owner) has a start time but no day, so it's an idea for now.")
            noted = true
        }
        if day == nil || start == nil {
            day = nil
            start = nil
        }
        if let d = day, !inTrip(trip, d) {
            note("\(owner) is on \(d), outside the trip's dates; it's kept, under \"Not in trip\".")
        }

        // Where.
        var placeId: String?
        if let pv = o.get("placeId"), let s = pv.text {
            placeId = placeRef(s)
            if placeId == nil { note("\(owner): there's no place \"\(s)\", so it isn't linked to one.") }
        }
        if placeId == nil, let pv = o.get("place") { placeId = inlinePlace(pv, city: city, owner: owner) }

        // Its booking: an id or title, or a booking written right here.
        let kindText = o.get("kind", "type")?.text
        let kindGiven = kindText.flatMap(kindOf)
        var bookingId: String?
        if let bv = o.get("bookingId"), let s = bv.text {
            bookingId = bookingRef(s)
            if bookingId == nil { note("\(owner): there's no booking \"\(s)\", so it isn't linked to one.") }
        }
        if bookingId == nil, let bv = o.get("booking") {
            if let bo = bv.object {
                check(bo, "bookings", Fields.booking)
                let endAbs = start.map { $0 + dur }
                let hint = PlanHint(title: title, day: day, start: start,
                                    endDay: day.flatMap { d in endAbs.map { addDays(d, $0 / 1440) } },
                                    endMin: endAbs.map { $0 % 1440 }, placeId: placeId, kind: kindGiven)
                let b = booking(bo, id: inlineID(bo, prefix: "b", taken: &bookingTaken, map: &bookingIDs), hint: hint)
                addBooking(b)
                bookingId = b.id
            } else if let s = bv.text {
                bookingId = bookingRef(s)
                if bookingId == nil { note("\(owner): there's no booking \"\(s)\", so it isn't linked to one.") }
            }
        }

        let kind: Kind
        if let t = kindText {
            kind = kindGiven ?? .sights
            if kindGiven == nil { note("\(owner): kind \"\(t)\" isn't one Hermes knows, so it's sights.") }
        } else if let b = bookingId.flatMap({ bookings[$0] }) {
            kind = kindFor(b.type)
        } else {
            kind = .sights
        }

        // Status follows the rest: an idea until it's scheduled, booked once it has a booking.
        let scheduled = day != nil && start != nil
        let statusText = o.get("status")?.text
        let given = statusText.flatMap { ItemStatus(rawValue: $0.folded) }
        let status: ItemStatus = !scheduled ? .idea : bookingId != nil ? .booked : given == .booked ? .booked : .planned
        if let s = statusText, given != status, !noted {
            let why = given == nil ? "isn't a status Hermes knows"
                : !scheduled ? "needs a day and a start time" : bookingId != nil ? "doesn't fit a plan with a booking"
                : "doesn't fit a plan with a day and time"
            note("\(owner): status \"\(s)\" \(why), so it's \(status == .idea ? "an idea" : status.rawValue).")
        }

        var role: ItemRole?
        if let rv = o.get("role") {
            role = rv.text.flatMap { ItemRole(rawValue: $0.folded) }
            if role == nil { note("\(owner): role \(rv.shown) isn't departs, lands or ride, so it was left out.") }
        }
        func pad(_ key: String) -> Int? {
            guard let v = o.get(key) else { return nil }
            if let n = v.rounded, n >= 0, n <= 1440 { return n }
            note("\(owner): \(key) \(v.shown) isn't a number of minutes, so it was left out.")
            return nil
        }
        if let a = o.get("attachments")?.array { attachmentsDropped += a.count }
        var createdBy = ""
        if let cv = o.get("createdBy"), let s = cv.text {
            if let m = memberRef(s) { createdBy = m } else {
                note("\(owner): \"\(s)\" isn't one of the trip's people, so it has no creator.")
            }
        }
        let (cents, cur) = cost(o, owner)
        return Item(
            id: id, kind: kind, title: title, notes: o.get("notes")?.text, day: day, startMin: start, durationMin: dur,
            orderKey: orderKey, placeId: placeId, bookingId: bookingId, locked: o.get("locked")?.bool ?? false,
            status: status, city: city, votes: memberRefs(o.get("votes"), owner, "votes"), createdBy: createdBy,
            link: webLink(o.get("link"), owner), costCents: cents, currency: cur, role: role,
            padBefore: pad("padBefore"), padAfter: pad("padAfter")
        )
    }

    func dayNumber(_ n: Int, _ owner: String, _ noted: inout Bool) -> String? {
        guard n >= 1, n <= 10_000 else {
            note("\(owner): day \(n) isn't a day of the trip (they count from 1), so it's an idea for now.")
            noted = true
            return nil
        }
        return addDays(trip.startDate, n - 1)
    }

    // MARK: Travel times

    func readLegs(_ v: JV?) {
        for e in entries(v, "legs", "travel times", shorthand: "minutes") {
            check(e.obj, "travel times", Fields.leg)
            let o = e.obj
            var fromRaw = o.get("from")?.text
            var toRaw = o.get("to")?.text
            if fromRaw == nil || toRaw == nil, let k = o.get("id")?.text ?? e.key, let r = k.range(of: ">") {
                fromRaw = fromRaw ?? String(k[..<r.lowerBound])
                toRaw = toRaw ?? String(k[r.upperBound...])
            }
            guard let fr = fromRaw, let tr = toRaw else {
                note("Left out a travel time that doesn't say which plans it's between (\"from\" and \"to\").")
                continue
            }
            let owner = "The travel time from \"\(fr.trimmed)\" to \"\(tr.trimmed)\""
            guard let from = itemRef(fr), let to = itemRef(tr), from != to else {
                note("\(owner) was left out: it needs two different plans from this file.")
                continue
            }
            var mode = LegMode.transit
            if let mv = o.get("mode") {
                let w = mv.text?.folded ?? ""
                if let m = LegMode(rawValue: w) ?? legWords[w] { mode = m } else {
                    note("\(owner): mode \(mv.shown) isn't one Hermes knows, so it's transit.")
                }
            }
            guard let mv = o.get("minutes"), let minutes = durationMinutes(mv), minutes > 0, minutes <= 1440 else {
                note("\(owner) was left out: it needs \"minutes\", more than 0 and at most a day.")
                continue
            }
            var source = LegSource.manual
            if let sv = o.get("source") {
                if let s = sv.text.flatMap({ LegSource(rawValue: $0.folded) }) { source = s } else {
                    note("\(owner): source \(sv.shown) isn't google, ai or manual, so it's manual.")
                }
            }
            let id = legKey(from, to)
            if legs[id] != nil {
                note("\(owner) was given twice; the first one is kept.")
                continue
            }
            legs[id] = Leg(id: id, mode: mode, minutes: minutes, source: source, note: o.get("note")?.text)
        }
    }

    // MARK: Facts

    func readFacts(_ v: JV?) {
        for e in entries(v, "facts", "facts", shorthand: nil) {
            check(e.obj, "facts", Fields.fact)
            let o = e.obj
            var itemRaw = o.get("item")?.text
            var memberRaw = o.get("member")?.text
            if itemRaw == nil || memberRaw == nil, let k = o.get("id")?.text ?? e.key, let r = k.range(of: "~") {
                itemRaw = itemRaw ?? String(k[..<r.lowerBound])
                memberRaw = memberRaw ?? String(k[r.upperBound...])
            }
            guard let ir = itemRaw, let mr = memberRaw else {
                note("Left out a fact that doesn't say which plan and person it's for (\"item\" and \"member\").")
                continue
            }
            guard let item = itemRef(ir) else {
                note("Left out a fact for \"\(ir.trimmed)\", which isn't a plan in this file.")
                continue
            }
            guard let member = memberRef(mr) else {
                note("Left out a fact by \"\(mr.trimmed)\", who isn't one of the trip's people.")
                continue
            }
            let owner = "\(members.first { $0.id == member }?.name ?? mr)'s facts on \"\(items[item]?.title ?? ir)\""
            guard let r = rows(o.get("rows"), owner, "rows") else {
                note("Left out \(owner): they have no rows.")
                continue
            }
            let f = Fact(item: item, member: member, rows: r)
            facts[f.id] = f
        }
    }
}
