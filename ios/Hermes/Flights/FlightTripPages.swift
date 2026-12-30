import SwiftUI
import HermesCore
import HermesSync

extension FlightTrip {
    /// "Mar 19 – Apr 4, 2027"
    var when: String { start == end ? Fmt.shortDateYear(start) : Fmt.range(start, end) }
    /// "Mar 19 – Apr 4", where the year is said elsewhere.
    var days: String { start == end ? Fmt.shortDate(start) : start.prefix(7) == end.prefix(7) ? "\(Fmt.shortDate(start))–\(Fmt.dayNumber(end))" : "\(Fmt.shortDate(start)) – \(Fmt.shortDate(end))" }
    var years: Set<String> { Set(flights.map { String($0.date.prefix(4)) }) }
}

extension FlightTrip.Stop.Part {
    var label: String {
        switch self {
        case .start: "Set off"
        case .end: "Landed back"
        case .startAndEnd: "There and back"
        case .stay(let n): n.map { $0 == 0 ? "Same day" : counted($0, "night") } ?? "Stayed"
        case .connection: "Connection"
        case .onward: "Flew on"
        }
    }
    /// Somewhere the trip went, rather than where it began and ended.
    var away: Bool { switch self { case .start, .end, .startAndEnd: false; default: true } }
}

// MARK: - In the list

struct TripRow: View {
    let trip: FlightTrip

