import SwiftUI
import MapKit
import HermesCore
import HermesSync

/// One plan, opened: everything about it, editable where you're allowed. The inspector beside
/// the board when open, a sheet on the closed phone, the second page when half open.
struct PlanDetailView: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let itemId: String

    @Environment(\.timeFormat24) private var h24
    @State private var confirmDelete = false

    private var item: Item? { store.state.items[itemId] }
    private var canEdit: Bool { store.can.edit }

    var body: some View {
        if let item {
            content(item)
        } else {
            ContentUnavailableView("This plan was deleted", systemImage: "trash")
                .onAppear { if ui.selected == itemId { ui.select(nil) } }
        }
    }

    private func content(_ item: Item) -> some View {
        let booking = item.bookingId.flatMap { store.state.bookings[$0] }
        let place = item.placeId.flatMap { store.state.places[$0] }
        // A flight or train is its booking: that comes first, and "Transit" says nothing it doesn't.
        let ride = booking?.type == .flight || booking?.type == .train
        return Form {
            Section {
                HStack(spacing: 12) {
                    KindBadge(kind: item.kind, symbol: symbolFor(item, booking: booking), size: 34)
                    TextField("Title", text: bind(item, "title", \.title), axis: .vertical)
                        .font(.title3.weight(.semibold))
                        .disabled(!canEdit)
                }
                if canEdit && !ride {
                    Picker("Category", selection: Binding(get: { item.kind }, set: { k in store.dispatch(.update(id: itemId) { $0.kind = k }) })) {
                        ForEach(Kind.ordered, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                }
            }
            .listRowBackground(item.kind == .note ? nil : item.kind.color.opacity(0.12))

            if let booking, ride { BookingSection(store: store, booking: booking) }

            whenSection(item)

            if let place { placeSection(place, item: item) }

            if let booking { if !ride { BookingSection(store: store, booking: booking) } }
            else if canEdit && item.kind != .note {
                Section {
                    Button { addBooking(item) } label: { Label("Add booking details", systemImage: "ticket") }
                }
            }

            Section("Notes") {
                TextField("Add notes", text: bind(item, "notes", { $0.notes ?? "" }, set: { $0.notes = $1.isEmpty ? nil : $1 }), axis: .vertical)
                    .lineLimit(3...12)
                    .disabled(!canEdit)
            }

            Section {
                HStack {
                    TextField("Link", text: bind(item, "link", { $0.link ?? "" }, set: { $0.link = $1.isEmpty ? nil : $1 }))
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disabled(!canEdit)
                    if let s = item.link, let url = URL(string: s), url.scheme?.hasPrefix("http") == true {
                        Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                    }
                }
                if store.can.seeCosts { CostRow(store: store, item: item) }
            }

            votesSection(item)

            if store.can.seeAttachments {
                AttachmentsSection(store: store, item: item)
            }

            if item.isScheduled { connectionsSection(item) }

            if canEdit && !item.locked {
                Section {
                    if item.day != nil {
                        Button { store.dispatch(.unschedule(id: itemId)) } label: {
                            Label("Move to Unplanned", systemImage: "tray.and.arrow.down")
                        }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete plan", systemImage: "trash") }
                }
            }
        }
        .navigationTitle(ride ? booking?.type.label ?? "" : item.kind.label)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete “\(item.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                ui.select(nil)
                store.dispatch(.delete(id: itemId))
            }
        } message: {
            Text("Undo brings it back.")
        }
    }

    // MARK: When

    @ViewBuilder
    private func whenSection(_ item: Item) -> some View {
        let days = Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate)
        Section {
            if item.locked {
                LabeledContent("When") {
                    if let d = item.day, let s = item.startMin {
                        Text("\(Fmt.day(d)), \(Fmt.time(s, twelveHour: !h24))–\(Fmt.time(s + item.durationMin, twelveHour: !h24))")
                    }
                }
                Label("Booked: its time is fixed.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if canEdit {
                    Button("Unlock time") { store.dispatch(.update(id: itemId) { $0.locked = false }) }
                        .font(.footnote)
                }
            } else {
                Picker("Day", selection: Binding(
                    get: { item.isScheduled ? item.day! : "" },
                    set: { d in
                        if d.isEmpty { store.dispatch(.unschedule(id: itemId)) }
                        else { store.dispatch(.move(id: itemId, day: d, startMin: item.startMin ?? 10 * 60)) }
                    })) {
                    Text("Unplanned").tag("")
                    ForEach(days, id: \.self) { Text(Fmt.day($0)).tag($0) }
                    if let d = item.day, !days.contains(d) { Text(Fmt.day(d) + " (not in trip)").tag(d) }
                }
                .disabled(!canEdit)
                if item.isScheduled {
                    DatePicker("Starts", selection: Binding(
                        get: { Self.date(minutes: item.startMin ?? 0) },
                        set: { v in store.dispatch(.move(id: itemId, day: item.day!, startMin: Self.minutes(v))) }),
                               displayedComponents: .hourAndMinute)
                        .disabled(!canEdit)
                }
                Picker("Takes", selection: Binding(get: { item.durationMin }, set: { v in
                    store.dispatch(.update(id: itemId) { $0.durationMin = v })
                })) {
                    ForEach(Self.durations(including: item.durationMin), id: \.self) { Text(Fmt.duration($0)).tag($0) }
                }
                .disabled(!canEdit)
            }
            if let hours = item.placeId.flatMap({ store.state.places[$0]?.hours }), let d = item.day, let s = item.startMin,
               openFor(hours, day: d, start: s, duration: item.durationMin) == false {
                Label("It may be closed then (\(hoursLabel(hours, day: d))).", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("When")
        }
    }

    static func durations(including v: Int) -> [Int] {
        var list = [15, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 480, 600, 720]
        if !list.contains(v) { list.append(v); list.sort() }
        return list
    }

    static func date(minutes: Int) -> Date {
        var c = DateComponents()
        c.year = 2000; c.month = 1; c.day = 1
        c.hour = minutes / 60; c.minute = minutes % 60
        return Calendar.current.date(from: c) ?? Date()
    }

    static func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    // MARK: Place

    private func placeSection(_ place: Place, item: Item) -> some View {
        Section("Place") {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).font(.body.weight(.medium))
                if let a = place.address { Text(a).font(.footnote).foregroundStyle(.secondary) }
                else if !place.city.isEmpty { Text([place.area, place.city].compactMap { $0 }.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary) }
            }
            if let lat = place.lat, let lng = place.lng {
                Map(initialPosition: .region(MKCoordinateRegion(center: .init(latitude: lat, longitude: lng),
                                                                latitudinalMeters: 900, longitudinalMeters: 900))) {
                    Marker(place.name, systemImage: item.kind.symbol, coordinate: .init(latitude: lat, longitude: lng))
                        .tint(item.kind.color)
                }
                .frame(height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .allowsHitTesting(false)
            }
            if let d = item.day, let hours = place.hours {
                LabeledContent("Open", value: hoursLabel(hours, day: d))
            }
            Button {
                openInMaps(place)
            } label: {
                Label("Open in Maps", systemImage: "map")
            }
        }
    }

    // MARK: Votes

    private func votesSection(_ item: Item) -> some View {
        Section {
            HStack {
                let mine = item.votes.contains(store.memberId)
                Button {
                    store.dispatch(.vote(id: itemId, memberId: store.memberId))
                } label: {
                    Label(mine ? "You're in" : "I'm in", systemImage: mine ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .disabled(!store.can.vote || store.memberId.isEmpty)
                Spacer()
                AvatarStack(members: item.votes.compactMap { store.state.member($0) }, size: 22)
            }
        } header: {
            Text("Votes")
        }
    }

    // MARK: Connections

    private func connectionsSection(_ item: Item) -> some View {
        let model = dayModel(store.state, day: item.day!)
        let seq = model.placed.map(\.item).filter { $0.kind != .note }
        let i = seq.firstIndex { $0.id == item.id }
        let prev = i.flatMap { $0 > 0 ? seq[$0 - 1] : nil }
        let next = i.flatMap { $0 + 1 < seq.count ? seq[$0 + 1] : nil }
        return Section("Getting there") {
            if let prev { legRow(from: prev, to: item, gap: model.gaps.first { $0.fromId == prev.id && $0.toId == item.id }) }
            if let next { legRow(from: item, to: next, gap: model.gaps.first { $0.fromId == item.id && $0.toId == next.id }) }
            if prev == nil && next == nil { Text("Nothing else this day.").foregroundStyle(.secondary) }
        }
    }

    private func legRow(from a: Item, to b: Item, gap: Gap?) -> some View {
        let travel = travelBetween(store.state, a, b)
        return Button { ui.leg = LegTarget(from: a.id, to: b.id) } label: {
            HStack {
                Image(systemName: travel?.mode.symbol ?? "arrow.down")
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(a.title) → \(b.title)").lineLimit(1)
                    HStack(spacing: 4) {
                        if let travel { Text("\(Fmt.duration(travel.minutes)) \(travel.mode.label) · \(sourceLabel(travel))") }
                        else { Text("No travel time yet") }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let gap, gap.warn {
                        Text("Short \(Fmt.duration(gap.short)) · leave by \(Fmt.time(gap.leaveBy, twelveHour: !h24))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
    }

    private func sourceLabel(_ t: Travel) -> String { t.source.label }

    // MARK: Editing helpers

    /// A text binding that edits one field of the plan; typing coalesces into one undo step.
    private func bind(_ item: Item, _ field: String, _ get: @escaping (Item) -> String,
                      set: @escaping @Sendable (inout Item, String) -> Void) -> Binding<String> {
        Binding(get: { store.state.items[itemId].map(get) ?? "" },
                set: { v in store.dispatch(.update(id: itemId, coalesce: "\(field):\(itemId)") { set(&$0, v) }) })
    }

    private func bind(_ item: Item, _ field: String, _ path: WritableKeyPath<Item, String> & Sendable) -> Binding<String> {
        bind(item, field, { $0[keyPath: path] }, set: { $0[keyPath: path] = $1 })
    }

    private func addBooking(_ item: Item) {
        let type: BookingType = switch item.kind {
        case .food: .restaurant
        case .stay: .hotel
        case .transit: .train
        default: .ticket
        }
        let day = item.day ?? store.state.trip.startDate
        let tz = zoneOf(store.state, day: day)
        let start = item.startMin.map { Fmt.time($0, twelveHour: false) }
        let end = item.endMin.map { Fmt.time($0, twelveHour: false) }
        let b = Booking(id: newID("b"), type: type, title: item.title, startDate: day, startTime: start, startTz: tz,
                        endDate: day, endTime: end, endTz: tz, placeId: item.placeId,
                        travelers: store.memberId.isEmpty ? [] : [store.memberId])
        store.dispatch(.addBooking(itemId: itemId, booking: b))
    }
}

@MainActor
func openInMaps(_ place: Place) {
    var c = URLComponents(string: "https://maps.apple.com/")!
    if let lat = place.lat, let lng = place.lng {
        c.queryItems = [.init(name: "ll", value: "\(lat),\(lng)"), .init(name: "q", value: place.name)]
    } else {
        c.queryItems = [.init(name: "q", value: [place.name, place.address ?? place.city].joined(separator: ", "))]
    }
    if let url = c.url { UIApplication.shared.open(url) }
}

/// Cost in the plan's currency (stored in minor units, except zero-decimal currencies).
struct CostRow: View {
    let store: TripStore
    let item: Item
    @State private var text = ""
    @FocusState private var focused: Bool

    private var currency: String { item.currency ?? store.state.trip.settings?["currency"]?.string ?? "USD" }

    var body: some View {
        HStack {
            Text("Cost")
            Spacer()
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .frame(maxWidth: 120)
                .disabled(!store.can.edit)
                .onSubmit(save)
                .onChange(of: focused) { if !focused { save() } }
            Menu(currency) {
                ForEach(popularCurrencies, id: \.self) { code in
                    Button(code) { store.dispatch(.update(id: item.id) { $0.currency = code }) }
                }
            }
            .disabled(!store.can.edit)
        }
        .onAppear { text = item.costCents.map { String(format: noMinor(currency) ? "%.0f" : "%.2f", fromStored($0, currency)) } ?? "" }
    }

    private func save() {
        let v = Double(text.replacingOccurrences(of: ",", with: "."))
        let cur = currency
        store.dispatch(.update(id: item.id, coalesce: "cost:\(item.id)") {
            $0.costCents = v.map { toStored($0, cur) }
            if $0.currency == nil, v != nil { $0.currency = cur }
        })
    }
}

/// Booking details. The confirmation code and private details reach only the people on the
/// booking (the server strips them for everyone else).
struct BookingSection: View {
    let store: TripStore
    let booking: Booking

    @Environment(\.timeFormat24) private var h24
    @State private var editing: FlightTarget?

    private var mine: Bool { booking.travelers.isEmpty || booking.travelers.contains(store.memberId) }
    private var canEdit: Bool { store.can.edit && store.can.editBookings && mine }
    private var ride: Bool { booking.type == .flight || booking.type == .train }

    var body: some View {
        Section {
            if ride {
                ForEach(journeyLegs(booking)) { leg($0) }
                if canEdit {
                    // The form comes up from here: on the closed phone this is in a sheet already.
                    Button { editing = .edit(booking.id) } label: { Label("Edit \(booking.type == .train ? "train" : "flight")…", systemImage: "pencil") }
                        .sheet(item: $editing) { FlightEditor(store: store, target: $0) }
                }
            } else {
                LabeledContent("Type") { Label(booking.type.label, systemImage: booking.type.symbol) }
            }
            if canEdit {
                TextField("Provider", text: bind("provider", \.provider))
            } else if !booking.provider.isEmpty {
                LabeledContent("Provider", value: booking.provider)
            }
            if booking.isPrivate == true && !mine {
                LabeledContent("Confirmation") { Label("Private", systemImage: "lock.fill").foregroundStyle(.secondary) }
            } else if canEdit {
                HStack {
                    Text("Confirmation")
                    TextField("Code", text: bind("confirmation", \.confirmation))
                        .font(.body.monospaced())
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
            } else if !booking.confirmation.isEmpty {
                LabeledContent("Confirmation") {
                    Text(booking.confirmation).font(.body.monospaced()).textSelection(.enabled)
                }
            }
            ForEach(Array((booking.details ?? [:]).sorted { $0.key < $1.key }), id: \.key) { k, v in
                LabeledContent(k, value: v)
            }
            if let c = booking.cancelBy, !c.isEmpty {
                LabeledContent("Free cancellation until", value: Fmt.day(String(c.prefix(10))))
            }
            if store.can.seeCosts, let cost = fmtMoney(booking.costCents, booking.currency) {
                LabeledContent("Cost", value: cost)
            }
            if !booking.travelers.isEmpty {
                HStack {
                    Text("Who's on it")
                    Spacer()
                    AvatarStack(members: booking.travelers.compactMap { store.state.member($0) }, size: 22)
                }
            }
        } header: {
            Text("Booking")
        } footer: {
            if booking.isPrivate == true && !mine {
                Text("Only the people on this booking see its code and details.")
            }
        }
    }

    /// "NH 7 · SFO → HND" over "Fri, Mar 19, 11:05 AM → Sat, Mar 20, 3 PM", each end in its own time.
    private func leg(_ s: Seg) -> some View {
        func end(_ e: End, day: Bool) -> String {
            [day ? Fmt.day(e.date) : nil, e.min.map { Fmt.time($0, twelveHour: !h24) }].compactMap { $0 }.joined(separator: ", ")
        }
        let route = [s.from.name, s.to.name].map(shortName).filter { !$0.isEmpty }.joined(separator: " → ")
        let times = [end(s.from, day: true), s.to.min == nil ? "" : end(s.to, day: s.to.date != s.from.date)].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 2) {
            Text([s.number, route].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline.weight(.medium))
            Text(times.joined(separator: " → ")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func bind(_ field: String, _ path: WritableKeyPath<Booking, String> & Sendable) -> Binding<String> {
        Binding(get: { store.state.bookings[booking.id]?[keyPath: path] ?? "" },
                set: { v in store.dispatch(.updateBooking(id: booking.id, coalesce: "\(field):\(booking.id)") { $0[keyPath: path] = v }) })
    }
}
