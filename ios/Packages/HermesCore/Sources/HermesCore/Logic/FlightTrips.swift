import Foundation

// Puts flights into trips: from leaving home to getting back, with what's in between. Nobody says where home is,
// or when they moved, so it's wherever the days between flights are spent around then.

public struct FlightTrip: Hashable, Sendable, Identifiable {
    /// An airport along the way, once each, in the order you got there.
    public struct Stop: Hashable, Sendable, Identifiable {
        public enum Part: Hashable, Sendable {
            /// Where the trip begins, or ends, or both.
            case start, end, startAndEnd
            /// Nights spent there; nil when it's not known (it's where the trip stops being one).
            case stay(nights: Int?)
            case connection
            /// You left from here, but landed somewhere else: Paris by train after flying to London.
            case onward
        }
        public var code: String
        public var part: Part
        public var id: String { code }
    }

    public var flights: [LoggedFlight]
    public var stops: [Stop]
    /// The airports it was to, rather than through.
    public var places: [String]
    /// "Tokyo & Osaka": your own name for it, the name of the trip it was booked in, or where it went.
    public var title: String
    /// The trip in Hermes that has its bookings.
    public var booked: String?
    /// The day the last one lands.
    public var end: String

    /// Its first flight's.
    public var id: String { flights[0].id }
    public var start: String { flights[0].date }
    /// SFO, NRT, KIX, SFO
    public var path: [String] {
        flights.reduce(into: []) { p, f in
            if p.last != f.from { p.append(f.from) }
            p.append(f.to)
        }
    }
}

extension FlightLog {
    /// Every trip, oldest first. `names` has your Hermes trips by id, to call theirs the same.
    public func trips(names: [String: String] = [:]) -> [FlightTrip] {
        let all = inOrder
        guard !all.isEmpty else { return [] }
        let homes = Homes(self, all)
        // First as they fall, then what you've said, so that one split makes one more trip and one join one fewer.
        var groups: [[LoggedFlight]] = [], falls: [LoggedFlight] = []
        for f in all {
            let starts = falls.isEmpty || starts(f, after: falls, homes)
            if starts { falls = [f] } else { falls.append(f) }
            if groups.isEmpty || tripStarts[f.id] ?? starts { groups.append([f]) } else { groups[groups.count - 1].append(f) }
        }
        return groups.map { trip($0, homes, names) }
    }

    // MARK: Where one ends and the next begins

    private func starts(_ f: LoggedFlight, after g: [LoggedFlight], _ homes: Homes) -> Bool {
        let last = g.last!
        let days = (epochDay(f.date) ?? 0) - homes.landed(last)
        if let a = bookedTrip(last), let b = bookedTrip(f) { return a != b }
        // Changing planes, even at home, when it's one ticket or there's hardly time to leave.
        if last.to == f.from, days <= 1 {
            if !last.code.isEmpty, last.code == f.code, last.from != f.to { return false }
            if let a = lands(last), let b = departs(f), b >= a, b - a < 5 * 3_600_000, last.from != f.to { return false }
        }
        let landed = homes.place(last.to)
        if landed == homes.home(on: homes.landed(last)) || landed == homes.place(g[0].from) { return true }
        if homes.place(f.from) == homes.home(on: epochDay(f.date) ?? 0) { return true }
        // Months in one place is living there. When some of it is missing, less is enough.
        return days > (landed == homes.place(f.from) ? 75 : 30)
    }

    private func bookedTrip(_ f: LoggedFlight) -> String? {
        guard let r = f.ref, r.hasPrefix("trip:") else { return nil }
        let parts = r.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count > 1 ? nonEmpty(String(parts[1])) : nil
    }

    // MARK: What it was

    private func trip(_ g: [LoggedFlight], _ homes: Homes, _ names: [String: String]) -> FlightTrip {
        let home = homes.home(on: epochDay(g[0].date) ?? 0)
        let first = g[0], last = g.last!
        let round = homes.place(first.from) == homes.place(last.to)
        var stops: [FlightTrip.Stop] = []
        func add(_ code: String, _ part: FlightTrip.Stop.Part) {
            guard let i = stops.firstIndex(where: { $0.code == code }) else { stops.append(.init(code: code, part: part)); return }
            switch (stops[i].part, part) {
            case (.start, .end): stops[i].part = .startAndEnd
            case (.stay(let a), .stay(let b)): stops[i].part = .stay(nights: a.flatMap { a in b.map { a + $0 } })
            case (.connection, .stay), (.onward, .stay): stops[i].part = part
            default: break
            }
        }
        add(first.from, .start)
        for (f, next) in zip(g, g.dropFirst()) {
            let nights = max(0, (epochDay(next.date) ?? 0) - homes.landed(f))
            if f.to == next.from {
                add(f.to, changing(f, next, nights) ? .connection : .stay(nights: nights))
            } else {
                add(f.to, nights == 0 ? .connection : .stay(nights: nights))
                add(next.from, .onward)
            }
        }
        let there = homes.place(last.to)
        add(last.to, round || there == home ? .end : .stay(nights: nil))

        let booked = g.lazy.compactMap { bookedTrip($0) }.first
        let to = places(g, stops, home, homes)
        let title = g.compactMap { nonEmpty(tripNames[$0.id]) }.first ?? booked.flatMap { nonEmpty(names[$0]) } ?? title(to)
        return FlightTrip(flights: g, stops: stops, places: to, title: title, booked: booked, end: addDays("1970-01-01", homes.landed(last)))
    }

