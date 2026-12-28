import Foundation

// The flights you've been on, wherever they came from: typed in, your trips, a calendar, emails or
// another app's file. One log for the whole app, not part of any trip.

public enum Cabin: String, Codable, Sendable, CaseIterable {
    case economy, premium, business, first

    public var label: String {
        switch self {
        case .economy: "Economy"
        case .premium: "Premium economy"
        case .business: "Business"
        case .first: "First"
        }
    }
}

public enum FlightReason: String, Codable, Sendable, CaseIterable {
    case leisure, business, crew, other

    public var label: String {
        switch self {
        case .leisure: "Leisure"
        case .business: "Work"
        case .crew: "Crew"
        case .other: "Other"
        }
    }
}

public enum FlightSource: String, Codable, Sendable {
    case manual, trip, calendar, email, file
    /// Noticed from where the phone was.
    case phone
}

public struct LoggedFlight: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Airport codes, "SFO".
    public var from: String
    public var to: String
    /// The day it left, by the clock there.
    public var date: String
    public var depMin: Int?
    /// By the clock where it lands.
    public var arrDate: String?
    public var arrMin: Int?
    /// "NH 7"; empty if you don't have it.
    public var number: String
    /// "ANA": the airline's name, for a flight with no number.
    public var airline: String
    /// "Boeing 777-300ER"
    public var aircraft: String
    /// The plane itself, "JA795A".
    public var tail: String
    public var seat: String
    public var cabin: Cabin?
    public var reason: FlightReason?
    public var code: String
    public var note: String
    public var source: FlightSource
    /// What it was read from (a trip's booking, a calendar event), so it's added once.
    public var ref: String?

    public init(id: String? = nil, from: String, to: String, date: String, depMin: Int? = nil, arrDate: String? = nil, arrMin: Int? = nil,
                number: String = "", airline: String = "", aircraft: String = "", tail: String = "", seat: String = "",
                cabin: Cabin? = nil, reason: FlightReason? = nil, code: String = "", note: String = "",
                source: FlightSource = .manual, ref: String? = nil) {
        self.id = id ?? flightID(); self.from = from; self.to = to; self.date = date; self.depMin = depMin; self.arrDate = arrDate; self.arrMin = arrMin
        self.number = number; self.airline = airline; self.aircraft = aircraft; self.tail = tail; self.seat = seat
        self.cabin = cabin; self.reason = reason; self.code = code; self.note = note; self.source = source; self.ref = ref
    }

    /// The airline by its name: from the number if it has one, or as you typed it.
    public var airlineName: String {
        HermesCore.airline(of: number) ?? HermesCore.airlineName(code: airline) ?? airline
    }

    /// The same way round for there and back.
    public var route: Route { Route(from, to) }
}

func flightID() -> String { "f" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12) }

extension LoggedFlight {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        if id.isEmpty { id = flightID() }
        from = c.value(.from, "")
        to = c.value(.to, "")
        date = c.value(.date, "")
        depMin = try? c.decodeIfPresent(Int.self, forKey: .depMin)
        arrDate = try? c.decodeIfPresent(String.self, forKey: .arrDate)
        arrMin = try? c.decodeIfPresent(Int.self, forKey: .arrMin)
        number = c.value(.number, "")
        airline = c.value(.airline, "")
        aircraft = c.value(.aircraft, "")
        tail = c.value(.tail, "")
        seat = c.value(.seat, "")
        cabin = try? c.decodeIfPresent(Cabin.self, forKey: .cabin)
        reason = try? c.decodeIfPresent(FlightReason.self, forKey: .reason)
        code = c.value(.code, "")
        note = c.value(.note, "")
        source = c.value(.source, .manual)
        ref = try? c.decodeIfPresent(String.self, forKey: .ref)
    }
}

/// Two airports, in either direction.
public struct Route: Hashable, Sendable, Identifiable {
    public var a: String
    public var b: String
    public var id: String { "\(a)-\(b)" }
    public init(_ x: String, _ y: String) { a = min(x, y); b = max(x, y) }
}

