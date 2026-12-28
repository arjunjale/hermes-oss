import SwiftUI
import MapKit
import HermesCore
import HermesSync

/// Somewhere to go in the flights panel. The globe follows: it shows what the page is about.
enum FlightPage: Hashable {
    case flight(String)
    case airport(String)
    case route(Route)
    case airline(String)
    case aircraft(String)
    /// One plane, by its registration.
    case plane(String)
    case country(String)
    case seat(String)
    /// A trip, by one of its flights.
    case trip(String)
    /// A longer list than the passport has room for.
    case all(Ranking)

    enum Ranking: String, Hashable {
        case airports, routes, airlines, aircraft, planes, seats, countries, milestones
    }
}

enum FlightTab: String, CaseIterable, Identifiable {
    case flights, airports, passport
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum GlobeStyle: String, CaseIterable, Identifiable {
    case satellite, named, flat
    var id: String { rawValue }
    var label: String {
        switch self {
        case .satellite: "Globe"
        case .named: "Globe with names"
        case .flat: "Flat map"
        }
    }
    var symbol: String {
        switch self {
        case .satellite: "globe.americas.fill"
        case .named: "textformat.abc"
        case .flat: "map"
        }
    }
}

enum PanelStop: Int, CaseIterable { case low, half, full }

/// What the flights screen is showing, shared by the globe and the panel.
@Observable
final class FlightsUI {
    /// Nil for all time.
    var year: Int?
    var tab: FlightTab = .flights
    var path: [FlightPage] = []
    var panel: PanelStop = .half
    var search = ""
    var replay: Replay?
    var sheet: FlightSheet?
    /// Trips being asked about: a new name, or whether to delete it.
    var renaming: FlightTrip?
    var newName = ""
    var deleting: FlightTrip?

    var page: FlightPage? { path.last }

    func rename(_ trip: FlightTrip) {
        newName = trip.title
        renaming = trip
    }

    /// Opens a page about something touched on the globe, in place of the last one touched.
    func show(_ page: FlightPage) {
        guard path.last != page else { return }
        path = path.isEmpty ? [page] : path.dropLast() + [page]
        if panel == .low { panel = .half }
    }
}

extension FlightLog {
    /// The flights a page is about.
    func flights(on page: FlightPage) -> [LoggedFlight] {
        switch page {
        case .flight(let id): flights.filter { $0.id == id }
        case .airport(let c): flights.filter { $0.from == c || $0.to == c }
        case .route(let r): flights.filter { $0.route == r }
        case .airline(let n): flights.filter { $0.airlineName == n }
        case .aircraft(let n): flights.filter { $0.aircraft == n }
        case .plane(let t): flights.filter { $0.tail.uppercased() == t }
        case .seat(let s): flights.filter { $0.seat.uppercased() == s }
        case .country(let c): flights.filter { airport($0.from)?.country == c || airport($0.to)?.country == c }
        case .trip(let id): trips().first { $0.flights.contains { $0.id == id } }?.flights ?? []
        case .all: []
        }
    }
}

// MARK: - What the globe draws

struct GlobeScene: Equatable {
    struct Line: Equatable {
        var route: Route
        var a: Spot
        var b: Spot
        var flights: Int
        /// Booked, not flown yet.
        var ahead: Bool
        var lit: Bool
    }

    struct Dot: Equatable {
        var code: String
        var spot: Spot
        var visits: Int
        var lit: Bool
    }

    var lines: [Line] = []
    var dots: [Dot] = []
    /// Only some of it is lit: the rest dims.
    var focused = false
    /// The one flight on show gets a plane.
    var plane: (from: Spot, to: Spot)?

    static func == (a: GlobeScene, b: GlobeScene) -> Bool {
        a.lines == b.lines && a.dots == b.dots && a.focused == b.focused && a.plane?.from == b.plane?.from && a.plane?.to == b.plane?.to
    }

    init() {}

    /// `about` is the flights the page is about.
    init(log: FlightLog, year: Int?, page: FlightPage?, about: [LoggedFlight], now: Date = Date()) {
        let shown = log.flights.filter { f in year == nil || f.date.hasPrefix("\(year!)-") }
        var about = about
        // A page about one flight shows it, whatever the year.
        let focusRoutes = Set(about.map(\.route))
        about.removeAll { shown.contains($0) }
        var lines: [Route: Line] = [:], visits: [String: Int] = [:]
        for f in shown + about {
            guard let a = log.airport(f.from), let b = log.airport(f.to), a != b else { continue }
            let flown = log.flown(f, now: now)
            let lit = focusRoutes.isEmpty || focusRoutes.contains(f.route)
            var l = lines[f.route] ?? Line(route: f.route, a: a.spot, b: b.spot, flights: 0, ahead: true, lit: lit)
            if flown { l.flights += 1; l.ahead = false }
            lines[f.route] = l
            visits[f.from, default: 0] += flown ? 1 : 0
            visits[f.to, default: 0] += flown ? 1 : 0
        }
        self.lines = lines.values.sorted { $0.route.id < $1.route.id }
        let lit = Set(self.lines.filter(\.lit).flatMap { [$0.route.a, $0.route.b] })
        dots = visits.sorted { $0.key < $1.key }.compactMap { code, n in
            log.airport(code).map { Dot(code: code, spot: $0.spot, visits: n, lit: focusRoutes.isEmpty || lit.contains(code)) }
        }
        focused = !focusRoutes.isEmpty
        if case .flight(let id) = page, let f = log.flights.first(where: { $0.id == id }), let a = log.airport(f.from), let b = log.airport(f.to) { plane = (a.spot, b.spot) }
    }
}

// MARK: - Playing it all back

/// Your flights in the order you took them, for the globe to fly through.
@Observable
final class Replay {
    @ObservationIgnored let log: FlightLog
    private(set) var line: FlightReplay
    /// Only these; empty for all of them.
    private(set) var years: Set<Int>
    /// Goes up when it's a different set of flights.
    private(set) var version = 0
    /// Where it's got to. This changes on every frame, so only small views should read it.
    private(set) var time = 0.0
    /// The flight in the air.
    private(set) var index = 0
    private(set) var done = false
    var paused = false
    /// A finger is on the timeline.
    var scrubbing = false
    var speed = 1.0

    static let speeds = [0.5, 1, 2, 4]

    init?(log: FlightLog, year: Int?) {
        let years = Set([year].compactMap { $0 })
        guard let l = FlightReplay(log: log, years: years) else { return nil }
        self.log = log; self.years = years; line = l
    }

    var running: Bool { !paused && !scrubbing && !done }
    var flight: LoggedFlight { line.flights[index] }

    func advance(_ seconds: Double) { go(to: time + seconds * speed) }

    func go(to t: Double) {
        time = min(line.total, max(0, t))
        let i = line.at(time).index, end = time >= line.total
        if i != index { index = i }
        if end != done { done = end }
    }

    func next() { go(to: line.next(after: time)) }
    func previous() { go(to: line.previous(before: time)) }

    /// Adds or takes away a year and starts over; nil goes back to all of them.
    func pick(_ year: Int?) {
        var y = years
        if let year { y.formSymmetricDifference([year]) } else { y = [] }
        if y.count == log.years().count { y = [] }
        guard let l = FlightReplay(log: log, years: y) else { return }
        years = y; line = l
        version += 1
        paused = false
        time = 0; index = 0; done = false
    }
}
