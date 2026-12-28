import SwiftUI
import HermesCore
import HermesSync

enum FlightSheet: Identifiable {
    case add, calendar, mail, new
    case edit(String)
    case share(FlightShare)
    /// Flights read from a file that was opened with Hermes.
    case review([FoundFlight], String)

    var id: String {
        switch self {
        case .add: "add"
        case .calendar: "calendar"
        case .mail: "mail"
        case .new: "new"
        case .edit(let id): "edit:\(id)"
        case .share(let s): "share:\(s.id)"
        case .review(let f, _): "review:\(f.first?.id ?? "")"
        }
    }
}

struct FlightSheetView: View {
    let sheet: FlightSheet

    var body: some View {
        switch sheet {
        case .add: AddFlightsSheet()
        case .calendar: AddFlightsSheet(start: .calendar)
        case .mail: AddFlightsSheet(start: .mail)
        case .new: FlightForm(target: .new)
        case .edit(let id): FlightForm(target: .edit(id))
        case .share(let s): ShareFlightsSheet(what: s)
        case .review(let found, let from):
            FinderStack { ReviewFlights(found: found, skipped: [], from: from) }
        }
    }
}

// MARK: - One flight, by hand

/// Adds a flight, or changes one. Only where from, where to and the day are needed.
struct FlightForm: View {
    enum Target {
        case new
        case edit(String)
        /// One an import found, before it's added.
        case found(FoundFlight, (LoggedFlight) -> Void)
    }

    let target: Target

    @Environment(FlightsUI.self) private var ui
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var journeys: [[Seg]] = []
    @State private var airline = ""
    @State private var aircraft = ""
    @State private var tail = ""
    @State private var seat = ""
    @State private var cabin: Cabin?
    @State private var reason: FlightReason?
    @State private var code = ""
    @State private var note = ""
    /// Codes typed for airports the app doesn't know, by their name.
    @State private var codes: [String: String] = [:]
    @State private var ready = false
    @FocusState private var planeFocused: Bool

    private var log: FlightLog { model.flights.log }
    private var isNew: Bool { if case .new = target { true } else { false } }
    private var several: Bool { journeys.joined().count > 1 }