public struct FlightLog: Codable, Hashable, Sendable {
    public var flights: [LoggedFlight] = []
    /// Airports you've flown to that the app doesn't know by itself.
    public var airports: [String: Airport] = [:]
    /// What you've deleted or turned down, by `ref`, so an import doesn't bring it back.
    public var dismissed: Set<String> = []
    /// Where you've said a trip starts (true) or goes on (false), by flight. The rest is worked out.
    public var tripStarts: [String: Bool] = [:]
    /// Your own names for trips, by one of their flights.
    public var tripNames: [String: String] = [:]
    /// What the calendar last said about the flights it's followed for, by `ref`.
    public var said: [String: CalendarSaid] = [:]
    /// Flights the phone noticed that you haven't looked at yet, and whether it was sure.
    public var noticed: [String: Bool] = [:]

    public init(flights: [LoggedFlight] = [], airports: [String: Airport] = [:], dismissed: Set<String> = []) {
        self.flights = flights; self.airports = airports; self.dismissed = dismissed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        flights = c.value(.flights, [])
        airports = c.value(.airports, [:])
        dismissed = c.value(.dismissed, [])
        tripStarts = c.value(.tripStarts, [:])
        tripNames = c.value(.tripNames, [:])
        said = c.value(.said, [:])
        noticed = c.value(.noticed, [:])
    }

    public func airport(_ code: String) -> Airport? { HermesCore.airport(code: code) ?? airports[code] }

    // MARK: One flight

    public func km(_ f: LoggedFlight) -> Double {
        guard let a = airport(f.from), let b = airport(f.to) else { return 0 }
        return distanceKm(a.spot, b.spot)
    }

    /// When it left and landed, in milliseconds since 1970; nil without a time.
    public func departs(_ f: LoggedFlight) -> Int? {
        guard let min = f.depMin, let a = airport(f.from) else { return nil }
        return zonedToMs(f.date, min, a.tz)
    }

    public func lands(_ f: LoggedFlight) -> Int? {
        guard let min = f.arrMin, let b = airport(f.to) else { return nil }
        if let day = f.arrDate { return zonedToMs(day, min, b.tz) }
        guard let left = departs(f) else { return nil }
        return (-1...2).lazy.compactMap { zonedToMs(addDays(f.date, $0), min, b.tz) }.first { $0 > left }
    }

    /// Gate to gate: from its times when they make sense for the distance, or what's usual for it.
    public func minutes(_ f: LoggedFlight) -> Int {
        let usual = usualMinutes(km: km(f))
        if let a = departs(f), let b = lands(f) {
            let m = (b - a) / 60_000
            if m > 10, Double(m) > Double(usual) * 0.55, Double(m) < Double(usual) * 2 + 60 { return m }
        }
        return usual
    }

    /// Already in the air or done. With no time, from the day after (or the evening of) the day it left.
    public func flown(_ f: LoggedFlight, now: Date = Date()) -> Bool {
        let ms = Int(now.timeIntervalSince1970 * 1000)
        if let left = departs(f) { return left <= ms }
        if f.ref?.hasPrefix("phone:") == true { return true } // it was seen to land
        return f.date < msToZoned(ms, airport(f.from)?.tz ?? "UTC").date
    }

    /// For putting flights in order: two on one day without times stay as they connect.
    func order(_ f: LoggedFlight) -> Int { (epochDay(f.date) ?? 0) * 1440 + (f.depMin ?? 720) }

    /// Oldest first.
    public var inOrder: [LoggedFlight] {
        let keyed = flights.enumerated().map { (key: order($0.element), i: $0.offset) }.sorted { ($0.key, $0.i) < ($1.key, $1.i) }
        let sorted = keyed.map { flights[$0.i] }
        // Flights with no times on one day: put the one that leaves where the last one landed first.
        var out: [LoggedFlight] = []
        var rest = sorted[...]
        while let day = rest.first?.date {
            var today: [LoggedFlight] = Array(rest.prefix { $0.date == day })
            rest = rest.dropFirst(today.count)
            if today.count > 1, today.contains(where: { $0.depMin == nil }) {
                var at = out.last?.to
                while !today.isEmpty {
                    let landings = Set(today.map(\.to))
                    let next = today.firstIndex { $0.from == at }
                    let i = next ?? today.firstIndex { !landings.contains($0.from) } ?? 0
                    at = today[i].to
                    out.append(today.remove(at: i))
                }
            } else {
                out += today
            }
        }
        return out
    }
}

// MARK: - The same flight twice

