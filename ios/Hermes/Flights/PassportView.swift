import SwiftUI
import Charts
import HermesCore
import HermesSync

/// Everything your flights add up to, for all time or the year you've picked.
struct PassportView: View {
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui

    var body: some View {
        let book = model.flights, s = book.stats(year: ui.year)
        ScrollView {
            if s.count == 0 {
                ContentUnavailableView("Nothing flown yet", systemImage: "airplane", description: Text("Flights count here once they've left."))
                    .padding(.top, 30)
            } else {
                LazyVStack(spacing: 14) {
                    PassportCard(stats: s, log: book.log, year: ui.year)
                    DistanceCard(stats: s)
                    TimeCard(stats: s)
                    ChartCard(stats: s, year: ui.year)
                    LongestCard(stats: s, log: book.log)
                    if let y = ui.year {
                        let new = book.log.newAirports(in: y)
                        if !new.isEmpty, book.log.years().last != y { NewAirportsCard(airports: new) }
                    }
                    StampsCard(stats: s)
                    TopCards(stats: s, log: book.log)
                    ShapeCard(stats: s)
                    if s.airports.count > 3 { ReachCard(stats: s, log: book.log) }
                    if ui.year == nil { MilestonesCard(all: book.log.milestones()) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .panelScroll()
    }
}

/// A drag that starts sideways. One that starts up or down is left to the scrolling around it, which SwiftUI's own would swallow.
private struct SidewaysDrag: UIGestureRecognizerRepresentable {
    let changed: (CGSize) -> Void
    /// How far across it was heading.
    let ended: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: g.view) else { return false }
            return abs(v.x) > abs(v.y) * 1.2
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let t = g.translation(in: g.view)
        switch g.state {
        case .began, .changed: changed(CGSize(width: t.x, height: t.y))
        case .ended: ended(t.x + g.velocity(in: g.view).x * 0.2)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }
}

// MARK: - The passport itself

/// The photo page. Turn it over for what shows under a blacklight.
struct PassportCard: View {
    let stats: FlightStats
    let log: FlightLog
    let year: Int?
    @Environment(FlightsUI.self) private var ui
    @AppStorage(AppModel.myNameKey) private var name = ""
    @State private var turned = false
    @State private var tilt = CGSize.zero

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if turned {
                    BlacklightPage(stats: stats, log: log).rotation3DEffect(.degrees(180), axis: (0, 1, 0))
                } else {
                    PassportPage(stats: stats, log: log, year: year, name: name)
                }
            }
            .rotation3DEffect(.degrees((turned ? 180 : 0) + tilt.width / 9), axis: (0, 1, 0), perspective: 0.45)
            .rotation3DEffect(.degrees(-tilt.height / 11), axis: (1, 0, 0), perspective: 0.45)
            .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
            .contentShape(Rectangle())
            .onTapGesture { turn() }
            .gesture(SidewaysDrag { at in
                tilt = CGSize(width: at.width, height: at.height * 0.6)
            } ended: { toward in
                withAnimation(.spring(duration: 0.6, bounce: 0.25)) { tilt = .zero; if abs(toward) > 220 { turned.toggle() } }
            })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(turned ? "Turns back to the front" : "Turns it over")
            HStack {
                Button { turn() } label: { Label(turned ? "Front" : "Blacklight", systemImage: turned ? "person.text.rectangle" : "flashlight.on.fill") }
                Spacer()
                Button { ui.sheet = .share(.passport(year)) } label: { Label("Share", systemImage: "square.and.arrow.up") }
            }
            .font(.subheadline.weight(.medium))
            .buttonStyle(.borderless)
            .padding(.horizontal, 6)
        }
    }

    private func turn() { withAnimation(.spring(duration: 0.7, bounce: 0.2)) { turned.toggle() } }
}

/// The front, drawn at one shape so it shares the way it looks here.
struct PassportPage: View {
    let stats: FlightStats
    let log: FlightLog
    let year: Int?
    var name = ""
    @AppStorage(Dist.key) private var unit = Dist.standard

