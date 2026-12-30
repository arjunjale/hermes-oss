import Foundation

// Reads a flight or hotel confirmation (an email or a page someone copied) with plain rules, on the
// phone. It fills in only what it's sure of, and the form it fills is always there to check: a
// blank is quick to complete, a wrong guess is easy to miss.

public struct ReadFlights: Hashable, Sendable {
    /// Each is one booking's worth: flights that connect are together, the way back is its own.
    public var journeys: [[Seg]] = []
    public var confirmation = ""
    public var seat = ""
}

public struct ReadHotel: Hashable, Sendable {
    public var name = ""
    /// Only when the text says so ("Your booking in Kyoto").
    public var city = ""
    public var provider = ""
    public var confirmation = ""
    public var checkIn: String?
    public var checkOut: String?
    public var checkInMin: Int?
    public var checkOutMin: Int?
}

// MARK: - The pieces: dates, times, airports and flight numbers, by where they are

struct Found<T> {
    var value: T
    /// Offsets into the text.
    var at: Range<Int>
}

struct Source {
    let text: String
    let ns: NSString
    let trip: Trip

    init(_ raw: String, _ trip: Trip) {
        // Odd spaces and dashes come with text copied from web pages.
        var t = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for c in ["\u{00A0}", "\u{202F}", "\u{2009}", "\u{2007}", "\t"] { t = t.replacingOccurrences(of: c, with: " ") }
        for c in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{00AD}", "\u{034F}"] { t = t.replacingOccurrences(of: c, with: "") }
        text = t
        ns = t as NSString
        self.trip = trip
    }