    var body: some View {
        HStack(spacing: 12) {
            TripFlag(trip: trip)
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(trip.title).font(.body.weight(.semibold)).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Text(trip.days).font(.subheadline).monospacedDigit().layoutPriority(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(trip.path.joined(separator: " ")).font(.caption.monospaced()).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(counted(trip.flights.count, "flight")).font(.caption).monospacedDigit().layoutPriority(1)
                }
                .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The flag of the country a trip was to: two of them when it was to more than one.
struct TripFlag: View {
    let trip: FlightTrip
    @Environment(AppModel.self) private var model

    var body: some View {
        let to = countries
        ZStack {
            if to.count > 1 {
                CountryFlag(country: to[0], width: 32).offset(x: -8, y: -6)
                // A gap around the one in front, whatever is behind them.
                RoundedRectangle(cornerRadius: 7, style: .continuous).frame(width: 36, height: 28).offset(x: 8, y: 6).blendMode(.destinationOut)
                CountryFlag(country: to[1], width: 32).offset(x: 8, y: 6)
            } else if let c = to.first {
                CountryFlag(country: c)
            } else {
                CodeTile(code: trip.places[0])
            }
        }
        .compositingGroup()
        .frame(width: 48, height: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(to.isEmpty ? trip.places[0] : to.map(countryName).formatted(.list(type: .and)))
    }

    private var countries: [String] {
        let log = model.flights.log
        return trip.places.reduce(into: []) { all, code in
            if let c = log.airport(code)?.country, c.count == 2, !all.contains(c) { all.append(c) }
        }
    }
}

/// Rows for some trips, each opening its page, with its flights under it.
struct TripRows: View {
    let trips: [FlightTrip]
    @Environment(FlightsUI.self) private var ui

    var body: some View {
        ForEach(trips) { t in
            NavigationLink(value: FlightPage.trip(t.id)) { TripRow(trip: t) }
                .navigationLinkIndicatorVisibility(.hidden)
                .listRowInsets(.bottom, 5)
                .listRowSeparator(.hidden, edges: .bottom)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button { ui.deleting = t } label: { Label("Delete", systemImage: "trash") }.tint(.red)
                    Button { ui.rename(t) } label: { Label("Rename", systemImage: "pencil") }.tint(.blue)
                }
                .contextMenu { FlightTripMenu(trip: t, plans: true) }
            FlightRows(flights: t.flights, trip: t, under: true)
        }
    }
}

/// What can be done with a trip: for holding its row, and the button on its page.
struct FlightTripMenu: View {
    let trip: FlightTrip
    /// Offer its plans in Trips, where there's no button for them.
    var plans = false
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui

    var body: some View {
        let trips = model.flightTrips, i = trips.firstIndex { $0.id == trip.id }
        let before = i.flatMap { $0 > 0 ? trips[$0 - 1] : nil }, after = i.flatMap { $0 + 1 < trips.count ? trips[$0 + 1] : nil }
        Button { ui.rename(trip) } label: { Label("Rename…", systemImage: "pencil") }
        if plans, let booked = trip.booked, let ref = model.tripRef(booked) {
            Button { model.openRequest = ref } label: { Label("Open its plans in Trips", systemImage: "suitcase") }
        }
        Section("Not quite one trip?") {
            if let before { Button("Join with \(before.title), \(Fmt.monthYear(before.start))") { join(trip, onto: before) } }
            if let after { Button("Join with \(after.title), \(Fmt.monthYear(after.start))") { join(after, onto: trip) } }
            if trip.flights.count > 1 {
                Menu("Start a new trip at") {
                    ForEach(trip.flights.dropFirst()) { f in
                        Button("\(f.from) to \(f.to), \(Fmt.shortDate(f.date))") {
                            withAnimation { model.flights.startTrip(at: f.id, true, "Split into two trips") }
                        }
                    }
                }
            }
        }
        Button(role: .destructive) { ui.deleting = trip } label: { Label("Delete…", systemImage: "trash") }
    }

    private func join(_ later: FlightTrip, onto earlier: FlightTrip) {
        withAnimation { model.flights.startTrip(at: later.id, false, "Joined two trips") }
    }
}

/// Asks for a trip's new name, and before deleting one.
struct FlightTripQuestions: ViewModifier {
    @Bindable var ui: FlightsUI
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .alert("Rename trip", isPresented: shown($ui.renaming), presenting: ui.renaming) { t in
                TextField("Name", text: $ui.newName)
                Button("Save") { model.flights.rename(t, ui.newName) }
                Button("Cancel", role: .cancel) {}
            } message: { t in Text(t.booked == nil ? "Leave it blank to go by where you went." : "Leave it blank to call it what it's called in Trips.") }
            .alert(ui.deleting.map { "Delete \($0.title)?" } ?? "", isPresented: shown($ui.deleting), presenting: ui.deleting) { t in
                Button("Delete", role: .destructive) { delete(t) }
                Button("Cancel", role: .cancel) {}
            } message: { t in
                Text((t.flights.count == 1 ? "Its flight is" : "Its \(t.flights.count) flights are") + " taken out of your log." + (t.booked == nil ? "" : " Its plans in Trips stay."))
            }
    }

    private func shown(_ t: Binding<FlightTrip?>) -> Binding<Bool> {
        Binding(get: { t.wrappedValue != nil }, set: { if !$0 { t.wrappedValue = nil } })
    }

    private func delete(_ t: FlightTrip) {
        let ids = Set(t.flights.map(\.id))
        withAnimation {
            ui.path.removeAll { page in
                switch page {
                case .trip(let id), .flight(let id): ids.contains(id)
                default: false
                }
            }
            model.flights.change("Deleted \(t.title)") { $0.remove(ids) }
        }
    }
}

// MARK: - Its page

struct FlightTripDetail: View {
    /// One of its flights.
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        let log = model.flights.log
        if let t = model.flightTrips.first(where: { $0.flights.contains { $0.id == id } }) {
            let pictures = model.pictures.on(t)
            PanelList {
                header(t, log)
                if !pictures.isEmpty { PictureStrip(pictures: pictures, named: true) }
                Section(panel: "Airports") {
                    ForEach(t.stops) { s in
                        if let a = log.airport(s.code) {
                            NavigationLink(value: FlightPage.airport(s.code)) { AirportRow(airport: a, part: s.part) }
                                .navigationLinkIndicatorVisibility(.hidden)
                        }
                    }
                }
                Section(panel: "Flights") { FlightRows(flights: t.flights, trip: t) }
                if let booked = t.booked, let ref = model.tripRef(booked) {
                    Button { model.openRequest = ref } label: { Label("Open its plans in Trips", systemImage: "suitcase") }
                }
            }
            .navigationTitle("Trip")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu { FlightTripMenu(trip: t) } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More")
                }
            }
        } else {
            ContentUnavailableView("This trip has no flights left", systemImage: "airplane")
        }
    }

    private func header(_ t: FlightTrip, _ log: FlightLog) -> some View {
        let s = log.stats(of: t.flights), days = Fmt.daysBetween(t.start, t.end) + 1
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.title2.bold())
                Text(t.when).font(.subheadline).foregroundStyle(.secondary)
            }
            Figures(items: [(days.formatted(), days == 1 ? "day" : "days"), (s.count.formatted(), s.count == 1 ? "flight" : "flights"), (unit.short(s.km), "flown"), (airTime(s.minutes), "in the air")])
        }
        .listRowSeparator(.hidden)
    }
}

// MARK: - Airports by trip

/// An airport's code, over your picture of it if there is one.
struct AirportTile: View {
    let code: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if let p = model.pictures.of(code).first {
            PictureView(file: model.pictures.file(p), side: 160)
                .frame(width: 48, height: 36)
                .overlay {
                    ZStack {
                        Color.black.opacity(0.32)
                        Text(code).font(.system(.subheadline, design: .monospaced, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        } else {
            CodeTile(code: code)
        }
    }
}
