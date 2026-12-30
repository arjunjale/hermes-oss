import SwiftUI
import HermesCore
import HermesSync

/// One page in the flights panel.
struct FlightPageView: View {
    let page: FlightPage
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch page {
            case .flight(let id): FlightDetail(id: id)
            case .airport(let c): AirportDetail(code: c)
            case .route(let r): RouteDetail(route: r)
            case .airline(let n): GroupDetail(page: page, title: n, mark: .airline)
            case .aircraft(let n): GroupDetail(page: page, title: n, mark: .aircraft)
            case .plane(let t): GroupDetail(page: page, title: t, mark: .plane)
            case .seat(let s): GroupDetail(page: page, title: "Seat \(s)", mark: .seat)
            case .country(let c): CountryDetail(code: c)
            case .trip(let id): FlightTripDetail(id: id)
            case .all(let r): RankingList(ranking: r)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.panel, for: .navigationBar)
        .background(Color.panel)
    }
}

/// Three or four numbers in a row.
struct Figures: View {
    let items: [(String, String)]

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            ForEach(items, id: \.1) { value, what in
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text(what).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// "3d 4h", "11h 10m".
func airTime(_ minutes: Int) -> String {
    minutes >= 48 * 60 ? "\(minutes / 1440)d \(minutes % 1440 / 60)h" : Fmt.duration(minutes)
}

// MARK: - A flight

struct FlightDetail: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    @AppStorage("timeFormat") private var timeFormat = "12h"
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        let log = model.flights.log
        if let f = log.flights.first(where: { $0.id == id }) {
            PanelList {
                BoardingPass(flight: f, log: log, twelveHour: timeFormat != "24h")
                    .listRowSeparator(.hidden)
                Section {
                    if let t = model.flightTrips.first(where: { $0.flights.contains { $0.id == f.id } }), t.flights.count > 1 { link(.trip(f.id), "Trip", t.title) }
                    if !f.airlineName.isEmpty { link(.airline(f.airlineName), "Airline", f.airlineName) }
                    if !f.aircraft.isEmpty { link(.aircraft(f.aircraft), "Plane", f.aircraft) }
                    if !f.tail.isEmpty { link(.plane(f.tail.uppercased()), "Registration", f.tail.uppercased()) }
                    if !f.seat.isEmpty { link(.seat(f.seat.uppercased()), "Seat", f.seat.uppercased() + (seatPlace(f.seat).map { " · \($0.label)" } ?? "")) }
                    if let c = f.cabin { LabeledContent("Cabin", value: c.label) }
                    if let r = f.reason { LabeledContent("For", value: r.label) }
                    if !f.code.isEmpty { LabeledContent("Confirmation") { Text(f.code).monospaced().textSelection(.enabled) } }
                    if !f.note.isEmpty { Text(f.note) }
                    Button { ui.sheet = .edit(f.id) } label: { Label(missing(f) ? "Add the seat, plane and more" : "Edit", systemImage: "pencil") }
                }
                let facts = facts(f, log)
                if !facts.isEmpty {
                    Section(panel: "About this flight") {
                        ForEach(facts, id: \.text) { x in
                            Label { Text(x.text) } icon: { Image(systemName: x.symbol).foregroundStyle(.tint) }
                                .font(.subheadline)
                        }
                    }
                }
                Section(panel: "The airports") {
                    ForEach([f.from, f.to], id: \.self) { c in
                        if let v = model.flights.stats().airports.first(where: { $0.airport.code == c }) {
                            NavigationLink(value: FlightPage.airport(c)) { AirportRow(visits: v) }
                        } else if let a = log.airport(c) {
                            NavigationLink(value: FlightPage.airport(c)) { AirportRow(visits: AirportVisits(airport: a, departures: 0, arrivals: 0, first: f.date, last: f.date)) }
                        }
                    }
                }
                let others = log.flights(on: .route(f.route)).filter { $0.id != f.id }.sorted { $0.date > $1.date }
                if !others.isEmpty {
                    Section(panel: "Also on this route") { FlightRows(flights: others, year: true) }
                }
            }
            .navigationTitle(f.number.isEmpty ? "\(f.from) to \(f.to)" : f.number)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { ui.sheet = .share(.flight(f)) } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share")
                }
            }
        } else {
            ContentUnavailableView("This flight was deleted", systemImage: "trash")
        }
    }

    private func link(_ page: FlightPage, _ what: String, _ value: String) -> some View {
        NavigationLink(value: page) { LabeledContent(what, value: value) }
    }

    private func missing(_ f: LoggedFlight) -> Bool { f.seat.isEmpty && f.aircraft.isEmpty && f.cabin == nil && f.reason == nil }

    private func facts(_ f: LoggedFlight, _ log: FlightLog) -> [(symbol: String, text: String)] {
        guard let a = log.airport(f.from), let b = log.airport(f.to) else { return [] }
        var out: [(String, String)] = []
        let past = log.inOrder.filter { log.flown($0) }
        if log.flown(f), let i = past.firstIndex(where: { $0.id == f.id }) {
            let before = past[..<i]
            if i == 0 { out.append(("sparkles", "The first flight in your log")) } else {
                for (x, end) in [(a, true), (b, false)] where !before.contains(where: { $0.from == x.code || $0.to == x.code }) && !(end && i == 0) {
                    let newCountry = !before.contains { log.airport($0.from)?.country == x.country || log.airport($0.to)?.country == x.country }
                    out.append(("mappin.and.ellipse", newCountry ? "Your first time in \(countryName(x.country))" : "Your first time at \(x.code)"))
                }
            }
            if !f.tail.isEmpty, let was = before.last(where: { $0.tail.uppercased() == f.tail.uppercased() }) {
                out.append(("arrow.triangle.2.circlepath", "The same plane you flew on \(Fmt.shortDateYear(was.date)), from \(was.from) to \(was.to)"))
            }
            let s = model.flights.stats()
            if s.longest?.id == f.id, s.count > 2 { out.append(("ruler", "Your longest flight")) }
            if s.shortest?.id == f.id, s.count > 2 { out.append(("hare", "Your shortest flight")) }
        }
        if crossesEquator(a.spot, b.spot) { out.append(("circle.bottomhalf.filled", "Crosses the equator")) }
        if crossesDateLine(a.spot, b.spot) { out.append(("calendar", "Crosses the date line")) }
        if overTheArctic(a.spot, b.spot) { out.append(("snowflake", "The shortest way goes over the Arctic")) }
        return out
    }
}

