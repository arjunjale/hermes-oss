import MapKit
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
    /// Hotels that match the name, and the one picked.
    @State private var hits: [MapSearch.Hit] = []
    @State private var picked: MapSearch.Hit?
    /// The name came from a confirmation.
    @State private var pasted = false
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
    private var canEdit: Bool { store.can.edit && store.can.editBookings && mine }
    private var nights: Int { Fmt.daysBetween(checkIn, checkOut) }
    private var place: Place? { placeId.flatMap { store.state.places[$0] } }

    var body: some View {
        NavigationStack {
            Form {
                if !isNew && booking == nil {
                    ContentUnavailableView("This hotel was deleted", systemImage: "trash")
                } else {
                    if isNew { Section { PasteConfirmation(fill: fill) } }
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
        .task(id: title) { await search() }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Hotel name", text: $title)
                .font(.title3)
                .autocorrectionDisabled()
                .focused($titleFocused)
            if titleFocused && picked == nil {
                ForEach(hits) { h in
                    Button { pick(h) } label: {
                        HStack(spacing: 10) {
                            KindBadge(kind: .stay, size: 24)
                            VStack(alignment: .leading) {
                                Text(h.name).foregroundStyle(Color.primary)
                                if !h.detail.isEmpty { Text(h.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                    }
                }
            }
            TextField("City", text: $city)
        } footer: {
            if let a = picked?.address { Text(a) }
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
                CodeField(code: $confirmation)
            } else {
                LabeledContent("Confirmation") { Label("Private", systemImage: "lock.fill").foregroundStyle(.secondary) }
            }
            if store.can.seeCosts { CostField(cost: $cost, currency: $currency) }
            Toggle("Free cancellation", isOn: $hasCancelBy.animation()).tint(.switchOn)
            if hasCancelBy {
                DatePicker("Until", selection: dateBinding($cancelBy), displayedComponents: .date)
                    .environment(\.timeZone, Self.utc)
            }
        }
        .multilineTextAlignment(.trailing)

        Section {
            TravelerPicker(store: store, travelers: $travelers)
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

    // MARK: Finding the hotel

    /// Hotels by that name, near where the trip is that night.
    private func search() async {
        let text = title.trimmingCharacters(in: .whitespaces)
        if let picked, picked.name != text { self.picked = nil }
        guard titleFocused, picked == nil, text.count >= 3, text != booking?.title else { hits = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let found = await MapSearch.hotels(text, near: nearby)
        guard !Task.isCancelled else { return }
        // A pasted name that's exactly one on the map is that one.
        if pasted {
            pasted = false
            if var same = found.first(where: { plain($0.name) == plain(text) }) {
                same.name = text // the map may shout it: "HOTEL GRANVIA KYOTO"
                return pick(same)
            }
        }
        hits = found
    }

    private func plain(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }

    /// Somewhere the trip is around those days: a plan with a place, else another hotel.
    private var nearby: CLLocationCoordinate2D? {
        let s = store.state
        let plans = s.items.values.filter { $0.day.map { $0 >= checkIn && $0 <= checkOut } == true && $0.kind != .transit }.sorted { ($0.day ?? "", $0.id) < ($1.day ?? "", $1.id) }
        let ids = plans.compactMap(\.placeId) + hotels(s).sorted { abs(Fmt.daysBetween($0.startDate, checkIn)) < abs(Fmt.daysBetween($1.startDate, checkIn)) }.compactMap(\.placeId)
        return ids.lazy.compactMap { s.places[$0] }.compactMap { p in
            p.lat.flatMap { lat in p.lng.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } }
        }.first
    }

    private func pick(_ h: MapSearch.Hit) {
        picked = h
        title = h.name
        placeId = nil
        hits = []
        titleFocused = false
        Task {
            let h = await MapSearch.inEnglish(h)
            guard picked?.id == h.id else { return }
            picked = h
            city = town(city: h.city, region: h.region)
        }
    }

    /// From a confirmation someone pasted.
    private func fill(_ text: String) -> (found: Bool, note: String) {
        let trip = store.state.trip
        let read = readHotel(text, trip: trip)
        guard read.checkIn != nil || !read.name.isEmpty else {
            return (false, readFlights(text, trip: trip).journeys.isEmpty ? "There's no hotel or dates in that. You can type them in below." : "That looks like a flight. Add it with + and Flight.")
        }
        if let a = read.checkIn, let b = read.checkOut {
            checkIn = a
            checkOut = b
            cancelBy = Fmt.addDays(a, -1)
            city = cityFor(store.state, day: a)
        }
        if !read.city.isEmpty { city = read.city }
        if let m = read.checkInMin { checkInMin = m }
        if let m = read.checkOutMin { checkOutMin = m }
        if !read.confirmation.isEmpty { confirmation = read.confirmation }
        if !read.provider.isEmpty { provider = read.provider }
        if !read.name.isEmpty {
            title = read.name
            pasted = true
            titleFocused = true // brings up the places it could be
        }
        let missing = [read.name.isEmpty ? "the name" : nil, read.checkIn == nil ? "the dates" : nil].compactMap { $0 }
        return (true, missing.isEmpty ? "Filled in. Check it against your email, then tap Add." : "Filled in, except \(missing.joined(separator: " and ")).")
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
            cost = CostField.text(b, currency: currency)
            hasCancelBy = b.cancelBy?.isEmpty == false
            cancelBy = b.cancelBy.map { String($0.prefix(10)) }.flatMap { $0.isEmpty ? nil : $0 } ?? Fmt.addDays(b.startDate, -1)
            placeId = b.placeId
        }
    }

    /// Until the next hotel, or the end of the trip.
    private func freeUntil(_ day: String) -> String {
        let next = hotels(store.state).map(\.startDate).filter { $0 > day }.min()
        return max(Fmt.addDays(day, 1), min(next ?? store.state.trip.endDate, store.state.trip.endDate))
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let town = city.trimmingCharacters(in: .whitespaces)
        let amount = CostField.amount(cost)
        let old = booking
        let found = old == nil || picked != nil ? place(name, town) : nil
        var b = old ?? Booking(id: newID("b"), type: .hotel, title: "", startDate: "", startTz: "", endDate: "", endTz: "")
        b.title = name
        b.city = town.isEmpty ? nil : town
        b.startDate = checkIn
        b.endDate = checkOut
        // A hotel that had no times keeps none unless you set them.
        if old == nil || old?.startTime != nil || checkInMin != 15 * 60 { b.startTime = Fmt.time(checkInMin, twelveHour: false) }
        if old == nil || old?.endTime != nil || checkOutMin != 11 * 60 { b.endTime = Fmt.time(checkOutMin, twelveHour: false) }
        if let tz = picked?.tz ?? (old == nil ? zoneOf(store.state, day: checkIn) : nil) { (b.startTz, b.endTz) = (tz, tz) }
        b.provider = provider.trimmingCharacters(in: .whitespaces)
        b.confirmation = confirmation.trimmingCharacters(in: .whitespaces)
        b.travelers = store.state.members.map(\.id).filter { travelers.contains($0) }
        let cancel = hasCancelBy ? cancelBy : nil
        if (b.cancelBy.map { String($0.prefix(10)) }) != cancel { b.cancelBy = cancel }
        b.placeId = found?.id ?? placeId
        if store.can.seeCosts, cost != (old.map { CostField.text($0, currency: currency) } ?? "") || amount != nil && currency != old?.currency {
            b.costCents = amount.map { toStored($0, currency) }
            if amount != nil { b.currency = currency }
        }
        store.dispatch(.addStay(b, place: found))
        if isNew { store.show("Added “\(name)”", undo: true) }
        dismiss()
    }

    /// The hotel's place: the trip's own by that name, or a new one; with its address if you picked it.
    private func place(_ name: String, _ town: String) -> Place {
        var p = store.state.places.values.first { $0.name.lowercased() == name.lowercased() } ?? Place(id: newID("p"), name: name, city: town.isEmpty ? "Anywhere" : town)
        if let h = picked, p.lat == nil {
            p.lat = h.lat
            p.lng = h.lng
            p.address = h.address
            p.tz = h.tz
        }
        return p
    }
}
