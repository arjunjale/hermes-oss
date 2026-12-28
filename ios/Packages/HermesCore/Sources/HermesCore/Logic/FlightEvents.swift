import Foundation

// Finds the flights in a calendar. Airlines, TripIt, Gmail and people all write them differently, so an
// event counts only if it names a flight or a pair of airports, and anything guessed carries a doubt.

public struct CalendarEvent: Hashable, Sendable {
    public var id: String
    public var title: String
    public var location: String
    public var notes: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    /// The zone its times were written in.
    public var tz: String

    public init(id: String, title: String, location: String = "", notes: String = "", start: Date, end: Date, allDay: Bool = false, tz: String = "UTC") {
        self.id = id; self.title = title; self.location = location; self.notes = notes
        self.start = start; self.end = end; self.allDay = allDay; self.tz = tz
    }
}

/// Text read as if for a trip around a day, which settles dates with no year and 03/04.
func source(_ text: String, on day: String) -> Source {
    Source(text, Trip(id: "", name: "", startDate: day, endDate: addDays(day, 330), tz: "UTC"))
}

/// The day it is somewhere, and the minutes since midnight.
private func clock(_ d: Date, _ tz: String) -> (day: String, min: Int) {
    let z = msToZoned(Int((d.timeIntervalSince1970 * 1000).rounded()), tz)
    return (z.date, z.min)
}

/// Whether a flight that far could take that long.
func plausible(minutes: Int, km: Double) -> Bool {
    let usual = Double(usualMinutes(km: km))
    return Double(minutes) > usual * 0.55 && Double(minutes) < usual * 1.6 + 75
}