/// The flight as a ticket: where, when and how far.
struct BoardingPass: View {
    let flight: LoggedFlight
    let log: FlightLog
    var twelveHour = true
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                AirlineBadge(flight: flight, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(flight.airlineName.isEmpty ? "Flight" : flight.airlineName).font(.subheadline.weight(.semibold))
                    if !flight.number.isEmpty { Text(flight.number).font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text(Fmt.dayLongYear(flight.date)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
            }
            HStack(alignment: .top) {
                end(flight.from, flight.depMin, nil, .leading)
                VStack(spacing: 3) {
                    Text(Fmt.duration(log.minutes(flight))).font(.caption.weight(.medium))
                    HStack(spacing: 4) {
                        Line().stroke(.tertiary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5])).frame(height: 2)
                        Image(systemName: "airplane").font(.footnote.weight(.semibold))
                        Line().stroke(.tertiary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5])).frame(height: 2)
                    }
                    Text(unit.text(log.km(flight))).font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .frame(maxWidth: .infinity)
                end(flight.to, flight.arrMin, nextDay, .trailing)
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private nonisolated struct Line: Shape {
        func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
    }

    private var nextDay: String? {
        guard flight.arrMin != nil, let d = flight.arrDate, let n = epochDays(flight.date, d), n != 0 else { return nil }
        return n > 0 ? "+\(n)" : "−\(-n)"
    }

    private func epochDays(_ a: String, _ b: String) -> Int? { Fmt.date(a) == nil || Fmt.date(b) == nil ? nil : Fmt.daysBetween(a, b) }

    private func end(_ code: String, _ min: Int?, _ day: String?, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 1) {
            Text(code).font(.system(size: 34, weight: .bold, design: .rounded))
            Text(log.airport(code)?.city ?? "").font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
            if let min {
                HStack(alignment: .top, spacing: 2) {
                    Text(Fmt.time(min, twelveHour: twelveHour)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    if let day { Text(day).font(.caption2.weight(.bold)).foregroundStyle(.orange) }
                }
            }
        }
        .frame(minWidth: 84, alignment: Alignment(horizontal: side, vertical: .center))
    }
}

// MARK: - An airport

struct AirportDetail: View {
    let code: String
    @Environment(AppModel.self) private var model
    @AppStorage("timeFormat") private var timeFormat = "12h"