    private let gold = Color(red: 0.93, green: 0.82, blue: 0.58)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("FLIGHT PASSPORT").tracking(2.4)
                Spacer()
                Text(year.map(String.init) ?? "ALL TIME").tracking(1.6)
            }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(gold)
            DotMap(arcs: Arcs(stats.flights, log), land: .white.opacity(0.42), line: gold.opacity(0.85), end: .white, width: 0.9)
                .padding(.vertical, 8)
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 9) {
                GridRow {
                    field("FLIGHTS", stats.count.formatted())
                    field("DISTANCE", unit.short(stats.km))
                    field("IN THE AIR", airTime(stats.minutes))
                }
                GridRow {
                    field("AIRPORTS", stats.airports.count.formatted())
                    field("COUNTRIES", stats.countries.count.formatted())
                    field("AIRLINES", stats.airlines.count.formatted())
                }
            }
            Text(machineReadable)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(width: 10, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .accessibilityHidden(true)
                .foregroundStyle(.white.opacity(0.72))
                .padding(.top, 11)
        }
        .foregroundStyle(.white)
        .padding(17)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.07, green: 0.12, blue: 0.27), Color(red: 0.13, green: 0.2, blue: 0.43), Color(red: 0.08, green: 0.11, blue: 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Guilloche(ink: Color(red: 0.6, green: 0.74, blue: 1).opacity(0.13))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(gold.opacity(0.35), lineWidth: 1) }
        .environment(\.colorScheme, .dark)
    }

    private func field(_ what: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(what).font(.system(size: 9, weight: .semibold)).tracking(0.8).foregroundStyle(gold.opacity(0.85))
            Text(value).font(.system(size: 23, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var machineReadable: String {
        func pad(_ s: String) -> String { String((s + String(repeating: "<", count: 80)).prefix(80)) }
        let who = name.folding(options: .diacriticInsensitive, locale: nil).uppercased().map { $0.isASCII && $0.isLetter ? String($0) : "<" }.joined()
        let codes = stats.airports.prefix(8).map(\.airport.code).joined(separator: "<")
        return pad("P<HRM" + (who.isEmpty ? "FREQUENT<<FLYER" : who)) + "\n" + pad(codes)
    }
}

/// The back: what the inks show in the dark.
struct BlacklightPage: View {
    let stats: FlightStats
    let log: FlightLog

    var body: some View {
        let green = Color(red: 0.45, green: 1, blue: 0.62), pink = Color(red: 1, green: 0.38, blue: 0.85), blue = Color(red: 0.4, green: 0.72, blue: 1)
        ZStack {
            RadialGradient(colors: [Color(red: 0.2, green: 0.07, blue: 0.42), Color(red: 0.05, green: 0.02, blue: 0.14)], center: .center, startRadius: 10, endRadius: 300)
            Guilloche(ink: pink.opacity(0.24), bands: 2)
            HStack {
                Rosette(ink: blue.opacity(0.5), petals: 9).frame(width: 120, height: 120).offset(x: -40)
                Spacer()
                Rosette(ink: pink.opacity(0.5), petals: 14).frame(width: 120, height: 120).offset(x: 40)
            }
            BallMap(arcs: Arcs(stats.flights, log), over: centre, land: blue.opacity(0.75), grid: blue.opacity(0.22), line: green, end: pink, width: 1.3, glow: 4)
                .padding(14)
            VStack {
                HStack { Text(stats.home.map { "HOME \($0.code)" } ?? ""); Spacer(); Text("\(stats.continents.count)/7") }
                Spacer()
                HStack { Text(stats.timesAround.formatted(.number.precision(.fractionLength(1))) + "× EARTH"); Spacer(); Text("\(stats.count) FLT") }
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(green)
            .shadow(color: green, radius: 5)
            .padding(17)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(blue.opacity(0.4), lineWidth: 1) }
        .accessibilityElement()
        .accessibilityLabel("Your routes glowing on a globe")
    }

    private var centre: Spot { middle(Arcs(stats.flights, log).ends) ?? stats.home?.spot ?? Spot(lat: 20, lon: 0) }
}

// MARK: - Cards

/// A box in the passport, with a heading and maybe a way to see or share more.
struct StatCard<Content: View>: View {
    let title: String
    var more: FlightPage?
    var share: FlightShare?
    @ViewBuilder var content: Content
    @Environment(FlightsUI.self) private var ui

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let more {
                    NavigationLink(value: more) { Text("Show all") }.font(.subheadline)
                }
                if let share {
                    Button { ui.sheet = .share(share) } label: { Image(systemName: "square.and.arrow.up").font(.subheadline.weight(.medium)).frame(width: 30, height: 24) }
                        .accessibilityLabel("Share \(title.lowercased())")
                }
            }
            .buttonStyle(.borderless)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct Hero: View {
    let value: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 34, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// How far along something is.
struct Meter: View {
    let part: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.chart.opacity(0.18))
                .overlay(alignment: .leading) { Capsule().fill(Color.chart).frame(width: max(8, g.size.width * min(1, max(0, part)))) }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

struct DistanceCard: View {
    let stats: FlightStats
    @AppStorage(Dist.key) private var unit = Dist.standard

    /// Distances round the middle of things, in km.
    private static let worlds: [(String, Double, Color, CGFloat)] = [
        ("the Moon", 10_921, Color(white: 0.66), 26), ("Mars", 21_344, Color(red: 0.8, green: 0.38, blue: 0.24), 32), ("Earth", earthRoundKm, Color(red: 0.2, green: 0.5, blue: 0.86), 40),
        ("Saturn", 378_675, Color(red: 0.86, green: 0.74, blue: 0.5), 48), ("Jupiter", 439_264, Color(red: 0.77, green: 0.58, blue: 0.42), 52),
    ]

    var body: some View {
        StatCard(title: "Distance", share: .distance) {
            Hero(value: unit.text(stats.km), detail: "\(unit.text(stats.km / Double(max(1, stats.count)))) a flight, on average")
            VStack(alignment: .leading, spacing: 6) {
                Meter(part: stats.toTheMoon.truncatingRemainder(dividingBy: 1))
                Text(moon).font(.footnote).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Self.worlds, id: \.0) { name, round, color, size in
                    VStack(spacing: 5) {
                        Circle().fill(RadialGradient(colors: [color, color.mix(with: .black, by: 0.45)], center: .init(x: 0.35, y: 0.3), startRadius: 1, endRadius: size * 0.75))
                            .frame(width: size, height: size)
                            .overlay { if name == "Saturn" { Ellipse().stroke(color.opacity(0.8), lineWidth: 3).frame(width: size * 1.5, height: size * 0.36).rotationEffect(.degrees(-16)) } }
                        Text(times(stats.km / round)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        Text(name).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(times(stats.km / round)) around \(name)")
                }
            }
            .padding(.top, 2)
            Text("Times around, by distance").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }

    private func times(_ n: Double) -> String { n >= 10 ? "\(Int(n))×" : n >= 0.1 ? "\(n.formatted(.number.precision(.fractionLength(1))))×" : "\(n.formatted(.number.precision(.fractionLength(2))))×" }

    private var moon: String {
        let n = stats.toTheMoon
        if n < 1 { return "\(n.formatted(.percent.precision(.fractionLength(n < 0.1 ? 1 : 0)))) of the way to the Moon" }
        return n < 2 ? "To the Moon, and \((n - 1).formatted(.percent.precision(.fractionLength(0)))) of the way back" : "To the Moon \(Int(n)) times, and counting"
    }
}

struct TimeCard: View {
    let stats: FlightStats

    var body: some View {
        StatCard(title: "Time in the air", share: .time) {
            Hero(value: airTime(stats.minutes), detail: "\(Fmt.duration(stats.minutes / max(1, stats.count))) a flight, on average")
            Text(like).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var like: String {
        let days = Double(stats.minutes) / 1440
        if days >= 7 { return "That's \((days / 7).formatted(.number.precision(.fractionLength(1)))) weeks above the clouds." }
        return "Long enough for \(counted(max(1, stats.minutes / 120), "film"))."
    }
}

/// How much you flew, year by year or month by month.
struct ChartCard: View {
    enum Measure: String, CaseIterable, Identifiable {
        case flights, distance, time
        var id: String { rawValue }
    }

    let stats: FlightStats
    let year: Int?
    @AppStorage(Dist.key) private var unit = Dist.standard
    @AppStorage("flightMeasure") private var measure = Measure.flights
    @State private var picked: String?

    private var bars: [Bar] { year == nil ? stats.byYear : stats.byMonth }

    var body: some View {
        StatCard(title: year == nil ? "By year" : "By month") {
            Picker("Measure", selection: $measure) { ForEach(Measure.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                .pickerStyle(.segmented)
            // What the bar under your finger says, or the biggest.
            let best = bars.max { value($0) < value($1) }
            let shown = bars.first { $0.label == picked } ?? best
            if let shown {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(words(shown)).font(.title3.weight(.semibold)).monospacedDigit()
                    Text("in \(long(shown.label))\(picked == nil && bars.count > 1 ? ", the most" : "")").font(.subheadline).foregroundStyle(.secondary)
                }
                .contentTransition(.numericText())
            }
            Chart(bars) { b in
                BarMark(x: .value(year == nil ? "Year" : "Month", b.label), y: .value(measure.rawValue.capitalized, value(b)), width: .ratio(bars.count > 14 ? 0.8 : 0.62))
                    .foregroundStyle(Color.chart.opacity(picked == nil || picked == b.label ? 1 : 0.35))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(long(b.label))
                    .accessibilityValue(words(b))
            }
            .chartXSelection(value: $picked)
            .chartXAxis {
                AxisMarks(values: ticks) { v in
                    AxisValueLabel { if let l = v.as(String.self) { Text(year == nil ? (bars.count > 8 ? "’" + l.suffix(2) : l) : String(Calendar.current.veryShortStandaloneMonthSymbols[(Int(l) ?? 1) - 1])) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { if let n = v.as(Double.self) { Text(n.formatted(.number.notation(.compactName))) } }
                }
            }
            .frame(height: 150)
            Divider()
            Weekdays(bars: stats.byWeekday)
        }
    }

    private var ticks: [String] {
        let every = bars.count > 24 ? 5 : bars.count > 12 ? 2 : 1
        return bars.enumerated().filter { $0.offset % every == 0 }.map(\.element.label)
    }

    private func value(_ b: Bar) -> Double {
        switch measure {
        case .flights: Double(b.flights)
        case .distance: unit.from(km: b.km)
        case .time: Double(b.minutes) / 60
        }
    }

    private func words(_ b: Bar) -> String {
        switch measure {
        case .flights: counted(b.flights, "flight")
        case .distance: unit.text(b.km)
        case .time: airTime(b.minutes)
        }
    }

    private func long(_ l: String) -> String { year == nil ? l : Calendar.current.standaloneMonthSymbols[(Int(l) ?? 1) - 1] }
}

/// Which days you fly, as dots that grow.
private struct Weekdays: View {
    let bars: [Bar]

    var body: some View {
        let most = max(1, bars.map(\.flights).max() ?? 1), first = Calendar.current.firstWeekday - 1
        HStack(alignment: .center) {
            ForEach(0..<7, id: \.self) { i in
                let d = (first + i) % 7, n = bars[d].flights
                VStack(spacing: 4) {
                    ZStack {
                        Circle().fill(Color.chart.opacity(n == 0 ? 0.12 : 1)).frame(width: 8 + 22 * (Double(n) / Double(most)).squareRoot() * (n == 0 ? 0 : 1))
                    }
                    .frame(height: 32)
                    Text(n.formatted()).font(.caption.weight(.semibold)).monospacedDigit()
                    Text(Calendar.current.shortWeekdaySymbols[d]).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Calendar.current.weekdaySymbols[d]), \(counted(n, "flight"))")
            }
        }
    }
}

struct LongestCard: View {
    let stats: FlightStats
    let log: FlightLog

    var body: some View {
        if let long = stats.longest, let short = stats.shortest, stats.count > 1 {
            HStack(spacing: 12) {
                one("Longest", long)
                one("Shortest", short)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func one(_ what: String, _ f: LoggedFlight) -> some View { ExtremeTile(what: what, flight: f, log: log) }
}

private struct ExtremeTile: View {
    let what: String
    let flight: LoggedFlight
    let log: FlightLog
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        NavigationLink(value: FlightPage.flight(flight.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(what).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(flight.from)–\(flight.to)").font(.system(.title3, design: .rounded, weight: .bold))
                Text(unit.text(log.km(flight))).font(.subheadline).monospacedDigit()
                Text("\(Fmt.duration(log.minutes(flight))) · \(String(flight.date.prefix(4)))").font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct NewAirportsCard: View {
    let airports: [Airport]
    var body: some View {
        StatCard(title: counted(airports.count, "new airport")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                ForEach(airports, id: \.code) { a in NavigationLink(value: FlightPage.airport(a.code)) { CodeTile(code: a.code) }.buttonStyle(.plain) }
            }
        }
    }
}

struct StampsCard: View {
    let stats: FlightStats
    @State private var all = false

    var body: some View {
        StatCard(title: counted(stats.countries.count, "country", "countries"), more: .all(.countries), share: .countries) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(stats.countries.suffix(all ? 300 : 9)) { c in
                    NavigationLink(value: FlightPage.country(c.code)) { CountryStamp(country: c) }.buttonStyle(.plain)
                }
            }
            if stats.countries.count > 9 {
                Button(all ? "Show fewer stamps" : "Show all \(stats.countries.count) stamps") { withAnimation(.snappy) { all.toggle() } }
                    .font(.subheadline).buttonStyle(.borderless)
            }
        }
    }
}

struct TopCards: View {
    let stats: FlightStats
    let log: FlightLog

    var body: some View {
        StatCard(title: "Airports", more: stats.airports.count > 5 ? .all(.airports) : nil) {
            Ranked(rows: stats.airports.prefix(5).map { v in (v.airport.code, "\(v.airport.city)", v.airport.code, v.flights, .airport(v.airport.code)) }, most: stats.airports.first?.flights ?? 1)
            let once = stats.airports.count { $0.flights == 1 }
            if once > 0 { Text("\(counted(once, "airport")) you've used only once").font(.footnote).foregroundStyle(.secondary) }
        }
        StatCard(title: "Routes", more: stats.routes.count > 5 ? .all(.routes) : nil) {
            Ranked(rows: stats.routes.prefix(5).map { r in (r.route.id, "\(log.airport(r.route.a)?.city ?? r.route.a) – \(log.airport(r.route.b)?.city ?? r.route.b)", "\(r.route.a)–\(r.route.b)", r.flights, .route(r.route)) }, most: stats.routes.first?.flights ?? 1)
        }
        if !stats.airlines.isEmpty {
            StatCard(title: "Airlines", more: stats.airlines.count > 5 ? .all(.airlines) : nil) {
                Ranked(rows: stats.airlines.prefix(5).map { ($0.name, $0.name, "", $0.flights, .airline($0.name)) }, most: stats.airlines.first?.flights ?? 1, airlines: true)
            }
        }
        if !stats.aircraft.isEmpty {
            StatCard(title: "Planes", more: stats.aircraft.count > 5 ? .all(.aircraft) : nil) {
                Ranked(rows: stats.aircraft.prefix(5).map { ($0.name, $0.name, "", $0.flights, .aircraft($0.name)) }, most: stats.aircraft.first?.flights ?? 1)
                if let p = stats.samePlane.first {
                    NavigationLink(value: stats.samePlane.count > 1 ? FlightPage.all(.planes) : .plane(p.name)) {
                        Label(stats.samePlane.count > 1 ? "\(stats.samePlane.count) planes you've been on more than once" : "You've been on \(p.name) \(p.flights) times", systemImage: "arrow.triangle.2.circlepath").font(.footnote)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        if !stats.seats.isEmpty {
            StatCard(title: "Seats", more: stats.seats.count > 5 ? .all(.seats) : nil) {
                if stats.seatPlaces.count > 1 { Split(parts: stats.seatPlaces.map { ($0.0.label, $0.1) }) }
                Ranked(rows: stats.seats.prefix(3).map { ($0.name, $0.name, "", $0.flights, .seat($0.name)) }, most: stats.seats.first?.flights ?? 1)
            }
        }
    }
}

/// A short list with a bar for how much of each.
private struct Ranked: View {
    let rows: [(id: String, name: String, code: String, count: Int, page: FlightPage)]
    let most: Int
    var airlines = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(rows, id: \.id) { r in
                NavigationLink(value: r.page) {
                    HStack(spacing: 10) {
                        if airlines { AirlineMark(code: airlineCode(r.name) ?? "", size: 30) }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(r.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                if !r.code.isEmpty { Text(r.code).font(.caption.monospaced()).foregroundStyle(.secondary) }
                                Spacer(minLength: 4)
                                Text(r.count.formatted()).font(.subheadline.weight(.semibold)).monospacedDigit()
                            }
                            Meter(part: Double(r.count) / Double(max(1, most))).frame(height: 5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// How something divides up: one bar, each part named under it.
private struct Split: View {
    let parts: [(String, Int)]

    var body: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.1 }), shown = parts.filter { $0.1 > 0 }, percent = percentages(shown.map(\.1))
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, p in
                        RoundedRectangle(cornerRadius: 3).fill(Color.chart.opacity([1, 0.62, 0.36, 0.2][min(3, i)]))
                            .frame(width: max(4, (g.size.width - CGFloat(shown.count - 1) * 2) * CGFloat(p.1) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 12)
            Wrap(spacing: 14, lines: 4) {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, p in
                    HStack(spacing: 5) {
                        Circle().fill(Color.chart.opacity([1, 0.62, 0.36, 0.2][min(3, i)])).frame(width: 8, height: 8)
                        Text("\(p.0) \(Double(percent[i]) / 100, format: .percent.precision(.fractionLength(0)))").font(.caption)
                    }
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Side by side, then on to the next line.
private struct Wrap: Layout {
    var spacing: CGFloat
    var lines: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let at = places(proposal.width ?? .infinity, subviews)
        return CGSize(width: at.map(\.maxX).max() ?? 0, height: at.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, places(bounds.width, subviews)) { v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size)) }
    }

    private func places(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var at = CGPoint.zero, tall: CGFloat = 0
        return views.map { v in
            let s = v.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if at.x > 0, at.x + s.width > width { at = CGPoint(x: 0, y: at.y + tall + lines); tall = 0 }
            defer { at.x += s.width + spacing; tall = max(tall, s.height) }
            return CGRect(origin: at, size: s)
        }
    }
}

/// The kinds of flying you do.
struct ShapeCard: View {
    let stats: FlightStats

    var body: some View {
        StatCard(title: "Your kind of flying") {
            Split(parts: [("Domestic", stats.domestic), ("International", stats.international)])
            Split(parts: [("Under 3h", stats.short), ("3 to 6h", stats.medium), ("Over 6h", stats.long)])
            if stats.cabins.count > 1 { Split(parts: stats.cabins.map { ($0.0.label, $0.1) }) }
            if stats.reasons.count > 1 { Split(parts: stats.reasons.map { ($0.0.label, $0.1) }) }
            if stats.overnight > 0 { Label(counted(stats.overnight, "night in the air", "nights in the air"), systemImage: "moon.zzz").font(.subheadline) }
            if let b = stats.busiestDay { Label("\(b.flights) flights in one day, on \(Fmt.shortDateYear(b.day))", systemImage: "square.stack.3d.up").font(.subheadline) }
        }
    }
}

/// The farthest you've got in each direction.
struct ReachCard: View {
    let stats: FlightStats
    let log: FlightLog
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        StatCard(title: "How far you've got") {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 12) {
                side("North", "arrow.up", stats.north)
                side("South", "arrow.down", stats.south)
                side("East", "arrow.right", stats.east)
                side("West", "arrow.left", stats.west)
            }
            if let home = stats.home, let far = stats.farthestFromHome {
                Divider()
                NavigationLink(value: FlightPage.airport(far.airport.code)) {
                    Label("\(far.airport.city) is the farthest from \(home.city), \(unit.text(far.km)) away", systemImage: "house").font(.subheadline)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func side(_ what: String, _ symbol: String, _ a: Airport?) -> some View {
        if let a {
            NavigationLink(value: FlightPage.airport(a.code)) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.subheadline.weight(.bold)).foregroundStyle(Color.chart).frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(a.city).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(what) · \(a.code)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

struct MilestonesCard: View {
    let all: [Milestone]

    var body: some View {
        StatCard(title: "Milestones", more: all.count > 5 ? .all(.milestones) : nil) {
            VStack(spacing: 12) { ForEach(all.suffix(5).reversed()) { MilestoneRow(milestone: $0) } }
        }
    }
}
