import Foundation

// Everything the flight log adds up to: for all time, or for one year.

/// How many times something was flown, and how far.
public struct Tally: Hashable, Sendable, Identifiable {
    public var name: String
    public var flights: Int
    public var km: Double
    public var id: String { name }
}

public struct AirportVisits: Hashable, Sendable, Identifiable {
    public var airport: Airport
    /// Flights in and out.
    public var departures: Int
    public var arrivals: Int
    public var first: String
    public var last: String
    public var flights: Int { departures + arrivals }
    public var id: String { airport.code }

    public init(airport: Airport, departures: Int = 0, arrivals: Int = 0, first: String, last: String) {
        self.airport = airport; self.departures = departures; self.arrivals = arrivals; self.first = first; self.last = last
    }
}

public struct RouteFlown: Hashable, Sendable, Identifiable {
    public var route: Route
    public var flights: Int
    public var km: Double
    public var id: Route { route }
}

public struct CountryVisits: Hashable, Sendable, Identifiable {
    /// "JP"
    public var code: String
    public var airports: [String]
    /// Flights landing there.
    public var arrivals: Int
    /// The first time you landed there (or left from there), and through which airport.
    public var first: String
    public var firstAirport: String
    public var id: String { code }
}

/// Part of a chart: a year, a month or a weekday.
public struct Bar: Hashable, Sendable, Identifiable {
    public var label: String
    public var flights: Int
    public var km: Double
    public var minutes: Int
    public var id: String { label }
}

public enum SeatPlace: String, Sendable, CaseIterable, Hashable {
    case window, middle, aisle
    public var label: String { rawValue.capitalized }
}

/// Window, middle or aisle, when the letter says: only the outside seats and the plain three-by-three are sure.
public func seatPlace(_ seat: String) -> SeatPlace? {
    guard let m = seat.uppercased().wholeMatch(of: /\s*0*\d{1,3}\s*([A-L])\s*/) else { return nil }
    switch m.1 {
    case "A", "F", "K", "L": return .window
    case "B", "E", "J": return .middle
    case "C", "D", "G", "H": return .aisle
    default: return nil
    }
}

public struct FlightStats: Sendable {
    /// Flown, oldest first.
    public var flights: [LoggedFlight] = []
    public var km = 0.0
    public var minutes = 0
    /// Most flown first.
    public var airports: [AirportVisits] = []
    public var routes: [RouteFlown] = []
    public var countries: [CountryVisits] = []
    public var continents: [String] = []
    public var airlines: [Tally] = []
    public var aircraft: [Tally] = []
    /// Planes flown more than once, by registration.
    public var samePlane: [Tally] = []
    public var seats: [Tally] = []
    public var seatPlaces: [(SeatPlace, Int)] = []
    public var cabins: [(Cabin, Int)] = []
    public var reasons: [(FlightReason, Int)] = []
    public var longest: LoggedFlight?
    public var shortest: LoggedFlight?
    public var domestic = 0
    public var international = 0
    /// Under 3 hours, 3 to 6, and longer.
    public var short = 0, medium = 0, long = 0
    public var overnight = 0
    public var byYear: [Bar] = []
    public var byMonth: [Bar] = []
    public var byWeekday: [Bar] = []
    /// The airport you leave from and come back to most.
    public var home: Airport?
    public var north: Airport?, south: Airport?, east: Airport?, west: Airport?
    public var farthestFromHome: (airport: Airport, km: Double)?
    public var busiestDay: (day: String, flights: Int)?

    public var count: Int { flights.count }
    public var timesAround: Double { km / earthRoundKm }
    public var toTheMoon: Double { km / moonKm }

    public init() {}
}

public func continent(of country: String) -> String {
    guard let id = Locale.Region(country).continent?.identifier else { return "" }
    // Unicode has one America; people count two.
    let southern: Set<String> = ["AR", "BO", "BR", "CL", "CO", "EC", "FK", "GF", "GY", "PE", "PY", "SR", "UY", "VE"]
    switch id {
    case "002": return "Africa"
    case "019": return southern.contains(country) ? "South America" : "North America"
    case "142": return "Asia"
    case "150": return "Europe"
    case "009": return "Oceania"
    default: return country == "AQ" ? "Antarctica" : ""
    }
}