    var body: some View {
        let log = model.flights.log, all = model.flights.stats()
        let on = log.flights(on: .airport(code)).sorted { ($0.date, $0.depMin ?? 0) > ($1.date, $1.depMin ?? 0) }
        if let a = log.airport(code) {
            PanelList {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.code).font(.system(size: 40, weight: .bold, design: .rounded))
                            Text(a.city + (a.name.isEmpty ? "" : " \(a.name)")).font(.headline)
                            NavigationLink(value: FlightPage.country(a.country)) {
                                HStack(spacing: 5) {
                                    FlagLabel(countryName(a.country), country: a.country, width: 20, relativeTo: .subheadline)
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                                }
                                .font(.subheadline)
                            }
                                .navigationLinkIndicatorVisibility(.hidden)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        TimelineView(.everyMinute) { t in
                            let now = Fmt.now(in: a.tz, at: t.date)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Fmt.time(now.min, twelveHour: timeFormat != "24h")).font(.headline).monospacedDigit()
                                Text("there now").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let v = all.airports.first(where: { $0.airport.code == code }) {
                        Figures(items: [(v.departures.formatted(), "took off"), (v.arrivals.formatted(), "landed"), (Fmt.shortDateYear(v.first), "first time"), (Fmt.shortDateYear(v.last), "last time")])
                    }
                }
                .listRowSeparator(.hidden)
                PictureStrip(pictures: model.pictures.of(code), adding: code)
                let routes = Dictionary(grouping: on, by: { $0.from == code ? $0.to : $0.from }).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
                if routes.count > 1 {
                    Section(panel: "To and from \(a.code)") {
                        ForEach(routes.prefix(6), id: \.key) { c, f in
                            NavigationLink(value: FlightPage.route(Route(code, c))) {
                                LabeledContent { Text(counted(f.count, "flight")) } label: { Text("\(log.airport(c)?.city ?? c)  \(Text(c).font(.caption.monospaced()).foregroundStyle(.secondary))") }
                            }
                        }
                    }
                }
                Section(panel: counted(on.count, "flight")) { FlightRows(flights: on, year: true) }
            }
            .navigationTitle(a.city)
        } else {
            ContentUnavailableView("No such airport", systemImage: "mappin.slash")
        }
    }
}

// MARK: - A route, an airline, a plane, a country

struct RouteDetail: View {
    let route: Route
    @Environment(AppModel.self) private var model
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        let log = model.flights.log
        let on = log.flights(on: .route(route)).sorted { $0.date > $1.date }
        let there = on.count { $0.from == route.a }
        PanelList {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(route.a); Image(systemName: "arrow.left.arrow.right").font(.headline).foregroundStyle(.secondary); Text(route.b)
                }
                .font(.system(size: 34, weight: .bold, design: .rounded))
                if let f = on.first {
                    Figures(items: [(on.count.formatted(), on.count == 1 ? "flight" : "flights"), (unit.text(log.km(f)), "each way"), ("\(there) · \(on.count - there)", "from \(route.a) · from \(route.b)")])
                }
            }
            .listRowSeparator(.hidden)
            Section(panel: "Airports") {
                ForEach([route.a, route.b], id: \.self) { c in
                    if let v = model.flights.stats().airports.first(where: { $0.airport.code == c }) { NavigationLink(value: FlightPage.airport(c)) { AirportRow(visits: v) } }
                }
            }
            Section(panel: "Flights") { FlightRows(flights: on, year: true) }
        }
        .navigationTitle("\(log.airport(route.a)?.city ?? route.a) – \(log.airport(route.b)?.city ?? route.b)")
    }
}

/// Every flight with something in common: an airline, a kind of plane, one plane, a seat.
struct GroupDetail: View {
    enum Mark { case airline, aircraft, plane, seat }
    let page: FlightPage
    let title: String
    let mark: Mark
    @Environment(AppModel.self) private var model
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        let log = model.flights.log
        let on = log.flights(on: page).sorted { $0.date > $1.date }
        let s = log.stats(of: on.filter { log.flown($0) })
        PanelList {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    if mark == .airline { AirlineMark(code: airlineCode(title) ?? "", size: 46) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.title2.bold())
                        if mark == .plane, let kind = on.first(where: { !$0.aircraft.isEmpty })?.aircraft { Text(kind).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
                Figures(items: [(s.count.formatted(), s.count == 1 ? "flight" : "flights"), (unit.short(s.km), "flown"), (airTime(s.minutes), "in the air"), (s.airports.count.formatted(), "airports")])
            }
            .listRowSeparator(.hidden)
            if mark != .aircraft, s.aircraft.count > (mark == .airline ? 0 : 1) {
                Section(panel: "Planes") { ForEach(s.aircraft.prefix(5)) { t in NavigationLink(value: FlightPage.aircraft(t.name)) { LabeledContent(t.name, value: counted(t.flights, "flight")) } } }
            }
            if mark == .aircraft || mark == .seat, !s.airlines.isEmpty {
                Section(panel: "Airlines") { ForEach(s.airlines.prefix(5)) { t in NavigationLink(value: FlightPage.airline(t.name)) { LabeledContent(t.name, value: counted(t.flights, "flight")) } } }
            }
            Section(panel: "Flights") { FlightRows(flights: on, year: true) }
        }
        .navigationTitle(title)
    }
}