    var body: some View {
        NavigationStack {
            Form {
                if isNew { Section { PasteConfirmation(fill: fill) } }
                ForEach(Array(journeys.enumerated()), id: \.element.first?.id) { i, _ in
                    JourneyFields(segs: legs(i), train: false, footer: footer(i), connects: isNew)
                    if i > 0 { Section { Button("Remove this flight", role: .destructive) { withAnimation { _ = journeys.remove(at: i) } } } }
                }
                ForEach(unplaced, id: \.self) { name in
                    Section {
                        LabeledContent("Code for \(name)") {
                            TextField("Like SFO", text: Binding(get: { codes[name] ?? "" }, set: { codes[name] = String($0.uppercased().filter(\.isLetter).prefix(3)) }))
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                                .font(.body.monospaced())
                        }
                    } footer: { Text("Hermes doesn't know this airport yet. Its three letters are on your ticket.") }
                }
                if isNew, journeys.count == 1, let back = wayBack {
                    Section { Button { withAnimation { journeys.append(back) } } label: { Label("Add the flight back", systemImage: "arrow.uturn.backward") } }
                }
                details
                if case .edit(let id) = target {
                    Section {
                        Button("Delete flight", role: .destructive) {
                            model.flights.change("Deleted the flight") { $0.remove([id]) }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Add a flight" : "Flight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(isNew ? "Add" : "Save", action: save).bold().disabled(made == nil) }
            }
        }
        .onAppear(perform: setUp)
        .onChange(of: journeys.first?.first?.number) { _, n in route(for: n ?? "") }
    }

    private var details: some View {
        Section {
            if journeys.joined().contains(where: { HermesCore.airline(of: tidyFlightNumber($0.number)) == nil }) {
                LabeledContent("Airline") { TextField("Optional", text: $airline).textInputAutocapitalization(.words) }
            }
            LabeledContent("Seat") { TextField("Optional", text: $seat).textInputAutocapitalization(.characters).autocorrectionDisabled() }
            Picker("Cabin", selection: $cabin) {
                Text("Not set").tag(Cabin?.none)
                ForEach(Cabin.allCases, id: \.self) { Text($0.label).tag(Cabin?.some($0)) }
            }
            Picker("For", selection: $reason) {
                Text("Not set").tag(FlightReason?.none)
                ForEach(FlightReason.allCases, id: \.self) { Text($0.label).tag(FlightReason?.some($0)) }
            }
            LabeledContent("Plane") {
                TextField("Like Boeing 787-9", text: $aircraft).textInputAutocapitalization(.words).autocorrectionDisabled().focused($planeFocused)
            }
            if planeFocused {
                ForEach(planes, id: \.self) { p in Button(p) { aircraft = p; planeFocused = false }.foregroundStyle(Color.primary) }
            }
            LabeledContent("Registration") { TextField("On the tail, like N12345", text: $tail).textInputAutocapitalization(.characters).autocorrectionDisabled() }
            CodeField(code: $code)
            TextField("Notes", text: $note, axis: .vertical).multilineTextAlignment(.leading).lineLimit(1...6)
        } header: {
            Text("Details")
        } footer: {
            if several { Text("These go on every flight above. You can change each one later.") }
        }
        .multilineTextAlignment(.trailing)
    }

    private var planes: [String] {
        let q = aircraft.lowercased().trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, !aircraftKinds.contains(aircraft) else { return [] }
        let words = q.split(separator: " ")
        return Array(aircraftKinds.filter { k in words.allSatisfy { k.lowercased().contains($0) } }.prefix(5))
    }

    private func legs(_ i: Int) -> Binding<[Seg]> {
        Binding(get: { journeys.indices.contains(i) ? journeys[i] : [] }, set: { if journeys.indices.contains(i) { journeys[i] = $0 } })
    }

    private func footer(_ i: Int) -> String? {
        guard isNew, let made else { return nil }
        let start = journeys.prefix(i).joined().count
        return made.dropFirst(start).prefix(journeys[i].count).contains { f in log.flights.contains { sameFlight($0, f) } } ? "This flight is in your log already." : nil
    }

    // MARK: To and from the log

    private func setUp() {
        guard !ready else { return }
        ready = true
        switch target {
        case .new:
            var s = newSeg(TimeZone.current.identifier)
            s.from.date = Fmt.localDayString(Date())
            s.to.date = s.from.date
            journeys = [[s]]
        case .edit(let id): if let f = log.flights.first(where: { $0.id == id }) { load(f) }
        case .found(let f, _): load(f.flight)
        }
    }

    private func load(_ f: LoggedFlight) {
        func end(_ c: String, _ day: String, _ min: Int?) -> End {
            let a = log.airport(c)
            var e = End(name: a?.label ?? c, tz: a?.tz ?? "UTC", date: day, min: min)
            if let a, HermesCore.airport(code: c) == nil {
                // One you placed yourself keeps where it is.
                e.place = Picked(gid: "", name: a.label, address: "", lat: a.lat, lng: a.lon, city: a.city, kind: .transit, tz: a.tz)
                codes[a.label] = c
            }
            return e
        }
        journeys = [[Seg(id: newSeg("UTC").id, number: f.number, from: end(f.from, f.date, f.depMin), to: end(f.to, f.arrDate ?? f.date, f.arrMin))]]
        airline = f.airline; aircraft = f.aircraft; tail = f.tail; seat = f.seat; cabin = f.cabin; reason = f.reason; code = f.code; note = f.note
    }

    private var wayBack: [Seg]? {
        guard let way = journeys.first, let from = way.first?.from, let to = way.last?.to, !from.name.isEmpty, !to.name.isEmpty else { return nil }
        return returning(way, on: Fmt.addDays(to.date.isEmpty ? from.date : to.date, 7))
    }

    /// A number you've flown before knows where it goes.
    private func route(for number: String) {
        let n = tidyFlightNumber(number)
        guard isNew, HermesCore.airline(of: n) != nil, let first = journeys.first, first.count == 1, first[0].from.name.isEmpty, first[0].to.name.isEmpty,
              let was = log.inOrder.last(where: { $0.number == n }), let a = log.airport(was.from), let b = log.airport(was.to) else { return }
        var s = first[0]
        (s.from.name, s.from.tz, s.from.min) = (a.label, a.tz, was.depMin)
        (s.to.name, s.to.tz, s.to.min) = (b.label, b.tz, was.arrMin)
        journeys[0] = settled([s])
    }

    /// Airports picked from Maps, which don't come with a code.
    private var unplaced: [String] {
        journeys.joined().flatMap { [$0.from, $0.to] }.filter { $0.place != nil && airport(named: $0.name) == nil }.map(\.name).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func place(_ e: End) -> Airport? {
        if let a = airport(named: e.name) { return a }
        if let a = log.airports[e.name] { return a }
        guard let p = e.place, let c = codes[e.name], c.count == 3 else { return nil }
        return HermesCore.airport(code: c) ?? Airport(code: c, city: p.city.isEmpty ? p.name : p.city, tz: p.tz ?? e.tz, country: log.airports[c]?.country ?? countries[e.name] ?? "", lat: p.lat, lon: p.lng)
    }

    @State private var countries: [String: String] = [:]

    private var made: [LoggedFlight]? {
        let segs = Array(journeys.joined())
        guard !segs.isEmpty else { return nil }
        let out = segs.compactMap { s -> LoggedFlight? in
            guard let a = place(s.from), let b = place(s.to), a.code != b.code, !s.from.date.isEmpty else { return nil }
            var f: LoggedFlight = switch target {
            case .new: LoggedFlight(from: "", to: "", date: "")
            case .edit(let id): log.flights.first { $0.id == id } ?? LoggedFlight(from: "", to: "", date: "")
            case .found(let f, _): f.flight
            }
            (f.from, f.to, f.date, f.depMin) = (a.code, b.code, s.from.date, s.from.min)
            f.arrMin = s.to.min
            f.arrDate = s.to.min == nil || s.to.date.isEmpty ? nil : s.to.date
            f.number = tidyFlightNumber(s.number)
            f.airline = HermesCore.airline(of: f.number) == nil ? airline.trimmingCharacters(in: .whitespaces) : ""
            f.aircraft = aircraftName(aircraft); f.tail = tail.trimmingCharacters(in: .whitespaces).uppercased(); f.seat = seat.trimmingCharacters(in: .whitespaces).uppercased()
            f.cabin = cabin; f.reason = reason; f.code = code.trimmingCharacters(in: .whitespaces); f.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            return f
        }
        return out.count == segs.count ? out : nil
    }

    private func save() {
        guard let made else { return }
        let new = journeys.joined().flatMap { [$0.from, $0.to] }.compactMap(place).filter { HermesCore.airport(code: $0.code) == nil }
        if !new.isEmpty { model.flights.change { l in new.forEach { l.airports[$0.code] = $0 } } }
        switch target {
        case .new: model.flights.change(made.count == 1 ? "Added \(made[0].from) to \(made[0].to)" : "Added \(made.count) flights") { $0.flights += made }
            // The globe flies to it.
            if made.count == 1 { ui.year = nil; ui.path = [.flight(made[0].id)] }
        case .edit(let id): model.flights.change { l in
            guard let i = l.flights.firstIndex(where: { $0.id == id }) else { return }
            l.flights[i] = made[0]
            // One the phone noticed is yours now: nothing read later goes over it.
            if made[0].source == .phone { l.flights[i].source = .manual }
            l.noticed[id] = nil
        }
        case .found(_, let done): done(made[0])
        }
        dismiss()
    }

    private func fill(_ text: String) -> (found: Bool, note: String) {
        guard let read = try? readFlightText(text), !read.found.isEmpty else { return (false, "There's no flight in that. You can type it in below.") }
        let first = read.found[0].flight
        load(first)
        for f in read.found.dropFirst() {
            let one = journeys
            load(f.flight)
            journeys = one + journeys
        }
        (airline, seat, code, cabin) = (first.airline, first.seat, first.code, first.cabin)
        return (true, "Filled in \(read.found.count == 1 ? "a flight" : "\(read.found.count) flights"). Check \(read.found.count == 1 ? "it" : "them"), then tap Add.")
    }
}
