import SwiftUI
import HermesCore
import HermesSync

/// The flight form: a new flight (and the one back, if you like), or one you're changing. It also
/// changes trains.
enum FlightTarget: Identifiable, Hashable {
    case edit(String)
    case new(String?)

    var id: String {
        switch self {
        case .edit(let id): "edit:\(id)"
        case .new(let day): "new:\(day ?? "")"
        }
    }
}

struct FlightEditor: View {
    let store: TripStore
    let target: FlightTarget
    /// The flight's card, once saved.
    var onSaved: (Item) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeFormat24) private var h24

    /// Each is a booking of its own; there's more than one only when adding (there and back).
    @State private var journeys: [[Seg]] = []
    @State private var provider = ""
    /// The airline came from the flight number, so it follows it.
    @State private var providerGuessed = true
    @State private var confirmation = ""
    @State private var seat = ""
    @State private var travelers: Set<String> = []
    @State private var cost = ""
    @State private var currency = "USD"
    @State private var ready = false
    @State private var confirmDelete = false

    private var booking: Booking? {
        if case .edit(let id) = target { return store.state.bookings[id] }
        return nil
    }

    private var isNew: Bool { if case .new = target { true } else { false } }
    private var train: Bool { booking?.type == .train }
    private var word: String { train ? "train" : "flight" }

    private var canSave: Bool {
        !journeys.isEmpty && journeys.allSatisfy { $0.contains { !$0.number.isEmpty || !$0.from.name.isEmpty || !$0.to.name.isEmpty } }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isNew && booking == nil {
                    ContentUnavailableView("This \(word) was deleted", systemImage: "trash")
                } else {
                    if isNew { Section { PasteConfirmation(fill: fill) } }
                    ForEach(Array(journeys.enumerated()), id: \.element.first?.id) { i, _ in
                        JourneyFields(segs: legs(i), train: train, footer: landing(i))
                        if i > 0 {
                            Section { Button("Remove this flight", role: .destructive) { withAnimation { _ = journeys.remove(at: i) } } }
                        }
                    }
                    if isNew, journeys.count == 1, let way = journeys.first, wayBack(way) != nil {
                        Section {
                            Button { withAnimation { journeys += [wayBack(way)].compactMap { $0 } } } label: {
                                Label("Add the flight back", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                    bookingSection
                    Section {
                        TravelerPicker(store: store, travelers: $travelers)
                    } header: {
                        Text("Who's on it")
                    } footer: {
                        if store.mode == .server { Text("Only they see the confirmation code and seat.") }
                    }
                    if !isNew {
                        Button("Delete \(word)", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete “\(booking?.title ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete \(word)", role: .destructive, action: delete)
                            }
                    }
                }
            }
            .navigationTitle(isNew ? "New flight" : word.capitalized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: save).bold().disabled(!canSave)
                }
            }
        }
        .onAppear(perform: setUp)
        .onChange(of: journeys) { guessAirline() }
    }

    private var bookingSection: some View {
        Section {
            LabeledContent(train ? "Operator" : "Airline") {
                TextField(train ? "Operator" : "Airline", text: Binding(get: { provider }, set: { provider = $0; providerGuessed = $0.isEmpty }))
            }
            CodeField(code: $confirmation)
            LabeledContent("Seat") {
                TextField("Optional", text: $seat).textInputAutocapitalization(.characters).autocorrectionDisabled()
            }
            if store.can.seeCosts { CostField(cost: $cost, currency: $currency) }
        } header: {
            Text("Booking")
        } footer: {
            if journeys.count > 1 { Text("Both flights get these. The cost goes on the first.") }
        }
        .multilineTextAlignment(.trailing)
    }

    private func legs(_ i: Int) -> Binding<[Seg]> {
        Binding(get: { journeys.indices.contains(i) ? journeys[i] : [] }, set: { if journeys.indices.contains(i) { journeys[i] = $0 } })
    }

    // MARK: Helping it along

    private func setUp() {
        guard !ready else { return }
        ready = true
        currency = store.state.trip.settings?["currency"]?.string ?? "USD"
        if let b = booking {
            journeys = [journeyLegs(b)]
            provider = b.provider
            providerGuessed = b.provider.isEmpty
            confirmation = b.confirmation
            seat = seatKey(b).flatMap { b.details?[$0] } ?? ""
            travelers = Set(b.travelers)
            if let c = b.currency { currency = c }
            cost = CostField.text(b, currency: currency)
        } else if case .new(let day) = target {
            journeys = [[nextFlight(store.state, day: day, viewer: store.memberId)]]
            travelers = store.memberId.isEmpty ? Set(store.state.members.map(\.id)) : [store.memberId]
        }
    }

    private func seatKey(_ b: Booking) -> String? {
        b.details?.keys.sorted().first { ["seat", "seats"].contains($0.lowercased()) }
    }

    private func guessAirline() {
        guard providerGuessed, !train else { return }
        provider = journeys.first?.lazy.compactMap { airline(of: $0.number) }.first ?? ""
    }

    /// The way back on the trip's last day, once there's a way there.
    private func wayBack(_ way: [Seg]) -> [Seg]? {
        guard way.first?.from.name.isEmpty == false, way.last?.to.name.isEmpty == false else { return nil }
        let there = way.last?.to.date ?? ""
        return returning(way, on: max(there, store.state.trip.endDate))
    }

    /// From a confirmation someone pasted.
    private func fill(_ text: String) -> (found: Bool, note: String) {
        let read = readFlights(text, trip: store.state.trip)
        guard !read.journeys.isEmpty else {
            let hotel = readHotel(text, trip: store.state.trip)
            return (false, hotel.checkIn != nil ? "That looks like a hotel. Add it with + and Hotel." : "There's no flight number in that. You can type it in below.")
        }
        journeys = read.journeys.map { legs in
            legs.map { s in
                var s = s
                // No date in it: the first day, like a blank form.
                if s.from.date.isEmpty { s.from.date = store.state.trip.startDate; s.to.date = s.from.date }
                return s
            }
        }
        if !read.confirmation.isEmpty { confirmation = read.confirmation }
        if !read.seat.isEmpty { seat = read.seat }
        providerGuessed = true
        guessAirline()
        let n = read.journeys.joined().count
        let gaps = read.journeys.joined().contains { $0.from.name.isEmpty || $0.to.name.isEmpty || $0.from.min == nil || $0.to.min == nil }
        return (true, "Filled in \(n == 1 ? "a flight" : "\(n) flights"). \(gaps ? "Some of it wasn't clear, so add what's missing." : "Check \(n == 1 ? "it" : "them") against your email, then tap Add.")")
    }

    // MARK: Saving

    /// Where it goes on the calendar, before you save it.
    private func landing(_ i: Int) -> String? {
        let done = made()
        guard done.indices.contains(i) else { return nil }
        let item = done[i].item
        guard let day = item.day, let start = item.startMin else {
            let legs = journeys[i]
            return legs.first?.from.min == nil || legs.last?.to.min == nil
                ? "Set both times to put it on the calendar. Until then it goes to Unplanned."
                : "This is outside the trip's dates, so it goes to Unplanned."
        }
        return "On the calendar \(Fmt.day(day)) at \(Fmt.time(start, twelveHour: !h24))."
    }

    private func made() -> [Journey] {
        var state = store.state
        let who = state.members.map(\.id).filter { travelers.contains($0) }
        let amount = CostField.amount(cost)
        return journeys.enumerated().map { i, segs in
            var b = booking ?? Booking(id: newID("b"), type: .flight, title: "", startDate: "", startTz: "", endDate: "", endTz: "")
            b.provider = provider.trimmingCharacters(in: .whitespaces)
            b.confirmation = confirmation.trimmingCharacters(in: .whitespaces)
            b.travelers = who
            var details = b.details ?? [:]
            let seat = seat.trimmingCharacters(in: .whitespaces)
            details[booking.flatMap(seatKey) ?? "Seat"] = seat.isEmpty ? nil : seat
            b.details = details.isEmpty ? (booking?.details == nil ? nil : [:]) : details
            if i == 0, store.can.seeCosts, booking == nil || cost != CostField.text(b, currency: currency) || amount != nil && currency != b.currency {
                b.costCents = amount.map { toStored($0, currency) }
                if amount != nil { b.currency = currency }
            }
            var j = journey(b, segs: segs, in: state, me: store.memberId, newID: newID, orderKey: newOrderKey())
            j.removed = j.removed.filter(mayDelete)
            state.bookings[j.booking.id] = j.booking
            state.items[j.item.id] = j.item
            if let p = j.place { state.places[p.id] = p }
            return j
        }
    }

    private func save() {
        let done = made()
        store.dispatch(.saveJourneys(done))
        if let first = done.first {
            if isNew { store.show(done.count > 1 ? "Added \(done.count) flights" : "Added “\(first.booking.title)”", undo: true) }
            onSaved(first.item)
        }
        dismiss()
    }

    private func mayDelete(_ id: String) -> Bool {
        store.can.deleteOthers || store.state.items[id]?.createdBy == store.memberId
    }

    private func delete() {
        if let b = booking {
            let cards = store.state.items.values.filter { $0.bookingId == b.id }.map(\.id).filter(mayDelete)
            store.dispatch(.deleteBooking(id: b.id, cards: Set(cards)))
            store.show("Deleted “\(b.title)”", undo: true)
        }
        dismiss()
    }
}
