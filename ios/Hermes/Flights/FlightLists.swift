import SwiftUI
import HermesCore
import HermesSync

/// Kilometres or miles, by choice; to begin with, whichever the phone's region uses.
enum Dist: String, CaseIterable, Identifiable {
    case km, mi
    static let key = "distanceUnit"
    static var standard: Dist { Locale.current.measurementSystem == .metric ? .km : .mi }
    var id: String { rawValue }
    var long: String { self == .km ? "kilometres" : "miles" }
    func from(km: Double) -> Double { self == .km ? km : km / kmPerMile }
    /// "8,215 km"
    func text(_ km: Double) -> String { "\(Int(from(km: km).rounded()).formatted()) \(rawValue)" }
    /// "1.2M km", "84K km", for where there's little room.
    func short(_ km: Double) -> String { "\(from(km: km).formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))) \(rawValue)" }
}

/// A country's flag, from "JP". Those in Assets are 4 by 3; see "Flags" in the README for where they're from.
struct CountryFlag: View {
    let country: String
    var width: CGFloat = 48

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.17, style: .continuous)
        Group {
            if country.count == 2, let flag = UIImage(named: "Flags/\(country)") {
                Image(uiImage: flag).resizable()
                    // So that a white one has an edge.
                    .overlay { shape.strokeBorder(.gray.opacity(0.35), lineWidth: width < 30 ? 0.5 : 1) }
            } else {
                Image(systemName: "flag.fill").font(.system(size: width * 0.4)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.fill.tertiary)
            }
        }
        .frame(width: width, height: width * 0.75)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// A small flag before some words, growing with them.
struct FlagLabel: View {
    let country: String
    let text: String
    @ScaledMetric private var width: CGFloat

    init(_ text: String, country: String, width: CGFloat = 17, relativeTo style: Font.TextStyle = .caption) {
        self.text = text
        self.country = country
        _width = ScaledMetric(wrappedValue: width, relativeTo: style)
    }

    var body: some View {
        HStack(spacing: width * 0.35) {
            CountryFlag(country: country, width: width)
            Text(text)
        }
    }
}

func countryName(_ code: String) -> String { Locale.current.localizedString(forRegionCode: code) ?? code }

/// The airline's logo, or its two letters on its color for one without.
struct AirlineBadge: View {
    let flight: LoggedFlight
    var size: CGFloat = 36

    var body: some View { AirlineMark(code: airlineCode(of: flight), size: size) }
}

