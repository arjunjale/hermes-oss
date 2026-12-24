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

private struct Found<T> {
    var value: T
    /// Offsets into the text.
    var at: Range<Int>
}

private struct Source {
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

    func dates() -> [Found<String>] {
        var out: [Found<String>] = []
        func add(_ at: Range<Int>, _ d: String?) {
            guard let d, !out.contains(where: { $0.at.overlaps(at) }) else { return }
            // When it was booked, not when you go.
            if before(at.lowerBound).contains(/\b(booked|issued|issue date|purchased|booking date|order date|sent|printed)\b/) { return }
            out.append(Found(value: d, at: at))
        }
        for m in matches("\\b(20\\d\\d)-(\\d\\d)-(\\d\\d)\\b") { add(m.at, day(Int(m.groups[1]), Int(m.groups[2])!, Int(m.groups[3])!)) }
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
            if both.count == 1 { add(m.at, both.first) }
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
            if before(m.at.lowerBound).contains(/(duration|layover|connection|travel time|flight time|total|boarding|boards|gate closes|doors|bag drop|check.?in|be there|arrive at the airport by|updated|gmt|utc)\b[^\n]{0,14}$/) { return nil }
            let rest = ns.substring(with: NSRange(location: m.at.upperBound, length: Swift.min(8, ns.length - m.at.upperBound))).lowercased()
            if half.isEmpty && rest.contains(/^\s?(h|hr|hrs|hours|min)\b/) { return nil }
            return Found(value: (half.isEmpty ? h : h % 12 + (half == "p" ? 12 : 0)) * 60 + (min ?? 0), at: m.at)
        }
    }

    // MARK: Airports and flight numbers

    /// Codes that are also words in capitals ("SAT, MAR 20"): taken only in brackets.
    private static let words: Set<String> = ["SAT", "PER", "CAN", "MAN", "SIN", "HAM", "SUB", "PEN", "MAD", "BUD", "CUR", "BOB", "COS", "HAN", "ACE", "MAY"]

    func airportCodes() -> [Found<Airport>] {
        matches("(\\()?\\b([A-Z]{3})\\b(\\))?", ignoringCase: false).compactMap { m in
            guard let a = airport(code: m.groups[2]) else { return nil }
            if Self.words.contains(a.code) && (m.groups[1].isEmpty || m.groups[3].isEmpty) { return nil }
            return Found(value: a, at: m.at)
        }
    }

    /// Airports by name, for a confirmation without codes: "Heathrow", and with `cities` "Denver" (never
    /// a city with several airports).
    func airportNames(cities: Bool) -> [Found<Airport>] {
        let vague: Set<String> = ["Bush", "City", "Hobby", "South", "Capital", "Kennedy", "Reagan", "Midway", "World Central", "Fort Worth"]
        var out: [Found<Airport>] = []
        for a in airports {
            let name = a.name.isEmpty ? (cities ? a.city : "") : vague.contains(a.name) ? "\(a.city) \(a.name)" : a.name
            guard name.count >= 4, text.localizedStandardContains(name) else { continue }
            for m in matches("\\b\(NSRegularExpression.escapedPattern(for: name))\\b") { out.append(Found(value: a, at: m.at)) }
        }
        return out
    }

    /// Airline codes that turn up as other things ("11:40 AM 2 bags", "TO 14"): taken only when joined up or called a flight.
    private static let unsure: Set<String> = ["AM", "TO", "AT", "OK", "IT", "BY", "ME", "OS", "AS", "LA", "PR", "CA", "SK", "SA", "OD", "AD", "FI", "RO", "PC", "VA", "MS", "DE", "MU", "AR", "NZ", "AZ", "IB", "HD"]

    func flightNumbers() -> [Found<String>] {
        var out: [Found<String>] = []
        for m in matches("\\b([A-Z]{2}|[A-Z]\\d|\\d[A-Z])(\\s?)0{0,3}([1-9]\\d{0,3})\\b(?![:/])", ignoringCase: false) {
            let code = m.groups[1], number = "\(code) \(m.groups[3])"
            guard airline(of: number) != nil else { continue }
            if Self.unsure.contains(code) && !m.groups[2].isEmpty && !before(m.at.lowerBound, 12).contains("flight") { continue }
            out.append(Found(value: number, at: m.at))
        }
        // "United 837", "American Airlines Flight 100"
        for (code, name) in airlinesByName {
            let name = NSRegularExpression.escapedPattern(for: name)
            for m in matches("\\b\(name)(?: air ?lines| airways)?,?(?: flight)?(?: number| no\\.?)? ?#?([1-9]\\d{0,3})\\b(?![:/])") {
                guard !(m.groups[1].hasPrefix("20") && m.groups[1].count == 4), !out.contains(where: { $0.at.overlaps(m.at) }) else { continue }
                out.append(Found(value: "\(code) \(m.groups[1])", at: m.at))
            }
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

public func readFlights(_ text: String, trip: Trip) -> ReadFlights {
    let src = Source(text, trip)
    let dates = src.dates(), times = src.times(), codes = src.airportCodes()
    let named = src.airportNames(cities: false), cities = src.airportNames(cities: true)
    // A confirmation often names a flight more than once: the first telling is the full one, or the next is.
    var numbers = src.flightNumbers()
    if numbers.isEmpty { return ReadFlights(confirmation: src.confirmation(like: "[A-Z0-9]{5,8}")) }

    /// Where a flight's part of the text starts: its line, and a line above it that is just the date.
    func top(_ i: Int) -> Int {
        var start = src.line(of: i).lowerBound
        for _ in 0..<2 {
            guard start > 0 else { break }
            let above = src.line(of: start - 1)
            let has = { (r: Range<Int>) in above.overlaps(r) && !r.isEmpty }
            let blank = src.ns.substring(with: NSRange(location: above.lowerBound, length: above.count)).allSatisfy(\.isWhitespace)
            guard blank || dates.contains(where: { has($0.at) }) && !times.contains(where: { has($0.at) }) && !numbers.contains(where: { has($0.at) }) else { break }
            start = above.lowerBound
        }
        return start
    }
    func bottom(_ i: Int) -> Int { src.line(of: i).upperBound }

    func leg(_ number: String, _ r: Range<Int>) -> (seg: Seg, score: Int) {
        func inOrder(_ found: [Found<Airport>]) -> [Airport] {
            var out: [Airport] = []
            for c in found.sorted(by: { $0.at.lowerBound < $1.at.lowerBound }) where r.contains(c.at.lowerBound) && !out.contains(c.value) { out.append(c.value) }
            return out
        }
        var ends = inOrder(codes)
        if ends.count < 2 { ends = inOrder(codes + named) }
        if ends.count < 2 { ends = inOrder(codes + named + cities) }
        let when = times.filter { r.contains($0.at.lowerBound) }.map(\.value)
        let date = dates.first { r.contains($0.at.lowerBound) }?.value ?? ""
        let home = nonEmpty(trip.tz) ?? "UTC"
        func end(_ i: Int) -> End {
            let a = ends.count >= 2 ? ends[i] : nil
            return End(name: a?.label ?? "", tz: a?.tz ?? home, date: date, min: when.count >= 2 ? when[i] : nil)
        }
        return (Seg(id: nextSegID(), number: number, from: end(0), to: end(1)),
                (ends.count >= 2 ? 2 : 0) + (when.count >= 2 ? 2 : 0) + (date.isEmpty ? 0 : 1))
    }

    /// Each flight's details come after its number, or before it.
    func read(after: Bool) -> [(seg: Seg, score: Int)] {
        numbers.enumerated().map { i, n in
            let range = after
                ? top(n.at.lowerBound)..<(i + 1 < numbers.count ? max(n.at.upperBound, top(numbers[i + 1].at.lowerBound)) : src.ns.length)
                : (i > 0 ? min(n.at.lowerBound, bottom(numbers[i - 1].at.upperBound)) : 0)..<bottom(n.at.upperBound)
            return leg(n.value, range)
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
    let a = best(read(after: true)), b = best(read(after: false))
    var legs = b.score > a.score ? b.legs : a.legs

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