extension FlightLog {
    /// The years with a flight in them, newest first.
    public func years(now: Date = Date()) -> [Int] {
        Set(flights.filter { flown($0, now: now) }.compactMap { Int($0.date.prefix(4)) }).sorted(by: >)
    }

    public func stats(year: Int? = nil, now: Date = Date()) -> FlightStats {
        let all = inOrder.filter { f in flown(f, now: now) && airport(f.from) != nil && airport(f.to) != nil }
        return summary(year.map { y in all.filter { $0.date.hasPrefix("\(y)-") } } ?? all, home: homeAirport(all))
    }

    /// What only these add up to: one airline's, say.
    public func stats(of some: [LoggedFlight]) -> FlightStats {
        summary(some.filter { airport($0.from) != nil && airport($0.to) != nil }.sorted { $0.date < $1.date }, home: nil)
    }

    /// Where you live, as far as flying goes: what the most trips start from, not the hub you change at.
    func homeAirport(_ inOrder: [LoggedFlight]) -> Airport? {
        var starts: [String: Int] = [:]
        var before: LoggedFlight?
        for f in inOrder {
            // Leaving within a day of landing there is changing planes.
            let changing = before.map { b in b.to == f.from && (epochDay(f.date) ?? 0) - (epochDay(b.arrDate ?? b.date) ?? 0) <= 1 && b.from != f.to } ?? false
            starts[f.from, default: 0] += changing ? 0 : 2
            starts[f.to, default: 0] += 1
            before = f
        }
        return starts.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { airport($0.key) }
    }

    func summary(_ flights: [LoggedFlight], home: Airport?) -> FlightStats {
        var s = FlightStats()
        s.flights = flights
        s.home = home
        guard !flights.isEmpty else { return s }

        var visits: [String: AirportVisits] = [:], routes: [Route: RouteFlown] = [:], countries: [String: CountryVisits] = [:]
        var airlines: [String: Tally] = [:], aircraft: [String: Tally] = [:], tails: [String: Tally] = [:], seats: [String: Tally] = [:]
        var places: [SeatPlace: Int] = [:], cabins: [Cabin: Int] = [:], reasons: [FlightReason: Int] = [:], days: [String: Int] = [:]
        var years: [Int: Bar] = [:]
        var months = (1...12).map { Bar(label: String($0), flights: 0, km: 0, minutes: 0) }
        var weekdays = (0...6).map { Bar(label: String($0), flights: 0, km: 0, minutes: 0) }

        func tally(_ into: inout [String: Tally], _ name: String, _ km: Double) {
            let name = name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return }
            into[name, default: Tally(name: name, flights: 0, km: 0)].flights += 1
            into[name]!.km += km
        }
        func visit(_ a: Airport, _ day: String, arriving: Bool) {
            var v = visits[a.code] ?? AirportVisits(airport: a, departures: 0, arrivals: 0, first: day, last: day)
            if arriving { v.arrivals += 1 } else { v.departures += 1 }
            v.first = min(v.first, day); v.last = max(v.last, day)
            visits[a.code] = v
            guard !a.country.isEmpty else { return }
            var c = countries[a.country] ?? CountryVisits(code: a.country, airports: [], arrivals: 0, first: day, firstAirport: a.code)
            if !c.airports.contains(a.code) { c.airports.append(a.code) }
            if arriving { c.arrivals += 1 }
            countries[a.country] = c
        }