    /// Whether it's only between flights: under 18 hours, or the same day when there are no times.
    private func changing(_ f: LoggedFlight, _ next: LoggedFlight, _ nights: Int) -> Bool {
        if let a = lands(f), let b = departs(next), b >= a { return b - a < 18 * 3_600_000 }
        return nights == 0
    }

    private func places(_ g: [LoggedFlight], _ stops: [FlightTrip.Stop], _ home: String, _ homes: Homes) -> [String] {
        let away = stops.filter { homes.place($0.code) != home }
        // Where nights were spent; a home of some other time doesn't name a trip it only started.
        var been = away.filter { if case .stay = $0.part { true } else { false } }.map(\.code)
        // With one leg of it known and neither end home, it was to the one farther from there.
        if been == [g.last!.to], g[0].from != been[0], homes.place(g[0].from) != home, let h = airport(home), let a = airport(g[0].from), let b = airport(been[0]),
           distanceKm(h.spot, a.spot) > distanceKm(h.spot, b.spot) { been = [a.code] }
        if been.isEmpty, let a = away.first(where: { $0.part == .start || $0.part == .startAndEnd }), homes.place(g.last!.to) == home { been = [a.code] }
        if been.isEmpty, let from = airport(g[0].from) {
            been = away.map(\.code).filter { $0 != from.code }.max { (airport($0).map { distanceKm(from.spot, $0.spot) } ?? 0) < (airport($1).map { distanceKm(from.spot, $0.spot) } ?? 0) }.map { [$0] } ?? []
        }
        return been.isEmpty ? [g.last!.to] : been
    }

    private func title(_ been: [String]) -> String {
        let cities = been.map { airport($0)?.city ?? $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if cities.count <= 3 { return joined(cities) }
        let en = Locale(identifier: "en")
        let countries = been.compactMap { airport($0)?.country }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.map { en.localizedString(forRegionCode: $0) ?? $0 }
        return countries.count <= 3 ? joined(countries) : "\(cities[0]), \(cities[1]) & \(cities.count - 2) more"
    }

    private func joined(_ s: [String]) -> String { s.count < 2 ? s.first ?? "" : s.dropLast().joined(separator: ", ") + " & " + s.last! }
}

/// Where home was, at any time.
private struct Homes {
    /// Each airport's place: Tokyo's two are one, as are San Francisco's three.
    private var places: [String: String] = [:]
    private var stays: [(place: String, from: Int, to: Int)] = []
    private var landings: [String: Int] = [:]
    private var usual = ""

    /// How far either side of a day to look.
    private static let reach = 60

    init(_ log: FlightLog, _ flights: [LoggedFlight]) {
        // Airports close together are one place, by the one you use the most.
        var uses: [String: Int] = [:]
        for f in flights {
            landings[f.id] = epochDay(f.arrDate ?? log.landingDay(f) ?? f.date) ?? 0
            uses[f.from, default: 0] += 1; uses[f.to, default: 0] += 1
        }
        var known: [(code: String, spot: Spot)] = []
        for (code, _) in uses.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) {
            guard let spot = log.airport(code)?.spot else { places[code] = code; continue }
            if let near = known.first(where: { distanceKm($0.spot, spot) <= 100 }) { places[code] = near.code } else {
                places[code] = code
                known.append((code, spot))
            }
        }

        // Days in each place before, between and after the flights.
        func day(_ f: LoggedFlight) -> Int { epochDay(f.date) ?? 0 }
        let first = flights[0], last = flights.last!
        // A day more to begin with, so that where the log starts wins a draw.
        stays.append((place(first.from), day(first) - Self.reach - 1, day(first)))
        var unknown: [(from: Int, to: Int)] = []
        for (f, next) in zip(flights, flights.dropFirst()) {
            let a = landings[f.id]!, b = max(a, day(next))
            if place(f.to) == place(next.from) { stays.append((place(f.to), a, b)) } else {
                // Some of it is missing: a while in each, and the rest nobody knows.
                let some = min(15, (b - a) / 2)
                stays.append((place(f.to), a, a + some)); stays.append((place(next.from), b - some, b))
                if b - a > 2 * some { unknown.append((a + some, b - some)) }
            }
        }
        stays.append((place(last.to), landings[last.id]!, landings[last.id]! + Self.reach))
        var total: [String: Int] = [:]
        for s in stays { total[s.place, default: 0] += s.to - s.from }
        usual = total.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
        // Most likely that was at home.
        stays += unknown.map { (usual, $0.from, $0.to) }
    }

    func place(_ code: String) -> String { places[code] ?? code }
    func landed(_ f: LoggedFlight) -> Int { landings[f.id] ?? epochDay(f.date) ?? 0 }

    /// Where the days around then were spent, leaning towards where they mostly are.
    func home(on day: Int) -> String {
        var sum: [String: Double] = [:]
        for s in stays where s.to >= day - Self.reach && s.from <= day + Self.reach {
            let n = min(s.to, day + Self.reach) - max(s.from, day - Self.reach)
            sum[s.place, default: 0] += Double(n) * (s.place == usual ? 1.25 : 1)
        }
        return sum.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? usual
    }
}