/// A quick look, to leave most of a calendar unread: a flight number, two codes, or a word for flying.
public func mayBeFlight(title: String, location: String, notes: String) -> Bool {
    if title.contains(/(?i)\b(flight|fly|flying|flug|vol|vuelo|volo|airlines?|airways)\b|[✈🛫🛬🛩]/) || title.contains(/\b[A-Z]{3}\b.{1,8}\b[A-Z]{3}\b/) { return true }
    guard title.contains(/\b(?:[A-Za-z]{2}|[A-Za-z]\d|\d[A-Za-z]|[A-Za-z]{3,})\s?\d{1,4}\b/) else { return false }
    // "Q3 2027", "Room 204": a number alone needs something about flying near it, or nothing else at all.
    return title.contains(/\b(?:[A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{1,4}\b/) || "\(location) \(notes)".contains(/(?i)\b(flight|airline|airport|terminal)\b/)
}

/// The flight an event is about. Airports it doesn't name come back empty, for its number to settle.
public func readFlight(_ e: CalendarEvent) -> FoundFlight? {
    let title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let day = clock(e.start, e.allDay ? (validZone(e.tz) ? e.tz : "UTC") : "UTC").day
    let head = source(title, on: day), place = source(e.location, on: day), body = source(e.notes, on: day)
    if title.contains(/(?i)\bcancel{1,2}ed\b/) { return nil }

    let inTitle = head.flightNumbers().first?.value
    let codes = head.airportCodes().map(\.value).reduce(into: [Airport]()) { if !$0.contains($1) { $0.append($1) } }
    let aboutFlying = title.contains(/(?i)\b(flight|fly|flying|flug|vol|vuelo|volo)\b|[✈🛫🛬🛩]/)
    // Around a flight, but not the flight.
    if title.contains(/(?i)\b(pick(ing)?[ -]?up|drop(ping)?[ -]?off|check[ -]?in|uber|lyft|taxi|cab|parking|shuttle|leave (for|home)|book(ing)?|buy|refund|track|remind|remember|boarding (starts|opens)|cancel|drive|train|lounge)\b/),
       !(inTitle != nil && codes.count == 2) { return nil }
    // "Flight to Denver"
    let toward = title.firstMatch(of: /(?i)\bto\s+(.+?)(?:\s*[(\[,|·•–—]|\s+-\s|\s+on\s|$)/).map { String($0.1) }.flatMap { airport(named: $0) ?? airports(city: $0).first }
    guard inTitle != nil && (aboutFlying || codes.count >= 1 || !place.airportCodes().isEmpty || e.notes.contains(/(?i)\b(flight|airline|airport|terminal|depart)/) || title.count < 16)
            || codes.count == 2 && (aboutFlying || title.count < 40)
            || aboutFlying && (toward != nil || codes.count == 1 || !place.airportCodes().isEmpty || body.flightNumbers().first != nil) else { return nil }
    let number = inTitle ?? place.flightNumbers().first?.value ?? body.flightNumbers().first?.value ?? ""

    var doubt: String?
    var from: Airport?, to: Airport?
    func guess(_ city: String, not: Airport?) -> Airport? {
        let near = airports(city: city).filter { $0 != not }
        // Its own notes say which.
        let said = near.filter { a in (place.airportCodes() + body.airportCodes()).contains { $0.value == a } }
        if let a = said.first { return a }
        if near.count > 1 { doubt = near[0].city + manyAirports }
        return near.first
    }
    if codes.count >= 2 {
        (from, to) = (codes[0], codes[1])
    } else {
        // "Flight to Tokyo (NH 7)" at "San Francisco SFO", as Gmail writes it.
        let at = place.airportCodes().first?.value ?? airport(named: e.location) ?? place.airportNames(cities: true).first?.value
        if let m = title.firstMatch(of: /(?i)\bfrom\s+(.+?)\s+to\s+(.+?)(?:\s*[(\[,|·•–—]|\s+-\s|\s+on\s|$)/) {
            from = airport(named: String(m.1)) ?? guess(String(m.1), not: nil) ?? at
            to = airport(named: String(m.2)) ?? guess(String(m.2), not: from)
        } else if let m = title.firstMatch(of: /(?i)\bto\s+(.+?)(?:\s*[(\[,|·•–—]|\s+-\s|\s+on\s|$)/) {
            let b = airport(named: String(m.1)) ?? guess(String(m.1), not: nil)
            to = b
            from = at != b ? at : nil
        }
        if from == nil || to == nil {
            // The first two airports in the rest of it, in order.
            let rest = (codes + (place.airportCodes() + body.airportCodes()).map(\.value)).reduce(into: [Airport]()) { if !$0.contains($1) { $0.append($1) } }
            if let to, let a = rest.first(where: { $0 != to }) { from = from ?? a } else if to == nil, rest.count >= 2 { (from, to) = (rest[0], rest[1]) }
        }
        if to == nil, from == nil, let m = "\(title)\n\(e.notes)".firstMatch(of: /(?m)([A-Z][\p{L}.' ]{2,24}?)\s*(?:→|➝|->|–|—| - | to )\s*([A-Z][\p{L}.' ]{2,24}?)(?=\s*(?:[(\[,|·•\n]|$))/) {
            from = airport(named: String(m.1)) ?? guess(String(m.1), not: nil)
            to = airport(named: String(m.2)) ?? guess(String(m.2), not: from)
        }
    }
    if from == to { to = nil }
    if from == nil || to == nil {
        // Only a number, or only where to: some other flight may tell, or whoever took it.
        guard !number.isEmpty || to != nil else { return nil }
        doubt = to != nil ? "Where from?" : from != nil ? "Where to?" : "Which airports?"
    }

    var f = LoggedFlight(from: from?.code ?? "", to: to?.code ?? "", date: day, number: number, source: .calendar, ref: "cal:\(e.id)")
    if !e.allDay {
        let a = clock(e.start, from?.tz ?? e.tz)
        (f.date, f.depMin) = (a.day, a.min)
        if let from, let to {
            let km = distanceKm(from.spot, to.spot), minutes = Int(e.end.timeIntervalSince(e.start) / 60)
            if plausible(minutes: minutes, km: km) {
                let b = clock(e.end, to.tz)
                (f.arrDate, f.arrMin) = (b.day, b.min)
            } else {
                // Local times at both ends, but written down as one zone's.
                let s = clock(e.start, e.tz), z = clock(e.end, e.tz)
                if let x = zonedToMs(s.day, s.min, from.tz), let y = zonedToMs(z.day, z.min, to.tz), plausible(minutes: (y - x) / 60_000, km: km) {
                    (f.date, f.depMin, f.arrDate, f.arrMin) = (s.day, s.min, z.day, z.min)
                } else if number.isEmpty {
                    doubt = doubt ?? "The times don't fit the distance"
                }
            }
        }
    }
    let said = source("\(title)\n\(e.location)\n\(e.notes)", on: day)
    f.code = said.confirmation(like: "[A-Z0-9]{6}")
    if let m = said.matches("\\bseats?\\b[ :]*(?-i:(\\d{1,2}[A-L]))\\b").first { f.seat = m.groups[1] }
    if number.isEmpty, codes.count < 2 { doubt = doubt ?? "No flight number" }
    return FoundFlight(flight: f, doubt: doubt, origin: title)
}

private let manyAirports = " has more than one airport"

extension FlightLog {
    /// Flights that only had a number take their airports from others with it, in the log or in the same import.
    /// "Flight to London" settles on Heathrow when that's where the airline has taken you, or brought you back from.
    public func completed(_ found: [FoundFlight]) -> [FoundFlight] {
        var routes: [String: LoggedFlight] = [:]
        for f in flights + found.map(\.flight) where !f.number.isEmpty && !f.from.isEmpty && !f.to.isEmpty { routes[f.number] = f }
        // Which airports an airline uses, by the cities.
        func between(_ a: String, _ b: String, _ number: String) -> String? {
            guard let from = airport(a), let to = airport(b), let airline = number.split(separator: " ").first else { return nil }
            return "\(airline) \(from.city) \(to.city)"
        }
        var uses: [String: Set<[String]>] = [:]
        for f in flights + found.filter({ $0.doubt == nil }).map(\.flight) {
            if let k = between(f.from, f.to, f.number) { uses[k, default: []].insert([f.from, f.to]) }
            if let k = between(f.to, f.from, f.number) { uses[k, default: []].insert([f.to, f.from]) }
        }
        return found.map { f in
            var f = f
            if let d = f.doubt, d.hasSuffix(manyAirports), let k = between(f.flight.from, f.flight.to, f.flight.number), let ways = uses[k], ways.count == 1, let way = ways.first {
                (f.flight.from, f.flight.to) = (way[0], way[1])
                f.doubt = nil
                return f
            }
            guard f.flight.from.isEmpty || f.flight.to.isEmpty, let known = routes[f.flight.number] else { return f }
            (f.flight.from, f.flight.to) = (known.from, known.to)
            // Its day and time were by the clock of a place we didn't know.
            f.doubt = "Airports from another \(f.flight.number)"
            return f
        }
    }
}

// MARK: - Keeping up with a calendar

/// What an event said the last time it was read, to tell when it's been changed.
public struct CalendarSaid: Codable, Hashable, Sendable {
    public var calendar: String
    public var says: String
}

/// What following the calendar did.
public struct CalendarNews: Hashable, Sendable {
    public var added: [LoggedFlight] = []
    public var moved: [LoggedFlight] = []
    public var removed: [LoggedFlight] = []

    /// "Added 2 flights from your calendar", or nil if there's nothing to say.
    public var title: String? {
        func one(_ f: LoggedFlight) -> String { "\(f.from) to \(f.to)" }
        let n = added.count + moved.count + removed.count
        if n == 0 { return nil }
        if n == added.count { return "Added \(n == 1 ? one(added[0]) : "\(n) flights") from your calendar" }
        if n == 1 { return moved.first.map { "Updated \(one($0)) from your calendar" } ?? "Took out \(one(removed[0])), gone from your calendar" }
        return "Updated \(n) flights from your calendar"
    }
}

extension FlightLog {
    /// Adds the flights a calendar has, and until they've left keeps the ones it's added the same as there: a new day or
    /// time, or gone. What you've changed yourself stays unless the event changes too. Only sure ones: nobody's looking.
    /// `calendars` are those that were read and had something in them, `from` and `to` the days that were looked at.
    public mutating func follow(calendar events: [FoundFlight], calendars: Set<String>, from: String, to: String, now: Date = Date()) -> CalendarNews {
        var news = CalendarNews()
        let found = completed(events).filter { f in
            f.doubt == nil && f.flight.ref != nil && airport(f.flight.from) != nil && airport(f.flight.to) != nil
        }
        let there = Set(events.compactMap(\.flight.ref))
        func says(_ f: LoggedFlight) -> String { [f.from, f.to, f.date, f.depMin.map(hhmm) ?? "", f.arrDate ?? "", f.arrMin.map(hhmm) ?? "", f.number].joined(separator: " ") }

        // Taken off the calendar, or cancelled.
        for f in flights where f.source == .calendar && f.date >= from && f.date <= to && !flown(f, now: now) {
            guard let r = f.ref, let was = said[r], !there.contains(r), calendars.contains(was.calendar) else { continue }
            said[r] = nil
            // Another event may have it too.
            if let g = found.first(where: { g in sameFlight(g.flight, f) && !flights.contains { $0.ref == g.flight.ref } }), let i = flights.firstIndex(where: { $0.id == f.id }) {
                flights[i].ref = g.flight.ref
            } else {
                news.removed.append(f)
            }
        }
        if !news.removed.isEmpty { drop(Set(news.removed.map(\.id))) }

        var fresh: [FoundFlight] = []
        for g in found {
            let ref = g.flight.ref!, new = says(g.flight)
            guard let i = flights.firstIndex(where: { $0.ref == ref }) else { fresh.append(g); continue }
            if let was = said[ref], was.says != new, !flown(flights[i], now: now) {
                var f = flights[i]
                (f.from, f.to, f.date, f.depMin, f.arrDate, f.arrMin) = (g.flight.from, g.flight.to, g.flight.date, g.flight.depMin, g.flight.arrDate, g.flight.arrMin)
                if !g.flight.number.isEmpty { f.number = g.flight.number }
                if flights[i] != f { flights[i] = f; news.moved.append(f) }
            }
            said[ref] = CalendarSaid(calendar: g.calendar ?? "", says: new)
        }
        let compared = compare(fresh)
        // One the phone noticed first: now there's a number and times for it.
        for g in compared {
            guard case .adds(let id) = g.state, let i = flights.firstIndex(where: { $0.id == id }), flights[i].source == .phone else { continue }
            add([g])
            news.moved.append(flights[i])
            if let r = g.flight.ref { said[r] = CalendarSaid(calendar: g.calendar ?? "", says: says(g.flight)) }
        }
        let new = compared.filter { $0.state == .new && $0.doubt == nil }
        add(new)
        for g in new { if let r = g.flight.ref { said[r] = CalendarSaid(calendar: g.calendar ?? "", says: says(g.flight)) } }
        news.added = new.map(\.flight)
        return news
    }
}

// MARK: - Calendar files (.ics)

/// The events in an .ics file, or in the invitation attached to an email.
public func readICS(_ text: String) -> [CalendarEvent] {
    // Long lines are folded onto the next with a space.
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
        .split(separator: "\n", omittingEmptySubsequences: true)
    var out: [CalendarEvent] = []
    var props: [String: (params: String, value: String)]?
    for line in lines {
        if line.hasPrefix("BEGIN:VEVENT") { props = [:]; continue }
        if line.hasPrefix("END:VEVENT") {
            if let p = props, let e = event(p, index: out.count) { out.append(e) }
            props = nil
            continue
        }
        guard props != nil, let colon = split(line) else { continue }
        let head = line[..<colon].split(separator: ";", maxSplits: 1).map(String.init)
        let name = head[0].uppercased()
        // Reminders inside an event repeat some of its fields.
        if props![name] == nil { props![name] = (head.count > 1 ? head[1] : "", String(line[line.index(after: colon)...])) }
    }
    return out
}

/// The colon that ends a line's name, not one in a quoted parameter.
private func split(_ line: Substring) -> Substring.Index? {
    var quoted = false
    for i in line.indices {
        if line[i] == "\"" { quoted.toggle() } else if line[i] == ":" && !quoted { return i }
    }
    return nil
}

private func event(_ p: [String: (params: String, value: String)], index: Int) -> CalendarEvent? {
    func text(_ k: String) -> String {
        (p[k]?.value ?? "").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\\\", with: "\\")
    }
    if p["STATUS"]?.value.uppercased() == "CANCELLED" { return nil }
    func when(_ k: String) -> (at: Date, allDay: Bool, tz: String)? {
        guard let v = p[k], let m = v.value.firstMatch(of: /^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d)(\d\d)?(Z)?)?/) else { return nil }
        let day = "\(m.1)-\(m.2)-\(m.3)"
        let named = v.params.firstMatch(of: /(?i)TZID="?\/?([^;"]+)"?/).map { String($0.1) } ?? ""
        let tz = m.7 != nil ? "UTC" : validZone(named) ? named : validZone(p["X-WR-TIMEZONE"]?.value ?? "") ? p["X-WR-TIMEZONE"]!.value : "UTC"
        guard let ms = zonedToMs(day, (m.4.flatMap { Int($0) } ?? 0) * 60 + (m.5.flatMap { Int($0) } ?? 0), tz) else { return nil }
        return (Date(timeIntervalSince1970: Double(ms) / 1000), m.4 == nil, tz)
    }
    guard let a = when("DTSTART") else { return nil }
    let b = when("DTEND")?.at ?? a.at
    return CalendarEvent(id: nonEmpty(p["UID"]?.value) ?? "ics\(index):\(p["DTSTART"]!.value)", title: text("SUMMARY"), location: text("LOCATION"), notes: text("DESCRIPTION"),
                         start: a.at, end: b, allDay: a.allDay, tz: a.tz)
}