/// Whether two records are the same flight: the same number that day, or the same way at about the same
/// time. A calendar in another time zone can put a flight on the day next to its own.
public func sameFlight(_ a: LoggedFlight, _ b: LoggedFlight) -> Bool {
    guard let x = epochDay(a.date), let y = epochDay(b.date), abs(x - y) <= 1 else { return false }
    if (a.source == .phone) != (b.source == .phone) {
        // Going by where the phone was, it may be another of the city's airports, or past midnight by the time it left.
        guard nearby(a.from, b.from), nearby(a.to, b.to) else { return false }
        if x == y { return true }
        let (known, late) = a.source == .phone ? (b, x > y) : (a, y > x)
        return known.depMin.map { late ? $0 >= 18 * 60 : $0 < 6 * 60 } ?? false
    }
    let numbered = !a.number.isEmpty && !b.number.isEmpty
    let sameWay = a.from == b.from && a.to == b.to
    if x == y {
        if sameWay {
            // The shuttle can be flown twice in a day; one airline's flight and its partner's number for it can't.
            guard let s = a.depMin, let t = b.depMin else { return !numbered || a.number == b.number || a.depMin == nil && b.depMin == nil }
            return abs(s - t) <= 90
        }
        return numbered && a.number == b.number && (a.from == b.from || a.to == b.to)
    }
    return sameWay && numbered && a.number == b.number && (a.depMin == nil || b.depMin == nil || a.source != b.source && abs(abs((x * 1440 + a.depMin!) - (y * 1440 + b.depMin!))) <= 14 * 60)
}

/// One record out of two: what's there stays, and what's blank is filled in.
public func filled(_ f: LoggedFlight, from g: LoggedFlight) -> LoggedFlight {
    var out = f
    if f.source == .phone && g.source != .phone {
        // A ticket or a calendar knows better.
        (out.from, out.to, out.date, out.source, out.ref) = (g.from, g.to, g.date, g.source, g.ref ?? f.ref)
    }
    if out.depMin == nil && out.date == g.date {
        out.depMin = g.depMin
        if out.arrMin == nil { out.arrMin = g.arrMin; out.arrDate = g.arrDate }
    } else if out.arrMin == nil && out.date == g.date {
        out.arrMin = g.arrMin; out.arrDate = g.arrDate
    }
    if out.number.isEmpty { out.number = g.number }
    if out.airline.isEmpty { out.airline = g.airline }
    if out.aircraft.isEmpty { out.aircraft = g.aircraft }
    if out.tail.isEmpty { out.tail = g.tail }
    if out.seat.isEmpty { out.seat = g.seat }
    if out.cabin == nil { out.cabin = g.cabin }
    if out.reason == nil { out.reason = g.reason }
    if out.code.isEmpty { out.code = g.code }
    if out.note.isEmpty { out.note = g.note }
    return out
}

/// What an import found, against what's in the log.
public struct FoundFlight: Identifiable, Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case new
        /// It's in the log already, and this adds something to it.
        case adds(String)
        case known
    }

    public var flight: LoggedFlight
    public var state: State = .new
    /// Something to look at before adding it ("Tokyo has two airports").
    public var doubt: String?
    /// Where it was found: an event's or an email's title.
    public var origin: String
    /// The calendar it's in.
    public var calendar: String?
    /// From the app's own backup: what you'd said about the trip that starts here.
    var tripStart: Bool?
    var tripName: String?
    public var id: String { flight.id }

    public init(flight: LoggedFlight, state: State = .new, doubt: String? = nil, origin: String = "") {
        self.flight = flight; self.state = state; self.doubt = doubt; self.origin = origin
    }
}

extension FlightLog {
    /// One entry per flight, marked with what adding it would do. Newest first.
    public func compare(_ found: [FoundFlight]) -> [FoundFlight] {
        var out: [FoundFlight] = []
        var byDay: [String: [Int]] = [:]
        for f in found {
            let days = (-1...1).map { addDays(f.flight.date, $0) }
            if let i = days.lazy.flatMap({ byDay[$0] ?? [] }).first(where: { sameFlight(out[$0].flight, f.flight) }) {
                // The surer of the two leads.
                if out[i].doubt != nil && f.doubt == nil {
                    var g = f
                    g.flight = filled(f.flight, from: out[i].flight)
                    g.flight.id = out[i].flight.id
                    out[i] = g
                } else {
                    out[i].flight = filled(out[i].flight, from: f.flight)
                }
            } else {
                byDay[f.flight.date, default: []].append(out.count)
                out.append(f)
            }
        }
        for i in out.indices {
            guard let mine = flights.first(where: { sameFlight($0, out[i].flight) }) else {
                if let r = out[i].flight.ref, dismissed.contains(r) { out[i].doubt = "You took this one out before" }
                continue
            }
            out[i].state = filled(mine, from: out[i].flight) == mine ? .known : .adds(mine.id)
            out[i].doubt = nil
        }
        return out.sorted { (order($0.flight), $0.id) > (order($1.flight), $1.id) }
    }