struct AirlineMark: View {
    let code: String
    var size: CGFloat = 36

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        Group {
            if let logo = AirlineLogo.of(code) {
                logo.image.resizable().scaledToFit()
                    .frame(width: size * logo.scale, height: size * logo.scale)
                    // Copa's lines are gaps, which are white on its planes.
                    .background(logo.square ? .white : .clear)
                    .clipShape(RoundedRectangle(cornerRadius: logo.square ? size * 0.2 : 0, style: .continuous))
                    .frame(width: size, height: size)
            } else {
                Group {
                    if code.isEmpty { Image(systemName: "airplane").font(.system(size: size * 0.42, weight: .semibold)) } else { Text(code).font(.system(size: size * 0.4, weight: .heavy, design: .rounded)) }
                }
                .foregroundStyle(code.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                .frame(width: size, height: size)
                .background(code.isEmpty ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(AirlineColor.of(code).gradient), in: shape)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The logos in Assets, by airline code, with a white version for dark mode where it's needed. See "Airline logos" in the
/// README for where they're from.
@MainActor enum AirlineLogo {
    /// Drawn as a whole square, so their corners are rounded.
    private static let squares: Set<String> = ["UA", "CM", "NX"]
    /// Names rather than symbols: wider, to be readable.
    private static let names: Set<String> = Set("7C AK AS AZ B6 BE BI BT BX EY FD FZ GR J9 MM NH NK NT QZ SK TR TZ VY W6 W9 WM Z2".split(separator: " ").map(String.init))
    private static var known: [String: Bool] = [:]

    static func of(_ code: String) -> (image: Image, scale: CGFloat, square: Bool)? {
        guard !code.isEmpty else { return nil }
        let there = known[code] ?? (UIImage(named: "Airlines/\(code)") != nil)
        known[code] = there
        guard there else { return nil }
        return (Image("Airlines/\(code)"), names.contains(code) ? 1 : 0.9, squares.contains(code))
    }
}

/// "NH", from its number or its airline's name.
func airlineCode(of f: LoggedFlight) -> String {
    if airline(of: f.number) != nil, let c = f.number.split(separator: " ").first { return String(c) }
    return airlineCode(f.airlineName) ?? ""
}

enum AirlineColor {
    private static let known: [String: UInt32] = [
        "UA": 0x0B3FA8, "AA": 0x36495A, "DL": 0xB5122E, "WN": 0x304CB2, "B6": 0x0A3A8C, "AS": 0x01426A, "HA": 0x5B2A86, "NK": 0x2B2B2B, "F9": 0x1F7A3D, "G4": 0x01579B,
        "AC": 0xD22630, "WS": 0x00857C, "PD": 0x12284C, "BA": 0x1D3F7F, "VS": 0xC8102E, "U2": 0xE65F00, "FR": 0x073590, "EI": 0x007A6C, "LS": 0xC1272D, "AF": 0x0A2A6B, "KL": 0x0088C7, "LH": 0x05164D,
        "EW": 0x97174B, "LX": 0xD5282E, "OS": 0xC4161C, "SN": 0x1A3668, "IB": 0xC30F1B, "VY": 0x8A8D00, "TP": 0x0F8A5F, "AZ": 0x0A5AA8, "SK": 0x0A1E82, "DY": 0xC8102E, "AY": 0x0B1560, "FI": 0x003A7D,
        "BT": 0x7A9A01, "LO": 0x11397E, "W6": 0xB5127F, "A3": 0x1B3F7A, "TK": 0xC70A0C, "PC": 0xC98A00, "LY": 0x0B2B7F, "EK": 0xC01F26, "EY": 0x8A6F3C, "QR": 0x5C0632, "SV": 0x00693C, "WY": 0x8C6A2F,
        "MS": 0x0A2A5E, "ET": 0x0F7B3E, "KQ": 0xB3131B, "SA": 0x0A3A7A, "AI": 0xB01C2E, "6E": 0x101C8A, "SG": 0xC62828, "UK": 0x4B1E5A, "QP": 0xE04E1B, "SQ": 0x16305E, "TR": 0xB89600, "MH": 0x0A2F7A,
        "AK": 0xC8102E, "D7": 0xC8102E, "TG": 0x5B2583, "PG": 0x0B7FAB, "VN": 0x0B5F7A, "VJ": 0xC62026, "GA": 0x006C8C, "PR": 0x0A3A8C, "5J": 0xC79100, "CX": 0x00645A, "UO": 0x5A2D82, "BR": 0x00693C,
        "CI": 0x9D2A63, "JX": 0x5F4632, "CA": 0xB3131B, "MU": 0x1A3C8C, "CZ": 0x0A7ABF, "HU": 0xB3131B, "KE": 0x0F5FA8, "OZ": 0x6D5A4C, "NH": 0x13408E, "JL": 0xB4001E, "MM": 0xB0127A, "GK": 0xD1500F,
        "JQ": 0xD1500F, "QF": 0xC4122F, "VA": 0x8E1537, "NZ": 0x111111, "LA": 0x2A1A7A, "AV": 0xC4122F, "CM": 0x0A4F9C, "AM": 0x0B2343, "Y4": 0x5B1F8A, "VB": 0x2E7D32, "G3": 0xD85A00, "AD": 0x0A3A8C, "AR": 0x2F7DB8,
    ]

    static func of(_ code: String) -> Color {
        if let c = known[code] { return Color(uiColor: UIColor(hex: c)) }
        // Always the same one for an airline that isn't listed.
        let n = code.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        return Color(hue: Double(n % 360) / 360, saturation: 0.55, brightness: 0.55)
    }
}

/// A list in the panel. Its margins are set here: beside the status bar on a closed Duo, a plain list has none.
struct PanelList<Rows: View>: View {
    @ViewBuilder var rows: Rows

    var body: some View {
        List { Group { rows }.listRowInsets(.horizontal, 16).listRowBackground(Color.panel) }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.panel)
            .listSectionSpacing(0)
            // The usual blur at the top would pick up the dark sky beside the panel, so what's up there has a plain background.
            .scrollEdgeEffectHidden(true, for: .top)
            .toolbarBackground(Color.panel, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .panelScroll()
    }
}

/// A heading in the panel, which stays at the top while its rows go by.
struct PanelHeading: View {
    let title: String
    var count: Int?

    init(_ title: String, count: Int? = nil) { self.title = title; self.count = count }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let count { Text(count.formatted()).fontWeight(.regular).monospacedDigit() }
        }
        .panelHeading()
    }
}

extension View {
    func panelHeading() -> some View {
        font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .background(Color.panel)
            .listRowInsets(EdgeInsets())
    }
}

extension Section where Parent == PanelHeading, Content: View, Footer == EmptyView {
    /// A section of the panel.
    init(panel title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { PanelHeading(title) }
    }
}

// MARK: - Flights

struct FlightRow: View {
    let flight: LoggedFlight
    let log: FlightLog
    /// Say the year too, where the list doesn't.
    var year = false
    /// Everything on the left, for a row with buttons of its own beside it.
    var narrow = false
    /// A little smaller, for one that's under its trip.
    var small = false
    @AppStorage("timeFormat") private var timeFormat = "12h"
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        HStack(spacing: narrow || small ? 10 : 12) {
            AirlineBadge(flight: flight, size: small ? 28 : 36)
            VStack(alignment: .leading, spacing: 2) {
                // One piece of text, so that both names shrink alike.
                Text("\(place(flight.from)) \(Text(Image(systemName: "arrow.right")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)) \(place(flight.to))")
                    .font(narrow ? .subheadline.weight(.semibold) : small ? .subheadline.weight(.medium) : .body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if narrow { Text("\(Fmt.dayLongYear(flight.date))\(flight.depMin.map { ", \(Fmt.time($0, twelveHour: timeFormat != "24h"))" } ?? "")").font(.caption).foregroundStyle(.secondary) }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: narrow ? 0 : 4)
            if !narrow { VStack(alignment: .trailing, spacing: 2) {
                Text(year ? Fmt.shortDateYear(flight.date) : Fmt.shortDate(flight.date))
                    .font(small ? .footnote : .subheadline)
                Text(unit.text(log.km(flight)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit() }
        }
        .padding(.vertical, small ? 0 : 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func place(_ code: String) -> String { code.isEmpty ? "Somewhere" : log.airport(code)?.city ?? code }

    private var detail: String {
        [flight.from.isEmpty && flight.to.isEmpty ? "" : "\(flight.from.isEmpty ? "?" : flight.from)–\(flight.to.isEmpty ? "?" : flight.to)", flight.number.isEmpty ? flight.airlineName : flight.number, flight.seat.isEmpty ? "" : "Seat \(flight.seat)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Rows for some flights, each opening its page; swipe or hold to change or delete one.
struct FlightRows: View {
    let flights: [LoggedFlight]
    var year = false
    /// The trip they are, if that's what they're listed for.
    var trip: FlightTrip?
    /// Under their trip's own row, set in from it.
    var under = false
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui

    /// As far in as the trip's name.
    private static let inset: CGFloat = 60

    var body: some View {
        ForEach(flights) { f in
            NavigationLink(value: FlightPage.flight(f.id)) {
                FlightRow(flight: f, log: model.flights.log, year: year, small: under)
                    .padding(.leading, under ? Self.inset : 0)
                    .alignmentGuide(.listRowSeparatorLeading) { under ? Self.inset : $0[.listRowSeparatorLeading] }
            }
            .navigationLinkIndicatorVisibility(.hidden)
            // Closer together than trips are.
            .listRowInsets(.vertical, under ? 5 : nil)
            .listRowSeparator(under ? .hidden : .automatic, edges: .top)
            .listRowSeparator(under && f.id != flights.last?.id ? .hidden : .automatic, edges: .bottom)
            .swipeActions(edge: .trailing) {
                delete(f)
                edit(f).tint(.blue)
            }
            .contextMenu {
                edit(f)
                Button { ui.sheet = .share(.flight(f)) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                if let trip, f.id != trip.id {
                    Button {
                        withAnimation { model.flights.startTrip(at: f.id, true, "Split into two trips") }
                    } label: { Label("Start a new trip here", systemImage: "scissors") }
                }
                Divider()
                delete(f)
            }
        }
    }

    private func edit(_ f: LoggedFlight) -> some View {
        Button { ui.sheet = .edit(f.id) } label: { Label("Edit", systemImage: "pencil") }
    }

    private func delete(_ f: LoggedFlight) -> some View {
        Button(role: .destructive) {
            withAnimation { model.flights.change("Deleted \(f.from) to \(f.to)") { $0.remove([f.id]) } }
        } label: { Label("Delete", systemImage: "trash") }
    }
}

struct FlightList: View {
    enum Grouping: String { case trips, flights }

    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    @AppStorage("flightGrouping") private var grouping = Grouping.trips

    var body: some View {
        @Bindable var ui = ui
        let log = model.flights.log
        // A search looks through flights, not trips.
        let trips = grouping == .trips && ui.search.trimmingCharacters(in: .whitespaces).isEmpty ? trips(log) : nil
        let groups = trips == nil ? groups(log) : []
        PanelList {
            HStack(spacing: 10) {
                SearchField(text: $ui.search, prompt: "Try “longest this year” or “via Oslo”")
                Menu {
                    Picker("Show", selection: $grouping) {
                        Label("Trips", systemImage: "suitcase").tag(Grouping.trips)
                        Label("Every flight", systemImage: "airplane").tag(Grouping.flights)
                    }
                } label: { ListMenuButton(symbol: "square.stack") }
                    .accessibilityLabel("Show \(grouping == .trips ? "trips" : "every flight")")
            }
            .listRowSeparator(.hidden)
            if ui.search.isEmpty { NoticedFlights() }
            ForEach(trips ?? [], id: \.title) { g in
                Section { TripRows(trips: g.trips) } header: { PanelHeading(g.title, count: g.trips.count > 1 ? g.trips.count : nil) }
            }
            if groups.isEmpty, trips?.isEmpty != false {
                ContentUnavailableView(ui.search.isEmpty ? "No flights in \(String(ui.year ?? 0))" : "No flights match", systemImage: "airplane",
                                       description: Text(ui.search.isEmpty ? "" : "Search by place, airline, flight number, plane, seat or date."))
                    .listRowSeparator(.hidden)
            }
            ForEach(groups, id: \.title) { g in
                Section {
                    FlightRows(flights: g.flights, year: !ui.search.isEmpty)
                } header: {
                    PanelHeading(g.title, count: g.flights.count > 1 ? g.flights.count : nil)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// Coming up, on now, then by the year each began.
    private func trips(_ log: FlightLog) -> [(title: String, trips: [FlightTrip])] {
        let all = model.flightTrips.filter { ui.year == nil || $0.years.contains(String(ui.year!)) }
        let flown = all.map { t in t.flights.count { log.flown($0) } }
        func part(_ here: (Int) -> Bool) -> [FlightTrip] { all.indices.filter(here).map { all[$0] } }
        let ahead = part { flown[$0] == 0 }, now = part { flown[$0] > 0 && flown[$0] < all[$0].flights.count }
        let by = Dictionary(grouping: part { flown[$0] == all[$0].flights.count }) { ui.year == nil ? String($0.start.prefix(4)) : String($0.start.prefix(7)) }
        return (now.isEmpty ? [] : [("Now", now)]) + (ahead.isEmpty ? [] : [("Coming up", ahead)])
            + by.sorted { $0.key > $1.key }.map { (ui.year == nil ? $0.key : Fmt.monthYear($0.key + "-01"), $0.value.reversed()) }
    }

    private func groups(_ log: FlightLog) -> [(title: String, flights: [LoggedFlight])] {
        if !ui.search.trimmingCharacters(in: .whitespaces).isEmpty {
            let hits = log.search(ui.search)
            return hits.isEmpty ? [] : [(counted(hits.count, "flight"), hits)]
        }
        let all = log.inOrder.filter { ui.year == nil || $0.date.hasPrefix("\(ui.year!)-") }
        let ahead = all.filter { !log.flown($0) }
        let by = Dictionary(grouping: all.filter { log.flown($0) }) { ui.year == nil ? String($0.date.prefix(4)) : String($0.date.prefix(7)) }
        return (ahead.isEmpty ? [] : [("Coming up", ahead)])
            + by.sorted { $0.key > $1.key }.map { (ui.year == nil ? $0.key : Fmt.monthYear($0.key + "-01"), $0.value.reversed()) }
    }
}

/// Flights the phone noticed, until you've had a look at them.
struct NoticedFlights: View {
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui

    var body: some View {
        let log = model.flights.log
        ForEach(log.unseen) { f in
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 36, height: 36)
                        .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(city(f.from, log)) to \(city(f.to, log))").font(.body.weight(.semibold))
                        Text(log.noticed[f.id] == true ? "\(Fmt.shortDate(f.date)). Your phone went from \(f.from) to \(f.to), so this was added."
                             : "\(Fmt.shortDate(f.date)). It looks like you flew from \(f.from) to \(f.to), so this was added. Check the airports.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Button("That's right") { withAnimation { model.flights.looked(at: f.id) } }
                    Button("Edit") { ui.sheet = .edit(f.id) }
                    Button("Remove", role: .destructive) { withAnimation { model.flights.change("Deleted \(f.from) to \(f.to)") { $0.remove([f.id]) } } }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .listRowSeparator(.hidden)
        }
    }

    private func city(_ code: String, _ log: FlightLog) -> String { log.airport(code)?.city ?? code }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .focused($focused)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 11)
        .frame(minHeight: 38)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

// MARK: - Airports

struct AirportList: View {
    enum Order: String, CaseIterable, Identifiable {
        case trip, visits, recent, name, country
        var id: String { rawValue }
        var label: String {
            switch self {
            case .trip: "Trip"
            case .visits: "Most visited"
            case .recent: "Most recent"
            case .name: "Name"
            case .country: "Country"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    @AppStorage("airportOrder") private var order = Order.trip
    @State private var search = ""

    var body: some View {
        let s = model.flights.stats(year: ui.year)
        let all = matching(s.airports)
        PanelList {
            HStack(spacing: 10) {
                SearchField(text: $search, prompt: "Airport, city or country")
                Menu {
                    Picker("Order", selection: $order) { ForEach(Order.allCases) { Text($0.label).tag($0) } }
                } label: { ListMenuButton(symbol: "arrow.up.arrow.down") }
                .accessibilityLabel("Order: \(order.label)")
            }
            .listRowSeparator(.hidden)
            if order == .trip {
                let known = Dictionary(uniqueKeysWithValues: all.map { ($0.airport.code, $0.airport) })
                ForEach(model.flightTrips.reversed().filter { model.flights.log.flown($0.flights[0]) && (ui.year == nil || $0.years.contains(String(ui.year!))) }) { t in
                    // Where it went: where it set off from is in every one.
                    let away = t.stops.filter { $0.part.away || t.places.contains($0.code) }.filter { known[$0.code] != nil }
                    if !away.isEmpty {
                        Section {
                            ForEach(away) { s in
                                NavigationLink(value: FlightPage.airport(s.code)) { AirportRow(airport: known[s.code]!, part: s.part) }
                                    .navigationLinkIndicatorVisibility(.hidden)
                            }
                        } header: {
                            NavigationLink(value: FlightPage.trip(t.id)) {
                                HStack {
                                    Text(t.title).lineLimit(1)
                                    Spacer()
                                    Text(Fmt.monthYear(t.start)).fontWeight(.regular).foregroundStyle(.secondary)
                                }
                            }
                            .panelHeading()
                        }
                    }
                }
            } else if order == .country {
                let by = Dictionary(grouping: all) { $0.airport.country }
                ForEach(by.sorted { countryName($0.key) < countryName($1.key) }, id: \.key) { c, list in
                    Section {
                        ForEach(list) { row($0) }
                    } header: {
                        NavigationLink(value: FlightPage.country(c)) { FlagLabel(countryName(c), country: c, width: 22, relativeTo: .subheadline) }.panelHeading()
                    }
                }
            } else {
                ForEach(all) { row($0) }
            }
            if all.isEmpty { ContentUnavailableView("No airports match", systemImage: "mappin.slash").listRowSeparator(.hidden) }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func row(_ v: AirportVisits) -> some View {
        NavigationLink(value: FlightPage.airport(v.airport.code)) { AirportRow(visits: v) }
            .navigationLinkIndicatorVisibility(.hidden)
    }

    private func matching(_ all: [AirportVisits]) -> [AirportVisits] {
        let q = search.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let hits = q.isEmpty ? all : all.filter { v in
            "\(v.airport.code) \(v.airport.city) \(v.airport.name) \(countryName(v.airport.country))".folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q)
        }
        switch order {
        case .visits, .trip: return hits
        case .recent: return hits.sorted { $0.last > $1.last }
        case .name, .country: return hits.sorted { $0.airport.city.localizedStandardCompare($1.airport.city) == .orderedAscending }
        }
    }
}

/// The square button beside a search field.
private struct ListMenuButton: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.subheadline.weight(.semibold))
            .frame(width: 38, height: 38)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct AirportRow: View {
    private let a: Airport
    private let what: String
    private let more: String

    /// How often you've been.
    init(visits: AirportVisits) {
        a = visits.airport
        what = counted(visits.flights, "flight")
        more = "since \(visits.first.prefix(4))"
    }

    /// Its part in a trip.
    init(airport: Airport, part: FlightTrip.Stop.Part) { a = airport; what = part.label; more = "" }

    var body: some View {
        HStack(spacing: 12) {
            AirportTile(code: a.code)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.city).font(.body.weight(.semibold)).lineLimit(1)
                FlagLabel(a.name.isEmpty ? countryName(a.country) : a.name, country: a.country).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(what).font(.subheadline).foregroundStyle(more.isEmpty ? .secondary : .primary)
                if !more.isEmpty { Text(more).font(.caption).foregroundStyle(.secondary) }
            }
            .monospacedDigit()
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// An airport's code, as on a luggage tag.
struct CodeTile: View {
    let code: String
    var body: some View {
        Text(code)
            .font(.system(.subheadline, design: .monospaced, weight: .bold))
            .frame(width: 48, height: 36)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
