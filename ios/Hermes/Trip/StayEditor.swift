import SwiftUI
import HermesCore
import HermesSync

/// The hotel editor: the one you tapped above a day, or a new one starting that night.
enum StayTarget: Identifiable, Hashable {
    case edit(String)
    case new(String)

    var id: String {
        switch self {
        case .edit(let id): "edit:\(id)"
        case .new(let day): "new:\(day)"
        }
    }
}

struct StayEditor: View {
    let store: TripStore
    let target: StayTarget

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeFormat24) private var h24

    @State private var title = ""
    @State private var city = ""
    @State private var checkIn = ""
    @State private var checkOut = ""
    @State private var checkInMin = 15 * 60
    @State private var checkOutMin = 11 * 60
    @State private var provider = ""
    @State private var confirmation = ""
    @State private var travelers: Set<String> = []
    @State private var cost = ""
    @State private var currency = "USD"
    @State private var hasCancelBy = false
    @State private var cancelBy = ""
    @State private var placeId: String?
    @State private var ready = false
    @State private var confirmDelete = false
    @FocusState private var titleFocused: Bool

    private var booking: Booking? {
        if case .edit(let id) = target { return store.state.bookings[id] }
        return nil
    }

    private var isNew: Bool { if case .new = target { true } else { false } }
    /// Only the people on a booking may see its code or change it (the server's rule too).
    private var mine: Bool { booking.map { $0.travelers.isEmpty || $0.travelers.contains(store.memberId) } ?? true }
    private var canEdit: Bool { store.can.edit && (isNew || store.can.editBookings && mine) }
    private var nights: Int { Fmt.daysBetween(checkIn, checkOut) }
    private var place: Place? { placeId.flatMap { store.state.places[$0] } }

    var body: some View {
        NavigationStack {
            Form {
                if !isNew && booking == nil {
                    ContentUnavailableView("This hotel was deleted", systemImage: "trash")
                } else {
                    fields.disabled(!canEdit)
                    if let place, !isNew { placeSection(place) }
                    if let details = booking?.details, !details.isEmpty, mine {
                        Section("Details") {
                            ForEach(details.sorted { $0.key < $1.key }, id: \.key) { LabeledContent($0.key, value: $0.value) }
                        }
                    }
                    if !isNew && canEdit {
                        Button("Delete hotel", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete “\(title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete hotel", role: .destructive) {
                                if let booking {
                                    store.dispatch(.deleteBooking(id: booking.id))
                                    store.show("Deleted “\(booking.title)”", undo: true)
                                }
                                dismiss()
                            }
                        } message: {
                            Text("Plans on those days stay.")
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New hotel" : "Hotel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if canEdit {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isNew ? "Add" : "Save", action: save)
                            .bold()
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        .onAppear(perform: setUp)
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Hotel name", text: $title)
                .font(.title3)
                .focused($titleFocused)
            TextField("City", text: $city)
        }

        Section {
            // Trip dates are calendar days, held as UTC midnights: the date pickers read them in UTC.
            row("Check in", date: dateBinding($checkIn, moved: checkInMoved), minutes: $checkInMin)
            row("Check out", date: dateBinding($checkOut, moved: checkOutMoved), minutes: $checkOutMin)
        } footer: {
            Text(nights == 1 ? "1 night" : "\(nights) nights")
        }

        Section("Booking") {
            LabeledContent("Booked with") { TextField("Site or hotel", text: $provider) }
            if mine {
                LabeledContent("Confirmation") {
                    TextField("Code", text: $confirmation)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                }
            } else {
                LabeledContent("Confirmation") { Label("Private", systemImage: "lock.fill").foregroundStyle(.secondary) }
            }
            if store.can.seeCosts {
                LabeledContent("Cost") {
                    HStack {
                        TextField("Total", text: $cost).keyboardType(.decimalPad)
                        Menu(currency) { ForEach(popularCurrencies, id: \.self) { c in Button(c) { currency = c } } }
                            .fixedSize()
                    }
                }
            }
            Toggle("Free cancellation", isOn: $hasCancelBy.animation()).tint(.switchOn)
            if hasCancelBy {
                DatePicker("Until", selection: dateBinding($cancelBy), displayedComponents: .date)
                    .environment(\.timeZone, Self.utc)
            }
        }
        .multilineTextAlignment(.trailing)

        Section {
            HStack(spacing: 10) {
                ForEach(store.state.members) { m in
                    let on = travelers.contains(m.id)
                    Button {
                        if on { travelers.remove(m.id) } else { travelers.insert(m.id) }
                    } label: {
                        Avatar(member: m, size: 32).opacity(on ? 1 : 0.3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(m.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        } header: {
            Text("Who's staying")
        } footer: {
            if store.mode == .server { Text("Only they see the confirmation code.") }
        }
    }

    private func row(_ label: String, date: Binding<Date>, minutes: Binding<Int>) -> some View {
        HStack {
            DatePicker(label, selection: date, displayedComponents: .date)
                .environment(\.timeZone, Self.utc)
            DatePicker("\(label) time", selection: Binding(get: { PlanDetailView.date(minutes: minutes.wrappedValue) },
                                                           set: { minutes.wrappedValue = PlanDetailView.minutes($0) }),
                       displayedComponents: .hourAndMinute)
                .labelsHidden()
        }
    }

    private func placeSection(_ place: Place) -> some View {
        Section("Place") {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                Text(place.address ?? [place.area, place.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button { openInMaps(place) } label: { Label("Open in Maps", systemImage: "map") }
            if canEdit { Button("Not this place", role: .destructive) { placeId = nil } }
        }
    }

    // MARK: Dates

    private static let utc = TimeZone(identifier: "UTC")!

    private func dateBinding(_ day: Binding<String>, moved: @escaping (String) -> Void = { _ in }) -> Binding<Date> {
        Binding(get: { Fmt.date(day.wrappedValue) ?? Date() }, set: { d in
            let old = day.wrappedValue
            day.wrappedValue = Fmt.dayString(d)
            moved(old)
        })
    }

    /// Moving the check-in keeps the number of nights.
    private func checkInMoved(from old: String) {
        checkOut = Fmt.addDays(checkIn, max(1, Fmt.daysBetween(old, checkOut)))
    }

    private func checkOutMoved(from old: String) {
        if checkOut <= checkIn { checkIn = Fmt.addDays(checkOut, -1) }
    }

    // MARK: Loading and saving

    private func setUp() {
        guard !ready else { return }
        ready = true
        currency = store.state.trip.settings?["currency"]?.string ?? "USD"
        switch target {
        case .new(let day):
            checkIn = day
            checkOut = freeUntil(day)
            city = cityFor(store.state, day: day)
            cancelBy = Fmt.addDays(day, -1)
            travelers = Set(store.state.members.map(\.id))
            titleFocused = true
        case .edit:
            guard let b = booking else { return }
            title = b.title
            city = b.city ?? ""
            checkIn = b.startDate
            checkOut = b.endDate
            checkInMin = b.startTime.flatMap(parseTime) ?? checkInMin
            checkOutMin = b.endTime.flatMap(parseTime) ?? checkOutMin
            provider = b.provider
            confirmation = b.confirmation
            travelers = Set(b.travelers)
            if let c = b.currency { currency = c }
            cost = costText(b)
            hasCancelBy = b.cancelBy?.isEmpty == false
            cancelBy = b.cancelBy.map { String($0.prefix(10)) }.flatMap { $0.isEmpty ? nil : $0 } ?? Fmt.addDays(b.startDate, -1)
            placeId = b.placeId
        }
    }

    private func costText(_ b: Booking) -> String {
        guard let c = b.costCents else { return "" }
        let cur = b.currency ?? currency
        return String(format: noMinor(cur) ? "%.0f" : "%.2f", fromStored(c, cur))
    }

    /// Until the next hotel, or the end of the trip.
    private func freeUntil(_ day: String) -> String {
        let next = hotels(store.state).map(\.startDate).filter { $0 > day }.min()
        return max(Fmt.addDays(day, 1), min(next ?? store.state.trip.endDate, store.state.trip.endDate))
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let town = city.trimmingCharacters(in: .whitespaces)
        let amount = Double(cost.replacingOccurrences(of: ",", with: "."))
        let who = store.state.members.map(\.id).filter { travelers.contains($0) }
        let new = (in: checkIn, out: checkOut, inTime: Fmt.time(checkInMin, twelveHour: false), outTime: Fmt.time(checkOutMin, twelveHour: false),
                   provider: provider.trimmingCharacters(in: .whitespaces), code: confirmation.trimmingCharacters(in: .whitespaces),
                   cancel: hasCancelBy ? cancelBy : nil, currency: currency, place: placeId)
        if let b = booking {
            let seesCosts = store.can.seeCosts, costChanged = cost != costText(b) || (amount != nil && currency != b.currency)
            let hadTimes = (b.startTime != nil, b.endTime != nil)
            store.dispatch(.updateBooking(id: b.id) { b in
                b.title = name
                b.city = town.isEmpty ? nil : town
                b.startDate = new.in
                b.endDate = new.out
                // A hotel that had no times keeps none unless you set them.
                if hadTimes.0 || new.inTime != "15:00" { b.startTime = new.inTime }
                if hadTimes.1 || new.outTime != "11:00" { b.endTime = new.outTime }
                b.provider = new.provider
                b.confirmation = new.code
                b.travelers = who
                if (b.cancelBy.map { String($0.prefix(10)) }) != new.cancel { b.cancelBy = new.cancel }
                b.placeId = new.place
                if seesCosts && costChanged {
                    b.costCents = amount.map { toStored($0, new.currency) }
                    b.currency = amount == nil ? b.currency : new.currency
                }
            })
        } else {
            let known = store.state.places.values.first { $0.name.lowercased() == name.lowercased() }
            let made = known == nil ? Place(id: newID("p"), name: name, city: town.isEmpty ? "Anywhere" : town) : nil
            let tz = zoneOf(store.state, day: checkIn)
            store.dispatch(.addStay(
                Booking(id: newID("b"), type: .hotel, title: name, provider: new.provider, confirmation: new.code,
                        startDate: new.in, startTime: new.inTime, startTz: tz, endDate: new.out, endTime: new.outTime, endTz: tz,
                        city: town.isEmpty ? nil : town, placeId: known?.id ?? made?.id,
                        costCents: amount.map { toStored($0, new.currency) }, currency: amount == nil ? nil : new.currency,
                        cancelBy: new.cancel, travelers: who),
                place: made))
        }
        dismiss()
    }
}