struct CountryDetail: View {
    let code: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let log = model.flights.log, s = model.flights.stats()
        let here = s.airports.filter { $0.airport.country == code }
        let on = log.flights(on: .country(code)).sorted { $0.date > $1.date }
        PanelList {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    CountryFlag(country: code, width: 60)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(countryName(code)).font(.title2.bold())
                        Text(continent(of: code)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let c = s.countries.first(where: { $0.code == code }) {
                    Figures(items: [(here.count.formatted(), here.count == 1 ? "airport" : "airports"), (c.arrivals.formatted(), "landings"), (Fmt.shortDateYear(c.first), "first time")])
                }
            }
            .listRowSeparator(.hidden)
            Section(panel: "Airports") { ForEach(here) { v in NavigationLink(value: FlightPage.airport(v.airport.code)) { AirportRow(visits: v) } } }
            Section(panel: "Flights") { FlightRows(flights: on, year: true) }
        }
        .navigationTitle(countryName(code))
    }
}

// MARK: - The whole of a list

struct RankingList: View {
    let ranking: FlightPage.Ranking
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui

    var body: some View {
        let log = model.flights.log, s = model.flights.stats(year: ui.year)
        PanelList {
            switch ranking {
            case .airports: ForEach(s.airports) { v in NavigationLink(value: FlightPage.airport(v.airport.code)) { AirportRow(visits: v) } }
            case .routes: ForEach(s.routes) { r in NavigationLink(value: FlightPage.route(r.route)) { RouteRow(route: r, log: log) } }
            case .airlines: ForEach(s.airlines) { t in NavigationLink(value: FlightPage.airline(t.name)) { TallyRow(tally: t, airline: true) } }
            case .aircraft: ForEach(s.aircraft) { t in NavigationLink(value: FlightPage.aircraft(t.name)) { TallyRow(tally: t) } }
            case .planes: ForEach(s.samePlane) { t in NavigationLink(value: FlightPage.plane(t.name)) { TallyRow(tally: t) } }
            case .seats: ForEach(s.seats) { t in NavigationLink(value: FlightPage.seat(t.name)) { TallyRow(tally: t) } }
            case .countries: ForEach(s.countries.sorted { $0.arrivals > $1.arrivals }) { c in NavigationLink(value: FlightPage.country(c.code)) { CountryRow(country: c) } }
            case .milestones: ForEach(log.milestones().reversed()) { MilestoneRow(milestone: $0) }
            }
        }
        .navigationTitle(title)
    }

    private var title: String {
        let what: String = switch ranking {
        case .airports: "Airports"
        case .routes: "Routes"
        case .airlines: "Airlines"
        case .aircraft: "Kinds of plane"
        case .planes: "The same plane again"
        case .seats: "Seats"
        case .countries: "Countries"
        case .milestones: "Milestones"
        }
        return ui.year.map { ranking == .milestones ? what : "\(what) in \($0)" } ?? what
    }
}

struct RouteRow: View {
    let route: RouteFlown
    let log: FlightLog
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(route.route.a) – \(route.route.b)").font(.body.weight(.semibold).monospaced())
                Text("\(log.airport(route.route.a)?.city ?? "") and \(log.airport(route.route.b)?.city ?? "")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(counted(route.flights, "flight")).font(.subheadline)
                Text(unit.text(route.km)).font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct TallyRow: View {
    let tally: Tally
    var airline = false
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        HStack(spacing: 12) {
            if airline { AirlineMark(code: airlineCode(tally.name) ?? "", size: 32) }
            Text(tally.name).font(.body.weight(.medium)).lineLimit(2)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(counted(tally.flights, "flight")).font(.subheadline)
                Text(unit.text(tally.km)).font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct CountryRow: View {
    let country: CountryVisits

    var body: some View {
        HStack(spacing: 12) {
            CountryFlag(country: country.code, width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(countryName(country.code)).font(.body.weight(.medium))
                Text(country.airports.sorted().joined(separator: " ")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(counted(country.arrivals, "landing")).font(.subheadline)
                Text("since \(country.first.prefix(4))").font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct MilestoneRow: View {
    let milestone: Milestone

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: milestone.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.stampInk(milestone.id))
                .frame(width: 38, height: 38)
                .background(Color.stampInk(milestone.id).opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(milestone.title).font(.body.weight(.medium))
                Text(milestone.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Fmt.shortDateYear(milestone.day)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