    /// Every match: its range, and its groups ("" for one that took no part).
    func matches(_ pattern: String, ignoringCase: Bool = true, in r: Range<Int>? = nil) -> [(at: Range<Int>, groups: [String])] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? [.caseInsensitive] : []) else { return [] }
        let range = r.map { NSRange(location: $0.lowerBound, length: $0.count) } ?? NSRange(location: 0, length: ns.length)
        return re.matches(in: text, options: [.withTransparentBounds], range: range).map { m in
            (m.range.location..<m.range.location + m.range.length,
             (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) })
        }
    }

    func line(of i: Int) -> Range<Int> {
        let r = ns.lineRange(for: NSRange(location: min(i, ns.length), length: 0))
        return r.location..<r.location + r.length
    }

    /// What's just before a match on its own line.
    func before(_ i: Int, _ n: Int = 28) -> String {
        let from = max(line(of: i).lowerBound, i - n)
        return ns.substring(with: NSRange(location: from, length: i - from)).lowercased()
    }

    // MARK: Dates

    private static let month = "(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)(?:[a-z]*)\\.?"
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Within a few weeks of the trip.
    private func near(_ day: String) -> Bool { day >= addDays(trip.startDate, -21) && day <= addDays(trip.endDate, 21) }

    private func day(_ y: Int?, _ m: Int, _ d: Int) -> String? {
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        func make(_ y: Int) -> String? {
            let s = "\(y)-\(pad2(m))-\(pad2(d))"
            return epochDay(s) != nil && addDays(s, 0) == s ? s : nil
        }
        if let y { return make(y < 100 ? 2000 + y : y) }
        // No year: the one nearest the trip.
        guard let year = Int(trip.startDate.prefix(4)), let start = epochDay(trip.startDate) else { return nil }
        return [year, year + 1, year - 1].compactMap(make).min { abs((epochDay($0) ?? 0) - start) < abs((epochDay($1) ?? 0) - start) }
    }

    /// Priced in US dollars and nothing else: the month comes first.
    private var inDollars: Bool { text.contains(/\$ ?\d|\bUSD\b/) && !text.contains(/[£€₹¥]|\b(GBP|EUR|INR|AUD|NZD|CAD|SGD|HKD|JPY|AED)\b/) }

    /// "Arrives on Jun 7": the day it lands, which isn't always the day it left.
    func isLanding(_ at: Range<Int>) -> Bool { before(at.lowerBound, 60).contains(/\b(arriv\w*|lands?|landing)\b(?!.*\b(depart|leav))/) }

    func dates() -> [Found<String>] {
        var out: [Found<String>] = []
        func add(_ at: Range<Int>, _ d: String?) {
            guard let d, !out.contains(where: { $0.at.overlaps(at) }) else { return }
            // When it was booked, not when you go.
            if before(at.lowerBound).contains(/\b(booked|issued|issue date|purchased|booking date|order date|sent|printed)\b/) { return }
            // "September 11th Security Fee" is a tax.
            if matches("\\G(?:st|nd|rd|th)?\\s+security\\b", in: at.upperBound..<ns.length).first != nil { return }
            out.append(Found(value: d, at: at))
        }
        for m in matches("\\b(20\\d\\d)-(\\d\\d)-(\\d\\d)\\b") { add(m.at, day(Int(m.groups[1]), Int(m.groups[2])!, Int(m.groups[3])!)) }
        // "19 Aug 26" is the 19th, not the 26th.
        for m in matches("(?<![\\d:.])(\\d{1,2})[ -]?\(Self.month)[ -]?'?(\\d\\d)\\b(?!:)") {
            guard let y = Int(m.groups[3]), let start = Int(trip.startDate.prefix(4)), (start - 1...start + 2).contains(2000 + y) else { continue }
            add(m.at, day(y, Self.months.firstIndex(of: String(m.groups[2].lowercased().prefix(3)))! + 1, Int(m.groups[1])!))
        }
        for m in matches("\\b\(Self.month)\\s*(\\d{1,2})(?:st|nd|rd|th)?\\b(?![:.]\\d)(?:,?\\s*'?(20\\d\\d)\\b)?") {
            add(m.at, day(Int(m.groups[3]), Self.months.firstIndex(of: String(m.groups[1].lowercased().prefix(3)))! + 1, Int(m.groups[2])!))
        }
        for m in matches("\\b(\\d{1,2})(?:st|nd|rd|th)?(?:\\s+of)?[\\s-]*\(Self.month)(?:[\\s,-]*(20\\d\\d|\\d\\d(?![\\d:])))?\\b") {
            add(m.at, day(Int(m.groups[3]), Self.months.firstIndex(of: String(m.groups[2].lowercased().prefix(3)))! + 1, Int(m.groups[1])!))
        }
        // 03/04/2027 is March or April: whichever is near the trip, if only one is.
        for m in matches("\\b(\\d{1,2})[/.](\\d{1,2})[/.](20\\d\\d|\\d\\d)\\b") {
            let a = Int(m.groups[1])!, b = Int(m.groups[2])!, y = Int(m.groups[3])
            let both = Set([day(y, a, b), day(y, b, a)].compactMap { $0 }.filter(near))
            if both.count == 1 { add(m.at, both.first) } else if both.count == 2, inDollars { add(m.at, day(y, a, b)) }
        }
        return out.sorted { $0.at.lowerBound < $1.at.lowerBound }
    }

    // MARK: Times

    func times() -> [Found<Int>] {
        matches("(?<![\\d:.+/-])(\\d{1,2})(?::(\\d\\d))?(?!\\d)(?:\\s?([ap])(?:\\.?m\\b\\.?|\\b))?(?!:)").compactMap { m in
            let h = Int(m.groups[1])!, min = Int(m.groups[2]), half = m.groups[3].lowercased()
            // "7 pm" and "19:05" are times; a bare number isn't, nor is "7 a".
            guard min != nil || !half.isEmpty && ns.substring(with: NSRange(location: m.at.lowerBound, length: m.at.count)).lowercased().contains("m") else { return nil }
            guard (min ?? 0) < 60, half.isEmpty ? h < 24 : (1...12).contains(h) else { return nil }
            // Lengths, and times that aren't a departure or an arrival.
            if before(m.at.lowerBound).contains(/(duration|layover|connection|travel time|flight time|total|boarding|boards|gate closes|doors|bag drop|check.?in|be there|arrive at the airport by|updated|gmt|utc|closes)\b[^\n]{0,14}$|pick.?up\b[^\n]{0,22}$/) { return nil }
            // "Latest Boarding Time:", and the time under it.
            let own = line(of: m.at.lowerBound).lowerBound
            if own > 0, before(m.at.lowerBound).allSatisfy(\.isWhitespace),
               ns.substring(with: { NSRange(location: $0.lowerBound, length: $0.count) }(line(of: own - 1))).contains(/(?i)^\s*(latest |your |estimated )?boarding time\s*:?\s*$/) { return nil }
            let rest = ns.substring(with: NSRange(location: m.at.upperBound, length: Swift.min(8, ns.length - m.at.upperBound))).lowercased()
            if half.isEmpty && rest.contains(/^\s?(h|hr|hrs|hours|min)\b/) { return nil }
            return Found(value: (half.isEmpty ? h : h % 12 + (half == "p" ? 12 : 0)) * 60 + (min ?? 0), at: m.at)
        }
    }

    // MARK: Airports and flight numbers

    /// Codes that are also words in capitals ("SAT, MAR 20"): taken only in brackets, or with another ("SAT-DEN").
    private static let words: Set<String> = ["SAT", "PER", "CAN", "MAN", "SIN", "HAM", "SUB", "PEN", "MAD", "BUD", "CUR", "BOB", "COS", "HAN", "ACE", "MAY", "TSA", "MRS"]
    /// The same for smaller airports.
    private static let smallWords = Set("""
        AAL ABE ABY ACH ACT ADA ADE ADZ AER AES AGA AHO AIT ALF ALO AMA ARK ARM ART ASP AZO BAL BAR BEL BEN BES BET BID BIS BON BOO BUS CAP CAY CHA
        CHO CID CIT CLY COD COO COR CUE DAB DAM DAY DEB DIB DIG DIN DOD DOL DOM DUD EAT EBB EDO ELM ELS ERS ESC EVE FAE FAR FAY FEN FLO FOR FUN GAJ
        GAN GAU GAY GEO GES GET GIB GIL GOA GST GYN HAH HAK HAU HET HID HOB HOG HUH HUI HUN IAO IDA INC IOS JAN JIB JOE JOG JUL KAN KGS KIM KIT KOI
        KOS KUA LAD LAN LAO LAP LAW LEA LED LEI LET LEU LEX LIT LUG LWO MAH MAO MAR MES MIG MIM MIR MOB MOT MST MUX NAG NAT NAW NIM NOU ODS ORB PAC
        PAD PAH PAP PAT PED PEE PEG PEW PIA PIE PIK PIX PNR POA POL POM POP PUB RAJ RAP REG REL REP ROB ROI ROK ROT ROW RUN SAG SAH SAP SEN SHE SHI
        SHO SID SIR SIT SLA SMA SOC SON SOU SUN SWA TAB TAE TAG TAM TAO TAP TAT TAY THE TIM TOD TOL TOY TRI TST TUG UDI UME USA USH VAN VOL WAG WEI
        WRO YAK YAM YAP YIN ZAD
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let calendar: Set<String> = ["SAT", "SUN", "JAN", "MAR", "MAY"]

    /// "SAN JUAN", "LAS VEGAS": cities in capitals that start with what could be a code.
    private static let cityStarts = Set(airports.compactMap { a -> String? in
        let w = a.city.uppercased().split(separator: " ")
        return w.count > 1 && w[0].count == 3 ? "\(w[0]) \(w[1])" : nil
    })

    func airportCodes() -> [Found<Airport>] {
        // "SAT → DEN", "SAT-DEN", "SAT to DEN": two together are airports, unless they're days.
        var paired: Set<Int> = []
        for m in matches("\\b([A-Z]{3})(\\s{0,3}(?:-{1,2}>?|–|—|→|➝|➔|›|>|✈️?|/|to|TO)\\s{0,3})([A-Z]{3})\\b", ignoringCase: false) {
            guard airport(code: m.groups[1]) != nil, airport(code: m.groups[3]) != nil,
                  !(Self.calendar.contains(m.groups[1]) && Self.calendar.contains(m.groups[3])) else { continue }
            paired.insert(m.at.lowerBound); paired.insert(m.at.upperBound - 3)
        }
        return matches("(\\()?\\b([A-Z]{3})\\b(\\))?", ignoringCase: false).compactMap { m in
            guard let a = airport(code: m.groups[2]) else { return nil }
            let bare = m.groups[1].isEmpty || m.groups[3].isEmpty
            // "Known Traveler Number (KTN)"
            if before(m.at.lowerBound, 8).contains(/\bnumber $/) { return nil }
            // "SAN JUAN, PR" isn't San Diego.
            if bare, let next = matches("\\G ([A-Z]{2,})\\b", ignoringCase: false, in: m.at.upperBound..<ns.length).first, Self.cityStarts.contains("\(a.code) \(next.groups[1])") { return nil }
            if bare && (Self.words.contains(a.code) || Self.smallWords.contains(a.code)) && !paired.contains(m.at.lowerBound + m.groups[1].count) { return nil }
            return Found(value: a, at: m.at)
        }
    }

    /// Airports by name, for a confirmation without codes: "Heathrow", and with `cities` "Denver" (never
    /// a city with several airports).
    func airportNames(cities: Bool) -> [Found<Airport>] {
        let vague: Set<String> = ["Bush", "City", "Hobby", "South", "Capital", "Kennedy", "Reagan", "Midway", "World Central", "Fort Worth"]
        var out: [Found<Airport>] = []
        for a in bigAirports {
            let name = a.name.isEmpty ? (cities ? a.city : "") : vague.contains(a.name) ? "\(a.city) \(a.name)" : a.name
            guard name.count >= 4, text.localizedStandardContains(name) else { continue }
            for m in matches("\\b\(NSRegularExpression.escapedPattern(for: name))\\b") {
                // "Have a nice flight" isn't to Nice.
                if a.name.isEmpty, ns.substring(with: NSRange(location: m.at.lowerBound, length: 1)).first?.isLowercase == true { continue }
                out.append(Found(value: a, at: m.at))
            }
        }
        if let jfk = airport(code: "JFK") {
            for m in matches("\\b(?:John F\\.? |NYC[- /]|New York[- /]+)Kennedy\\b") where !out.contains(where: { $0.at.overlaps(m.at) }) { out.append(Found(value: jfk, at: m.at)) }
        }
        return out
    }

    /// Airline codes that turn up as other things ("11:40 AM 2 bags", "TO 14"): taken only when joined up or called a flight.
    private static let unsure: Set<String> = ["AM", "TO", "AT", "OK", "IT", "BY", "ME", "OS", "AS", "LA", "PR", "CA", "SK", "SA", "OD", "AD", "FI", "RO", "PC", "VA", "MS", "DE", "MU", "AR", "NZ", "AZ", "IB", "HD"]

    /// What follows the number of a street: "Spirit Airlines, 2800 Executive Way".
    private static let street = "(?![ ,]+(?:[A-Z][\\w.]* ){0,3}(?:Way|Road|Rd|Street|St|Avenue|Ave|Blvd|Boulevard|Drive|Dr|Plaza|Parkway|Pkwy|Lane|Suite)\\b)"

    /// `hint` is the airline an email is from, for a "Flight 0688" that doesn't say whose.
    func flightNumbers(from hint: String = "") -> [Found<String>] {
        var out: [Found<String>] = [], doubtful: [Found<String>] = []
        for m in matches("\\b([A-Z]{2}|[A-Z]\\d|\\d[A-Z])( {0,4}|\\n)0{0,3}([1-9]\\d{0,3})(?![A-Za-z0-9])(?![:/]|-\\d)", ignoringCase: false) {
            let code = m.groups[1], number = "\(code) \(m.groups[3])"
            guard airline(of: number) != nil else { continue }
            // Said to be a flight, or written by the airline whose code it is.
            let called = code == hint || before(m.at.lowerBound, 12).contains("flight")
            // "ET01" at the foot of United's emails is theirs, not Ethiopian 1. Partners' flights are written in full ("AF0009").
            if !called, !hint.isEmpty, m.groups[2].isEmpty, m.at.count <= 4 { doubtful.append(Found(value: number, at: m.at)); continue }
            if (airlineNames[code] == nil || Self.unsure.contains(code) && !m.groups[2].isEmpty) && !called { doubtful.append(Found(value: number, at: m.at)); continue }
            // "A321" is a plane, not Aegean 21.
            if ["A2", "A3"].contains(code), m.groups[2].isEmpty, m.groups[3].count == 2, !called { continue }
            out.append(Found(value: number, at: m.at))
        }
        // "FI 613" is a flight once "flight FI613" has said so.
        let sure = Set(out.map(\.value))
        out += doubtful.filter { sure.contains($0.value) }
        // "United 837", "American Airlines Flight 100", "Delta Air Lines, Inc 3797"
        for (code, name) in airlinesByName {
            let name = NSRegularExpression.escapedPattern(for: name)
            for m in matches("\\b\(name)(?: air ?lines| airways)?,?(?: inc\\.?)?(?: flight)?(?: number| no\\.?)? ?#?0{0,3}([1-9]\\d{0,3})\\b(?![:/]|-\\d)\(Self.street)") {
                guard !(m.groups[1].hasPrefix("20") && m.groups[1].count == 4), !out.contains(where: { $0.at.overlaps(m.at) }) else { continue }
                out.append(Found(value: "\(code) \(m.groups[1])", at: m.at))
            }
        }
        // "Flight 0688", "Flight Number: 0104": the airline is the one named just before, or the one writing.
        for m in matches("\\bflight(?: ?(?:number|no\\.?))? ?[:#]? {0,20}#?0{0,3}([1-9]\\d{1,3})\\b(?![:/]|[.,-]\\d| ?(?:of|hours?|hrs?|h|days?|min\\w*|am|pm|x|%|stops?|passengers?|people|travell?ers?)\\b)") {
            guard !out.contains(where: { $0.at.overlaps(m.at) }) else { continue }
            let near = Swift.max(0, m.at.lowerBound - 80)..<m.at.lowerBound
            let named = airlinesByName.compactMap { a in
                matches("\\b\(NSRegularExpression.escapedPattern(for: a.name))\\b(?! States)", in: near).last.map { (code: a.code, at: $0.at.lowerBound) }
            }.max { $0.at < $1.at }?.code
            guard let code = named ?? nonEmpty(hint) else { continue }
            out.append(Found(value: "\(code) \(m.groups[1])", at: m.at))
        }
        return out.sorted { $0.at.lowerBound < $1.at.lowerBound }
    }

    // MARK: The code

    func confirmation(like shape: String) -> String {
        let label = "(?:confirmation|booking|reservation|record locator|locator|pnr|reference|itinerary)"
        let more = "(?:[ \\t]*(?:number|code|reference|confirmed|ref|no|id|locator|is|\\(pnr\\)|#)\\b\\.?)*"
        for m in matches("\\b\(label)\(more)[\\s:#]*(?-i:(\(shape)))(?![A-Za-z0-9])") {
            let code = m.groups[1]
            let word = code.allSatisfy(\.isLetter)
            if word && (code.count != 6 || ["NUMBER", "DETAIL", "STATUS", "TICKET", "FLIGHT", "TRAVEL", "ONLINE", "PLEASE", "THANKS", "OPTION"].contains(code)) { continue }
            return code
        }
        return ""
    }
}

// MARK: - Flights

/// An email's words without what's wrapped round them: web addresses, the marks for bold, and what a forwarded one
/// starts with ("Date: Monday…" there is when it was sent).
func unwrapped(_ text: String) -> String {
    var t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    // A card's number ("CA************1234") goes whole, before the stars do.
    for (find, put) in [("(?:\\b[A-Z]{2})?[ \\t]?[*•]{4,}[ \\t*•-]*\\d{2,6}\\b", " "), ("\\]\\(\\s*https?://[^)\\s]*\\s*\\)", "]"), ("<\\s*https?://[^>]*>", " "), ("https?://\\S+", " "), ("\\*+(?=[A-Za-z])|(?<=[A-Za-z:.,])\\*+", "")] {
        t = t.replacingOccurrences(of: find, with: put, options: .regularExpression)
    }
    let lines = t.components(separatedBy: "\n")
    func label(_ l: String) -> String? { l.firstMatch(of: /^[>\s]*(From|Sent|Date|To|Cc|Subject|Reply-To)\s*:/).map { String($0.1) } }
    var out: [String] = [], i = 0
    while i < lines.count {
        let l = lines[i]
        // Some put it all on one line.
        if l.contains("From:"), l.contains("To:"), l.contains("Sent:") || l.contains("Subject:") { i += 1; continue }
        if l.contains(/^[>\s]*On .{6,160} wrote:\s*$/) { i += 1; continue }
        if label(l) != nil {
            var labels: Set<String> = [], last = i, j = i
            while j < lines.count, j - last <= 2 {
                if let k = label(lines[j]) { labels.insert(k); last = j }
                j += 1
            }
            // "From: Los Angeles", "To: Newark" is the flight itself.
            if labels.count > 1, labels.contains("Subject") || labels.contains("Sent") { i = last + 1; continue }
        }
        out.append(l)
        i += 1
    }
    return current(out.joined(separator: "\n"))
}

/// "Your previous itinerary … Your new itinerary …": only the new one.
private func current(_ text: String) -> String {
    let old = /(?im)^[^\n]{0,24}\b(?:previous|original|old) (?:itinerary|schedule|flights?|flight details)\b[^\n]{0,12}$/
    let new = /(?im)^[^\n]{0,24}\b(?:new|updated|revised) (?:itinerary|schedule|flights?|flight details)\b[^\n]{0,12}$/
    guard let from = text.firstMatch(of: old), let to = text[from.range.upperBound...].firstMatch(of: new) else { return text }
    return text[..<from.range.lowerBound] + "\n" + text[to.range.lowerBound...]
}

/// `airline` is the code of the one an email is from.
public func readFlights(_ text: String, trip: Trip, airline: String = "") -> ReadFlights {
    let src = Source(unwrapped(text), trip)
    let dates = src.dates(), times = src.times(), codes = src.airportCodes()
    let named = src.airportNames(cities: false), cities = src.airportNames(cities: true)
    // A confirmation often names a flight more than once: the first telling is the full one, or the next is.
    var numbers = src.flightNumbers(from: airline)
    let mentions = numbers
    if numbers.isEmpty { return ReadFlights(confirmation: src.confirmation(like: "[A-Z0-9]{5,8}")) }

    func inside(_ r: Range<Int>, _ x: Range<Int>) -> Bool { r.contains(x.lowerBound) }
    func words(_ r: Range<Int>) -> String { src.ns.substring(with: NSRange(location: r.lowerBound, length: r.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
    let places = codes + named + cities

    /// Where a flight's part of the text starts: its line, and a line above it that is just the date (with a time, only for
    /// the first: after that it could be when the one before lands).
    func top(_ i: Int) -> Int {
        let own = src.line(of: numbers[i].at.lowerBound)
        if let start = headed(i) { return start }
        // "8:45 AM Sat, May 02 DL2412" under "LGA", or the first flight's number under "LAS" and "JFK".
        let late = times.contains { inside(own, $0.at) && $0.at.upperBound <= numbers[i].at.lowerBound } && !places.contains { inside(own, $0.at) }
        let bare = !places.contains { inside(own, $0.at) }
        if late || i == 0 && bare, let start = climbed(i, ends: late ? 1 : 2) { return start }
        var start = own.lowerBound
        for _ in 0..<2 {
            guard start > 0 else { break }
            let above = src.line(of: start - 1)
            guard words(above).isEmpty || dates.contains(where: { inside(above, $0.at) }) && (i == 0 || !times.contains(where: { inside(above, $0.at) })) && !numbers.contains(where: { inside(above, $0.at) }) else { break }
            start = above.lowerBound
        }
        return start
    }
    /// "JFK" and "PUJ", each on a line of its own right above "Flight 869": where that starts. nil if it isn't so.
    func headed(_ i: Int) -> Int? {
        var start = src.line(of: numbers[i].at.lowerBound).lowerBound, codesAbove: [String] = []
        while start > 0, codesAbove.count < 2 {
            let above = src.line(of: start - 1), w = words(above)
            start = above.lowerBound
            if w.isEmpty { continue }
            guard w.count == 3, let c = codes.first(where: { inside(above, $0.at) }), !codesAbove.contains(c.value.code) else { return nil }
            codesAbove.append(c.value.code)
        }
        return codesAbove.count == 2 ? start : nil
    }
    /// The same when the number is in the middle ("Bali", "11:20", "6E 1606", "Bengaluru", "15:10"): up over short lines to
    /// the airport it leaves from, and the date over that. nil if there isn't one.
    func climbed(_ i: Int, ends: Int) -> Int? {
        var start = src.line(of: numbers[i].at.lowerBound).lowerBound, seen: Set<String> = [], top: Int?, steps = 0
        while start > 0, steps < 7 {
            let above = src.line(of: start - 1), w = words(above)
            start = above.lowerBound
            if w.isEmpty { continue }
            steps += 1
            if w.count > 40 || numbers.contains(where: { inside(above, $0.at) }) { break }
            let here = places.filter { inside(above, $0.at) }.map(\.value.code)
            if seen.count >= ends, here.isEmpty || !seen.isSuperset(of: here) {
                if dates.contains(where: { inside(above, $0.at) }) { top = start }
                break
            }
            seen.formUnion(here)
            if seen.count >= ends { top = start }
        }
        return top
    }
    func bottom(_ i: Int) -> Int { src.line(of: i).upperBound }

    let leaving = "from|depart(?:s|ing|ure)?|origin|leav(?:es|ing)", landing = "to|arriv(?:es?|al|ing)|destination"
    /// What a label says ("Depart: 10:25 AM", "To: Newark"): the rest of its line, up to the other label.
    func labelled(_ label: String, not other: String, _ r: Range<Int>, startsLine: Bool) -> [Range<Int>] {
        src.matches("\(startsLine ? "(?m)^[>|\\s]*" : "\\b")(?:\(label))\\b[^\\n:|]{0,14}[:|]", in: r).map { m in
            let rest = m.at.upperBound..<max(m.at.upperBound, src.line(of: m.at.upperBound - 1).upperBound)
            return rest.lowerBound..<(src.matches("\\b(?:\(other))\\b[^\\n:|]{0,14}[:|]", in: rest).first?.at.lowerBound ?? rest.upperBound)
        }
    }

    func leg(_ number: String, _ r: Range<Int>) -> (seg: Seg, score: Int) {
        func inOrder(_ found: [Found<Airport>], _ r: Range<Int>) -> [Found<Airport>] {
            var out: [Found<Airport>] = []
            for c in found.sorted(by: { $0.at.lowerBound < $1.at.lowerBound }) where inside(r, c.at) && !out.contains(where: { $0.value == c.value }) { out.append(c) }
            return out
        }
        // Where from and to. Codes are surest, but not ones a long way below the names.
        var ends = inOrder(codes, r)
        if ends.count < 2 { ends = inOrder(codes + named, r) }
        let every = inOrder(places, r)
        if ends.count < 2 || every.count >= 2 && every[1].at.upperBound + 300 < ends[1].at.lowerBound { ends = every }
        // "FI 613 - New York JFK", then "KEF" and "JFK": the heading is where it's going.
        for n in mentions where inside(r, n.at) && n.value == number && ends.count >= 2 {
            let own = src.line(of: n.at.lowerBound), after = codes.filter { inside(r, $0.at) && $0.at.lowerBound >= own.upperBound }.map(\.value.code)
            let title = Set(places.filter { inside(own, $0.at) }.map(\.value.code))
            if title == [ends[0].value.code], !words(own).contains(/(?i)\b(from|depart\w*|leav\w*)\b/), after.count >= 2, after[0] != ends[0].value.code, after[1] == ends[0].value.code,
               let from = codes.first(where: { inside(r, $0.at) && $0.at.lowerBound >= own.upperBound }) { ends = [from, ends[0]]; break }
        }
        // "Tokyo (Haneda) to New York (JFK)", then "HND - JFK": two codes joined up say which way.
        if ends.count == 2 {
            let ways = Set(src.matches("\\b([A-Z]{3})\\s{0,3}(?:-{1,2}>?|–|—|→|➝|➔|›|>|to|TO)\\s{0,3}([A-Z]{3})\\b", ignoringCase: false, in: r).map { [$0.groups[1], $0.groups[2]] }
                .filter { Set($0) == Set(ends.map(\.value.code)) })
            if ways.count == 1, ways.first?.first == ends[1].value.code { ends.reverse() }
        }
        func end(_ label: String, not other: String) -> Found<Airport>? {
            labelled(label, not: other, r, startsLine: true).lazy.compactMap { inOrder(codes, $0).first ?? inOrder(named, $0).first ?? inOrder(cities, $0).first }.first
        }
        if let a = end(leaving, not: landing), let b = end(landing, not: leaving), a.value != b.value { ends = [a, b] }

        // When. "Depart: 10:25 AM  10:10 AM (change)" is the later one.
        var when: [Found<Int>] = []
        for t in times where inside(r, t.at) && !when.contains(where: { $0.value == t.value }) { when.append(t) }
        func time(_ label: String, not other: String) -> Found<Int>? {
            labelled(label, not: other, r, startsLine: false).lazy.compactMap { rest in
                let t = times.filter { inside(rest, $0.at) }
                return words(rest).localizedCaseInsensitiveContains("change") ? t.last : t.first
            }.first
        }
        let leaves = time(leaving, not: landing), lands = time(landing, not: leaving)
        let pair = zip(when, when.dropFirst()).first { a, b in
            a.at.upperBound <= b.at.lowerBound && src.ns.substring(with: NSRange(location: a.at.upperBound, length: b.at.lowerBound - a.at.upperBound)).contains(/^\s{0,3}(-|–|—|→|to)\s{0,3}$/)
        }
        let moved = when.count >= 2 && src.ns.substring(with: NSRange(location: when[0].at.upperBound, length: when[1].at.lowerBound - when[0].at.upperBound)).contains(/^[^\n]{0,30}→[^\n]{0,30}$/)
            && src.text.contains(/(?i)\b(departure|arrival) time\b.{0,90}\bchanged?\b/)
        if let leaves, let lands { when = [leaves, lands] } else if moved {
            // "Details: 08:30 → 08:55" is one time that changed.
            when = [when[0]]
        } else if let pair { when = [pair.0, pair.1] } else if when.count > 2, ends.count >= 2,
            ends[0].at.lowerBound < when[0].at.lowerBound, when[1].at.lowerBound < ends[1].at.lowerBound,
            let t = when.first(where: { $0.at.lowerBound > ends[1].at.lowerBound }) {
            // "Bali 11:20 … 10:05 Bengaluru 15:10": the one between is something else.
            when = [when[0], t]
        } else if when.count == 1 {
            // Only when it leaves, if it says so.
            if leaves == nil, !words(src.line(of: when[0].at.lowerBound)).contains(/(?i)\bdepart/) { when = [] }
        }

        // Which day. The day it lands says which day it left.
        var day = "", landed: String?
        for d in dates where inside(r, d.at) {
            let after = when.count >= 2 && d.at.lowerBound >= when[1].at.upperBound && src.line(of: d.at.lowerBound) == src.line(of: when[1].at.lowerBound)
            if src.isLanding(d.at) || day.isEmpty && after { landed = d.value; break }
            if day.isEmpty { day = d.value }
        }
        let home = nonEmpty(trip.tz) ?? "UTC"
        func end(_ i: Int) -> End {
            let a = ends.count >= 2 ? ends[i].value : nil
            return End(name: a?.label ?? "", tz: a?.tz ?? home, date: day, min: when.indices.contains(i) ? when[i].value : nil)
        }
        var seg = Seg(id: nextSegID(), number: number, from: end(0), to: end(1))
        if day.isEmpty, let landed {
            day = [landed, addDays(landed, -1)].first { seg.from.date = $0; return arrivalDate(seg) == landed } ?? landed
            seg.from.date = day; seg.to.date = landed
        }
        return (seg, (ends.count >= 2 ? 2 : 0) + min(when.count, 2) + (day.isEmpty ? 0 : 1))
    }

    /// Each flight's details come after its number, or before it, or on both sides.
    enum Reading { case after, before, around }
    func read(_ how: Reading) -> [(seg: Seg, score: Int)] {
        let tops = numbers.indices.map { i in how == .around ? climbed(i, ends: 1) ?? top(i) : top(i) }
        return numbers.enumerated().map { i, n in
            how != .before
                ? leg(n.value, tops[i]..<(i + 1 < numbers.count ? max(n.at.upperBound, tops[i + 1]) : src.ns.length))
                : leg(n.value, (i > 0 ? min(n.at.lowerBound, bottom(numbers[i - 1].at.upperBound)) : 0)..<bottom(n.at.upperBound))
        }
    }
    func best(_ legs: [(seg: Seg, score: Int)]) -> (legs: [Seg], score: Int) {
        // Told twice: keep the fuller telling, in the place of the first.
        var order: [String] = [], by: [String: (seg: Seg, score: Int)] = [:]
        for l in legs {
            if by[l.seg.number] == nil { order.append(l.seg.number) }
            if (by[l.seg.number]?.score ?? -1) < l.score { by[l.seg.number] = l }
        }
        return (order.compactMap { by[$0]?.seg }, order.reduce(0) { $0 + (by[$1]?.score ?? 0) })
    }
    // The same flight named twice in a row ("Flight UA 837 … operated as UA 837") is one part.
    numbers = numbers.enumerated().filter { i, n in i == 0 || numbers[i - 1].value != n.value || n.at.lowerBound - numbers[i - 1].at.upperBound > 400 }.map(\.element)
    // "NH 110", "UA 7901 Marketing": two airlines' numbers with nothing between them are one flight. The one writing knows its own.
    var i = 0
    while i + 1 < numbers.count {
        let a = numbers[i], b = numbers[i + 1], between = a.at.upperBound..<max(a.at.upperBound, b.at.lowerBound)
        if a.value.prefix(2) != b.value.prefix(2), between.count <= 60, !(places.map(\.at) + dates.map(\.at) + times.map(\.at)).contains(where: { inside(between, $0) }) {
            if !airline.isEmpty, b.value.hasPrefix(airline + " ") { numbers[i].value = b.value }
            numbers.remove(at: i + 1)
        } else { i += 1 }
    }
    var told = best(read(.after))
    for how in [Reading.before, .around] {
        let other = best(read(how))
        if other.score > told.score { told = other }
    }
    var legs = told.legs

    // Dates: a connection with none of its own leaves the day the one before it lands, or the day after.
    for i in legs.indices {
        if legs[i].from.date.isEmpty, i > 0, !legs[i - 1].to.date.isEmpty {
            legs[i].from.date = legs[i - 1].to.date
            if let landed = endMs(legs[i - 1].to), let leaves = endMs(legs[i].from), leaves < landed {
                legs[i].from.date = addDays(legs[i].from.date, 1)
            }
        }
        if legs[i].from.date.isEmpty { continue }
        legs[i].to.date = arrivalDate(legs[i])
        // Longer than any flight there is: one of the times was something else.
        if let m = journeyMinutes([legs[i]]), m > 20 * 60 {
            legs[i].to.min = nil
            legs[i].to.date = legs[i].from.date
        }
    }

    var out = ReadFlights(confirmation: src.confirmation(like: "[A-Z0-9]{5,8}"))
    for l in legs {
        if let last = out.journeys.last?.last, !l.from.name.isEmpty, last.to.name == l.from.name,
           let landed = endMs(last.to), let leaves = endMs(l.from), (0..<24 * 3_600_000).contains(leaves - landed) {
            out.journeys[out.journeys.count - 1].append(l)
        } else {
            out.journeys.append([l])
        }
    }
    let seats = src.matches("\\bseats?\\b[ :]*(?-i:(\\d{1,2}[A-L](?:\\s*[,&]\\s*\\d{1,2}[A-L])*))\\b").map { $0.groups[1] }
    // One seat for several flights would be on the wrong ones.
    if out.journeys.count == 1, out.journeys[0].count == 1, let s = seats.first { out.seat = s }
    return out
}

// MARK: - Hotels

private let hotelWord = "hotel|hostel|inn|resort|ryokan|suites?|lodge|villas?|motel|b&b|guest ?house|residences?|apartments?|riad|hyatt|hilton|marriott|sheraton|westin|ritz.carlton|four seasons|intercontinental|novotel|ibis|mercure|sofitel|radisson|aman|hoshinoya|machiya|house|palace|spa"

public func readHotel(_ text: String, trip: Trip) -> ReadHotel {
    let src = Source(text, trip)
    let dates = src.dates()
    var out = ReadHotel(confirmation: src.confirmation(like: "[A-Z0-9][A-Z0-9.-]{3,17}[A-Z0-9]"))
    out.provider = ["Booking.com", "Airbnb", "Expedia", "Hotels.com", "Agoda", "Vrbo", "Trip.com", "Priceline", "Hostelworld", "Japanican", "Jalan", "Rakuten Travel"]
        .first { !src.matches("\\b\(NSRegularExpression.escapedPattern(for: $0))\\b").isEmpty } ?? ""

    // "Check-in", "Arrival" … and the first date after each. In columns, both labels come before both dates.
    let ins = src.matches("\\b(?:check(?:ing)?[ -]?in|arrival|arrive)\\b").map(\.at.lowerBound)
    let outs = src.matches("\\b(?:check(?:ing)?[ -]?out|departure|depart)\\b").map(\.at.lowerBound)
    func first(after i: Int, before end: Int) -> Found<String>? { dates.first { $0.at.lowerBound >= i && $0.at.lowerBound < end && $0.at.lowerBound - i < 160 } }
    search: for i in ins {
        for o in outs where o > i {
            if let a = first(after: i, before: o), let b = first(after: o, before: .max), a.value < b.value {
                (out.checkIn, out.checkOut) = (a.value, b.value)
            } else {
                let next = dates.filter { $0.at.lowerBound > o && $0.at.lowerBound - o < 160 }.prefix(2).map(\.value)
                if next.count == 2, next[0] < next[1] { (out.checkIn, out.checkOut) = (next[0], next[1]) }
            }
            if out.checkIn != nil { break search }
        }
    }
    // "20 Mar 2027 – 24 Mar 2027", "Mar 20-24, 2027"
    if out.checkIn == nil {
        let pairs = zip(dates, dates.dropFirst()).filter { a, b in
            a.value < b.value && b.at.lowerBound - a.at.upperBound < 14
        }
        if let (a, b) = pairs.first { (out.checkIn, out.checkOut) = (a.value, b.value) }
    }

    // "from 3:00 PM", "after 15:00", "until 11 AM" near their labels.
    func time(_ labels: [Int], stop: [Int]) -> Int? {
        for l in labels {
            let end = min(l + 160, stop.first { $0 > l } ?? .max, src.ns.length)
            guard end > l else { continue }
            for m in src.matches("(\\d{1,2})(?:[:.](\\d\\d))?\\s?([ap])\\.?m\\b|\\b([01]?\\d|2[0-3]):(\\d\\d)\\b", in: l..<end) {
                if let h = Int(m.groups[1]), (1...12).contains(h) { return (h % 12 + (m.groups[3].lowercased() == "p" ? 12 : 0)) * 60 + (Int(m.groups[2]) ?? 0) }
                if let h = Int(m.groups[4]), let min = Int(m.groups[5]), min < 60 { return h * 60 + min }
            }
        }
        return nil
    }
    // Nobody checks in at dawn or out at night: that's some other time.
    out.checkInMin = time(ins, stop: outs).flatMap { $0 >= 10 * 60 ? $0 : nil }
    out.checkOutMin = time(outs, stop: ins).flatMap { (6 * 60...16 * 60).contains($0) ? $0 : nil }

    // The name: as part of a sentence, else the first short line that sounds like a place to stay.
    func tidy(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "!.,:;*|-–—\"“”"))) }
    func isName(_ s: String) -> Bool {
        (3...60).contains(s.count) && s.first.map { $0.isUppercase || $0.isNumber || !$0.isASCII } == true
            && !s.contains(/(?i)\b(your|you|confirm|confirmed|confirmation|booking|check|http|www|policy|total|guests?|nights?|number|details|address|phone|please|thank|thanks|room|view|manage|cancel|free|price)\b|@/)
    }
    func isPlace(_ s: String) -> Bool { s.range(of: "\\b(?:\(hotelWord))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    let phrases = src.matches("(?:reservation|stay|booking|booked|staying|stay is confirmed) (at|with|in) (?:the )?([^\\n]{3,60}?)(?= is | has | for | from | on |[!.,\\n]|$)")
        .map { (word: $0.groups[1].lowercased(), what: tidy($0.groups[2])) }.filter { isName($0.what) }
    // "Your booking in Kyoto" is a town; "your stay in Hotel Granvia" isn't.
    out.city = phrases.first { $0.word == "in" && !isPlace($0.what) }?.what ?? ""
    let said = phrases.filter { $0.word != "in" || isPlace($0.what) }.map(\.what)
    let lines = src.text.split(separator: "\n").map { tidy(String($0)) }
    out.name = said.first { !$0.hasPrefix("Booking.com") } ?? lines.first { isName($0) && isPlace($0) } ?? ""
    return out
}