        for f in flights {
            guard let a = airport(f.from), let b = airport(f.to) else { continue }
            let km = km(f), min = minutes(f)
            s.km += km
            s.minutes += min
            visit(a, f.date, arriving: false)
            visit(b, f.arrDate ?? f.date, arriving: true)
            routes[f.route, default: RouteFlown(route: f.route, flights: 0, km: km)].flights += 1
            tally(&airlines, f.airlineName, km)
            tally(&aircraft, f.aircraft, km)
            tally(&tails, f.tail.uppercased(), km)
            tally(&seats, f.seat.uppercased(), km)
            if let p = seatPlace(f.seat) { places[p, default: 0] += 1 }
            if let c = f.cabin { cabins[c, default: 0] += 1 }
            if let r = f.reason { reasons[r, default: 0] += 1 }
            if a.country == b.country { s.domestic += 1 } else { s.international += 1 }
            if min < 180 { s.short += 1 } else if min <= 360 { s.medium += 1 } else { s.long += 1 }
            // Leaves in the evening, lands in the morning; if when it lands isn't known, it's worked out.
            if let d = f.depMin, d >= 19 * 60 || d < 3 * 60, min > 150,
               let l = f.arrMin ?? departs(f).map({ msToZoned($0 + min * 60_000, b.tz).min }), l < 12 * 60, l > 3 * 60 { s.overnight += 1 }
            days[f.date, default: 0] += 1
            if let d = epochDay(f.date) {
                let c = civilFromDays(d)
                var y = years[c.y] ?? Bar(label: String(c.y), flights: 0, km: 0, minutes: 0)
                y.flights += 1; y.km += km; y.minutes += min
                years[c.y] = y
                months[c.m - 1].flights += 1; months[c.m - 1].km += km; months[c.m - 1].minutes += min
                let w = weekdayOf(d)
                weekdays[w].flights += 1; weekdays[w].km += km; weekdays[w].minutes += min
            }
        }

        func top(_ t: [String: Tally]) -> [Tally] { t.values.sorted { ($0.flights, $0.km, $1.name) > ($1.flights, $1.km, $0.name) } }
        s.airports = visits.values.sorted { ($0.flights, $0.last, $1.airport.code) > ($1.flights, $1.last, $0.airport.code) }
        s.routes = routes.values.sorted { ($0.flights, $0.km, $1.route.id) > ($1.flights, $1.km, $0.route.id) }
        s.countries = countries.values.sorted { ($0.first, $0.code) < ($1.first, $1.code) }
        s.continents = Set(countries.keys.map(continent)).subtracting([""]).sorted()
        s.airlines = top(airlines)
        s.aircraft = top(aircraft)
        s.samePlane = top(tails).filter { $0.flights > 1 }
        s.seats = top(seats)
        s.seatPlaces = SeatPlace.allCases.compactMap { p in places[p].map { (p, $0) } }
        s.cabins = Cabin.allCases.compactMap { c in cabins[c].map { (c, $0) } }
        s.reasons = FlightReason.allCases.compactMap { r in reasons[r].map { (r, $0) } }
        s.longest = flights.max { km($0) < km($1) }
        s.shortest = flights.min { km($0) < km($1) }
        if let a = years.keys.min(), let b = years.keys.max() {
            s.byYear = (a...b).map { years[$0] ?? Bar(label: String($0), flights: 0, km: 0, minutes: 0) }
        }
        s.byMonth = months
        s.byWeekday = weekdays
        let been = visits.values.map(\.airport)
        s.north = been.max { $0.lat < $1.lat }
        s.south = been.min { $0.lat < $1.lat }
        s.east = been.max { $0.lon < $1.lon }
        s.west = been.min { $0.lon < $1.lon }
        if let home {
            s.farthestFromHome = been.map { ($0, distanceKm(home.spot, $0.spot)) }.max { $0.1 < $1.1 }.flatMap { $0.1 > 1 ? $0 : nil }
        }
        s.busiestDay = days.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { $0.value > 1 ? ($0.key, $0.value) : nil }
        return s
    }

    /// Airports you'd never been to before that year.
    public func newAirports(in year: Int, now: Date = Date()) -> [Airport] {
        stats(now: now).airports.filter { $0.first.hasPrefix("\(year)-") }.map(\.airport)
    }
}

// MARK: - Milestones

/// Something the log has earned, with the flight that did it.
public struct Milestone: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var symbol: String
    public var day: String
}