    public mutating func add(_ found: [FoundFlight]) {
        for f in found {
            switch f.state {
            case .new:
                flights.append(f.flight)
                tripStarts[f.id] = f.tripStart
                tripNames[f.id] = f.tripName
            case .adds(let id):
                if let i = flights.firstIndex(where: { $0.id == id }) { flights[i] = filled(flights[i], from: f.flight) }
                noticed[id] = nil
            case .known: break
            }
        }
    }

    /// Takes flights out, and remembers not to bring them back.
    public mutating func remove(_ ids: Set<String>) {
        for f in flights where ids.contains(f.id) { if let r = f.ref { dismissed.insert(r); said[r] = nil } }
        drop(ids)
    }

    /// Takes flights out. What you've said about a trip stays with the flights it still has.
    mutating func drop(_ ids: Set<String>) {
        let trips = tripNames.isEmpty && tripStarts.isEmpty ? [] : trips()
        for t in trips {
            guard let first = t.flights.first(where: { !ids.contains($0.id) }) else { continue }
            if let name = t.flights.compactMap({ tripNames[$0.id] }).first { tripNames[first.id] = name }
            if first.id != t.id, let s = tripStarts[t.id] { tripStarts[first.id] = s }
        }
        for id in ids { tripNames[id] = nil; tripStarts[id] = nil; noticed[id] = nil }
        flights.removeAll { ids.contains($0.id) }
    }

    /// Flights from your trips: added, kept up to date with the trip, and taken out when it's deleted
    /// from the trip before you've flown it. What you've filled in here (a seat, the plane) stays.
    public mutating func follow(trips: [(state: TripState, me: String)], now: Date = Date()) {
        var seen: Set<String> = []
        for (state, me) in trips {
            for b in state.bookings.values where b.type == .flight && isMine(b, viewer: me) {
                for f in loggedFlights(b, trip: state.trip.id) {
                    let ref = f.ref!
                    seen.insert(ref)
                    if dismissed.contains(ref) { continue }
                    if let i = flights.firstIndex(where: { $0.ref == ref }) {
                        var g = filled(f, from: flights[i])
                        g.id = flights[i].id
                        // The trip has no place for these, so they're yours to change.
                        g.seat = nonEmpty(flights[i].seat) ?? g.seat
                        g.note = flights[i].note
                        if flights[i] != g { flights[i] = g }
                    } else if let i = flights.firstIndex(where: { sameFlight($0, f) }) {
                        let g = filled(flights[i], from: f)
                        if flights[i].source == .phone { noticed[flights[i].id] = nil }
                        if flights[i] != g { flights[i] = g }
                    } else {
                        flights.append(f)
                    }
                }
            }
        }
        let gone = Set(flights.filter { f in f.source == .trip && !seen.contains(f.ref ?? "") && !flown(f, now: now) }.map(\.id))
        if !gone.isEmpty { drop(gone) }
    }
}

/// A trip's flight booking as log entries, one a leg. Legs with an airport the app can't place are left out.
public func loggedFlights(_ b: Booking, trip: String) -> [LoggedFlight] {
    // The one seat a booking keeps is for its one flight.
    let seat = (b.segments?.count ?? 1) <= 1 ? b.details?.first { ["seat", "seats"].contains($0.key.lowercased()) }?.value : nil
    return journeyLegs(b).enumerated().compactMap { i, s in
        guard let a = airport(named: s.from.name), let z = airport(named: s.to.name), a != z, !s.from.date.isEmpty else { return nil }
        let number = tidyFlightNumber(s.number)
        return LoggedFlight(from: a.code, to: z.code, date: s.from.date, depMin: s.from.min, arrDate: s.to.min == nil ? nil : nonEmpty(s.to.date), arrMin: s.to.min,
                            number: number, airline: airline(of: number) == nil ? b.provider : "",
                            seat: seat ?? "", code: b.confirmation,
                            source: .trip, ref: "trip:\(trip):\(b.id):\(i)")
    }
}