extension FlightLog {
    /// In the order they were earned.
    public func milestones(now: Date = Date()) -> [Milestone] {
        let flights = stats(now: now).flights
        var out: [Milestone] = []
        var seen: Set<String> = []
        func earn(_ id: String, _ title: String, _ detail: String, _ symbol: String, _ f: LoggedFlight) {
            if seen.insert(id).inserted { out.append(Milestone(id: id, title: title, detail: detail, symbol: symbol, day: f.date)) }
        }
        var km = 0.0, count = 0, today = 0, day = ""
        var airports: Set<String> = [], countries: Set<String> = [], continents: Set<String> = [], tails: Set<String> = []
        for f in flights {
            guard let a = airport(f.from), let b = airport(f.to) else { continue }
            let way = "\(f.from) to \(f.to)", d = distanceKm(a.spot, b.spot)
            count += 1
            km += d
            today = f.date == day ? today + 1 : 1
            day = f.date
            if count == 1 { earn("first", "First flight", way, "airplane.departure", f) }
            for n in [10, 25, 50, 100, 200, 300, 500, 1000] where count == n { earn("flights\(n)", "\(n) flights", way, "airplane", f) }
            airports.formUnion([a.code, b.code])
            for n in [10, 25, 50, 100, 150, 200] where airports.count >= n { earn("airports\(n)", "\(n) airports", "\(b.city) made it \(n)", "mappin.and.ellipse", f) }
            for c in [a.country, b.country] where !c.isEmpty { countries.insert(c) }
            for n in [5, 10, 25, 50, 75, 100] where countries.count >= n { earn("countries\(n)", "\(n) countries", way, "flag", f) }
            for c in [continent(of: a.country), continent(of: b.country)] where !c.isEmpty { continents.insert(c) }
            for n in [3, 4, 5, 6, 7] where continents.count >= n { earn("continents\(n)", "\(n) continents", way, "globe", f) }
            for n in [1, 2, 3, 5, 10, 25] where km >= earthRoundKm * Double(n) {
                earn("around\(n)", n == 1 ? "Once around the world" : "\(n) times around", "By distance", "globe.americas", f)
            }
            if km >= moonKm { earn("moon", "To the moon", "384,400 km in all", "moon.stars", f) }
            if km >= moonKm * 2 { earn("moonback", "And back again", "Moon and back", "moon.stars.fill", f) }
            if crossesEquator(a.spot, b.spot) { earn("equator", "Crossed the equator", way, "circle.bottomhalf.filled", f) }
            if crossesDateLine(a.spot, b.spot) { earn("dateline", "Crossed the date line", way, "calendar", f) }
            if overTheArctic(a.spot, b.spot) { earn("arctic", "Over the Arctic", way, "snowflake", f) }
            if d >= 12_000 { earn("ultra", "Ultra long haul", way, "hourglass", f) }
            if d > 0, d < 200 { earn("hop", "Blink and you miss it", way, "hare", f) }
            if today >= 3 { earn("three", "Three in a day", way, "square.stack.3d.up", f) }
            if f.aircraft.contains(/A380|747/) { earn("double", "Two decks", f.aircraft, "building.2", f) }
            if f.cabin == .first { earn("first class", "First class", way, "star", f) }
            let tail = f.tail.uppercased()
            if !tail.isEmpty, !tails.insert(tail).inserted { earn("again", "We meet again", "\(tail), twice", "arrow.triangle.2.circlepath", f) }
        }
        return out
    }
}

/// Shares of a whole in whole percent that add up to 100: the ones that lost most to rounding get a point back.
public func percentages(_ parts: [Int]) -> [Int] {
    let total = parts.reduce(0, +)
    guard total > 0 else { return parts.map { _ in 0 } }
    var out = parts.map { $0 * 100 / total }
    let lost = parts.indices.sorted { (parts[$0] * 100 % total, parts[$0]) > (parts[$1] * 100 % total, parts[$1]) }
    for i in lost.prefix(100 - out.reduce(0, +)) { out[i] += 1 }
    return out
}
