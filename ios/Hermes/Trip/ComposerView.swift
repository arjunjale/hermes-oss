import SwiftUI
import HermesCore
import HermesSync

/// Adding a plan is always deliberate (D8): nothing is created until you tap Add.
/// Type a name and real places are suggested (Google, through the server); pick one and its
/// address, hours, category and usual length fill in. Or paste a confirmation and let the
/// server's AI fill the form (the site owner only, D29).
struct ComposerView: View {
    let store: TripStore
    let seed: ComposerSeed
    let onAdded: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeFormat24) private var h24

    @State private var title = ""
    @State private var kind: Kind = .sights
    @State private var day = ""
    @State private var startMin = 10 * 60
    @State private var durationMin = 60
    @State private var location = ""
    @State private var city = ""
    @State private var link = ""
    @State private var notes = ""
    @State private var cost = ""
    @State private var currency = ""

    @State private var hasBooking = false
    @State private var bookingType: BookingType = .ticket
    @State private var provider = ""
    @State private var confirmation = ""
    @State private var travelers: Set<String> = []
    @State private var lockTime = true

    // Flights and trains: where from and to, each end in its own time zone.
    @State private var fromName = ""
    @State private var toName = ""
    @State private var fromDate = ""
    @State private var toDate = ""
    @State private var fromMin = 9 * 60
    @State private var toMin = 11 * 60
    @State private var fromTz = ""
    @State private var toTz = ""
    @State private var number = ""
    /// Seat, gate, room, PIN…: private like the confirmation code. Filled in from a pasted confirmation.
    @State private var details: [String: String] = [:]

    @State private var suggestions: [APIClient.Suggestion] = []
    @State private var picked: PlaceDetail?
    @State private var session = UUID().uuidString
    @State private var looking = false
    @State private var pasteText = ""
    @State private var pasting = false
    @State private var reading = false
    @State private var error: String?
    @FocusState private var titleFocused: Bool

    private var days: [String] { Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate) }
    private var isJourney: Bool { hasBooking && (bookingType == .flight || bookingType == .train) }
    private var canPaste: Bool { store.mode == .server && store.can.readBookings }
    private var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's the plan?", text: $title)
                        .font(.title3)
                        .focused($titleFocused)
                        .submitLabel(.done)
                    if !suggestions.isEmpty && picked == nil {
                        ForEach(suggestions) { s in
                            Button { Task { await pick(s) } } label: {
                                HStack(spacing: 10) {
                                    KindBadge(kind: s.kind, size: 24)
                                    VStack(alignment: .leading) {
                                        Text(s.name).foregroundStyle(.primary)
                                        if let d = s.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                }
                            }
                        }
                    }
                    if looking { ProgressView() }
                    if canPaste {
                        Button { pasting = true } label: { Label("Paste a confirmation…", systemImage: "sparkles") }
                    }
                }

                Section {
                    Picker("Category", selection: $kind) {
                        ForEach(Kind.ordered, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                    if !isJourney {
                        Picker("Day", selection: $day) {
                            Text("Unplanned").tag("")
                            ForEach(days, id: \.self) { Text(Fmt.day($0)).tag($0) }
                        }
                        if !day.isEmpty {
                            DatePicker("Starts", selection: Binding(get: { PlanDetailView.date(minutes: startMin) },
                                                                    set: { startMin = PlanDetailView.minutes($0) }),
                                       displayedComponents: .hourAndMinute)
                            Picker("Takes", selection: $durationMin) {
                                ForEach(PlanDetailView.durations(including: durationMin), id: \.self) { Text(Fmt.duration($0)).tag($0) }
                            }
                        }
                    }
                } footer: {
                    if day.isEmpty && !isJourney { Text("Without a day and time it goes to Unplanned, where everyone can vote on it.") }
                }

                if !isJourney {
                    Section("Where") {
                        if let picked {
                            VStack(alignment: .leading) {
                                Text(picked.name).font(.body.weight(.medium))
                                if let a = picked.address { Text(a).font(.caption).foregroundStyle(.secondary) }
                            }
                            Button("Not this place", role: .destructive) { self.picked = nil; location = "" }
                        } else {
                            TextField("Place", text: $location)
                            TextField("City", text: $city)
                        }
                    }
                }

                Section {
                    Toggle("Booking details", isOn: $hasBooking.animation()).tint(.switchOn)
                    if hasBooking { bookingFields }
                }

                if isJourney { journeyFields }

                Section {
                    TextField("Link", text: $link).keyboardType(.URL).textInputAutocapitalization(.never)
                    if store.can.seeCosts {
                        HStack {
                            TextField("Cost", text: $cost).keyboardType(.decimalPad)
                            Menu(currency) {
                                ForEach(popularCurrencies, id: \.self) { c in Button(c) { currency = c } }
                            }
                        }
                    }
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
                }

                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("New plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(addLabel) { save() }.disabled(!canSave).bold()
                }
            }
            .task(id: title) { await suggest() }
            .sheet(isPresented: $pasting) { pasteSheet }
        }
        .onAppear(perform: setUp)
    }

    private var addLabel: String {
        if isJourney { return "Add" }
        return day.isEmpty ? "Add idea" : "Add to \(Fmt.weekday(day)) \(Fmt.time(startMin, twelveHour: !h24))"
    }

    // MARK: Booking

    @ViewBuilder
    private var bookingFields: some View {
        Picker("Type", selection: $bookingType) {
            ForEach(BookingType.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
        }
        TextField("Provider (airline, hotel, site)", text: $provider)
        TextField("Confirmation code", text: $confirmation)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.body.monospaced())
        VStack(alignment: .leading, spacing: 8) {
            Text("Who's on it").font(.subheadline)
            HStack {
                ForEach(store.state.members) { m in
                    let on = travelers.contains(m.id)
                    Button {
                        if on { travelers.remove(m.id) } else { travelers.insert(m.id) }
                    } label: {
                        Avatar(member: m, size: 30).opacity(on ? 1 : 0.3)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Only they will see the confirmation code.").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(details.keys.sorted(), id: \.self) { key in
            LabeledContent(key, value: details[key] ?? "")
                .swipeActions { Button("Remove", role: .destructive) { details[key] = nil } }
        }
        if !isJourney && !day.isEmpty {
            Toggle("Lock the time", isOn: $lockTime).tint(.switchOn)
        }
    }

    @ViewBuilder
    private var journeyFields: some View {
        Section("From") {
            TextField("Airport or station", text: $fromName)
            Picker("Date", selection: $fromDate) { ForEach(journeyDays, id: \.self) { Text(Fmt.day($0)).tag($0) } }
            DatePicker("Departs", selection: Binding(get: { PlanDetailView.date(minutes: fromMin) }, set: { fromMin = PlanDetailView.minutes($0) }),
                       displayedComponents: .hourAndMinute)
            ZonePicker(title: "Local time in", zone: $fromTz)
            TextField(bookingType == .flight ? "Flight number" : "Train number", text: $number)
        }
        Section("To") {
            TextField("Airport or station", text: $toName)
            Picker("Date", selection: $toDate) { ForEach(journeyDays, id: \.self) { Text(Fmt.day($0)).tag($0) } }
            DatePicker("Arrives", selection: Binding(get: { PlanDetailView.date(minutes: toMin) }, set: { toMin = PlanDetailView.minutes($0) }),
                       displayedComponents: .hourAndMinute)
            ZonePicker(title: "Local time in", zone: $toTz)
        }
    }

    /// Journeys can start before the trip and end after it (the flight there and back).
    private var journeyDays: [String] {
        guard let first = days.first, let last = days.last else { return [] }
        return Fmt.days(from: Fmt.addDays(first, -3), to: Fmt.addDays(last, 3))
    }

    // MARK: Paste and AI

    private var pasteSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $pasteText).frame(minHeight: 200)
                } footer: {
                    Text("A confirmation email, a ticket, a message. Hermes's own AI reads it into a plan for you to check; it doesn't leave your server.")
                }
                if reading { HStack { ProgressView(); Text("Reading… this can take a little while.") } }
            }
            .navigationTitle("Paste anything")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pasting = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fill in") { Task { await read() } }.disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reading)
                }
            }
            .onAppear { if pasteText.isEmpty, let s = UIPasteboard.general.string { pasteText = s } }
        }
    }

    private func read() async {
        guard let api = store.client else { return }
        reading = true
        defer { reading = false }
        do {
            let d = try await api.parseBooking(slug: store.slug, text: pasteText)
            apply(draft: d)
            pasting = false
        } catch {
            self.error = error.localizedDescription
            pasting = false
        }
    }

    /// Fills the form from the AI's draft (server: ai.go cleanDraft).
    private func apply(draft d: JSONObject) {
        func s(_ k: String) -> String? { d[k]?.string.flatMap { $0.isEmpty ? nil : $0 } }
        func mins(_ t: String?) -> Int? {
            guard let t else { return nil }
            let p = t.split(separator: ":").compactMap { Int($0) }
            return p.count == 2 ? p[0] * 60 + p[1] : nil
        }
        if let t = s("title") { title = t }
        if let k = s("kind").flatMap(Kind.init(rawValue:)) { kind = k }
        let type = s("type").flatMap(BookingType.init(rawValue:))
        if d["isBooking"]?.bool == true || type == .flight || type == .train {
            hasBooking = true
            if let type { bookingType = type }
            if let p = s("provider") { provider = p }
            if let c = s("confirmation") { confirmation = c }
            if let ds = d["details"]?.object {
                details = ds.compactMapValues { $0.string.flatMap { $0.isEmpty ? nil : $0 } }
            }
            if let ts = d["travelers"]?.array?.compactMap(\.string), !ts.isEmpty { travelers = Set(ts) }
        }
        if isJourney {
            kind = .transit
            let seg = d["segments"]?.array?.first?.object
            fromName = seg?["from"]?.string ?? s("from") ?? ""
            toName = seg?["to"]?.string ?? s("to") ?? s("place") ?? ""
            number = seg?["number"]?.string ?? ""
            fromDate = seg?["startDate"]?.string ?? s("startDate") ?? fromDate
            toDate = seg?["endDate"]?.string ?? s("endDate") ?? fromDate
            fromMin = mins(seg?["startTime"]?.string ?? s("startTime")) ?? fromMin
            toMin = mins(seg?["endTime"]?.string ?? s("endTime")) ?? toMin
            fromTz = seg?["startTz"]?.string ?? s("startTz") ?? fromTz
            toTz = seg?["endTz"]?.string ?? s("endTz") ?? toTz
        } else {
            if let date = s("startDate"), days.contains(date) { day = date }
            if let st = mins(s("startTime")) {
                startMin = (st / 15) * 15
                if let et = mins(s("endTime")), et - st >= 15 { durationMin = ((et - st) / 15) * 15 }
            }
            if let dm = d["durationMin"]?.int { durationMin = max(15, (dm / 15) * 15) }
            if let p = s("place") { location = p }
        }
        if let c = s("city") { city = c }
        if let l = s("link") { link = l }
        if let n = s("notes") { notes = n }
        if let c = d["cost"]?.double, let cur = s("currency") {
            cost = String(c)
            currency = cur
        }
    }

    // MARK: Place search

    private func suggest() async {
        let q = title.trimmingCharacters(in: .whitespaces)
        guard let api = store.client, picked == nil, q.count >= 2, q.count <= 80 else { suggestions = []; return }
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        let near = nearHotel()
        suggestions = (try? await api.suggestPlaces(slug: store.slug, query: q, session: session, near: near)) ?? []
    }

    private func nearHotel() -> (Double, Double)? {
        let d = day.isEmpty ? (days.first ?? "") : day
        guard let h = hotelFor(store.state, night: d), let p = h.placeId.flatMap({ store.state.places[$0] }),
              let lat = p.lat, let lng = p.lng else { return nil }
        return (lat, lng)
    }

    private func pick(_ s: APIClient.Suggestion) async {
        guard let api = store.client else { return }
        title = s.name
        kind = s.kind
        suggestions = []
        looking = true
        defer { looking = false }
        if let d = try? await api.placeDetail(slug: store.slug, id: s.id, session: session) {
            picked = d
            title = d.name.isEmpty ? s.name : d.name
            kind = d.kind
            if seed.durationMin == nil { durationMin = d.durationMin }
            location = d.name
            if let c = d.city { city = c }
            if let l = d.link, link.isEmpty { link = l }
        } else {
            location = s.name
        }
        session = UUID().uuidString // the next search is a new Google session
    }

    // MARK: Saving

    private func setUp() {
        day = seed.day.flatMap { days.contains($0) ? $0 : nil } ?? ""
        if let s = seed.startMin { startMin = s }
        if let d = seed.durationMin { durationMin = d }
        currency = store.state.trip.settings?["currency"]?.string ?? "USD"
        let tz = zoneOf(store.state, day: day.isEmpty ? store.state.trip.startDate : day)
        fromTz = tz
        toTz = tz
        fromDate = day.isEmpty ? store.state.trip.startDate : day
        toDate = fromDate
        if !store.memberId.isEmpty { travelers = [store.memberId] }
        titleFocused = true
    }

    private func save() {
        let me = store.memberId
        let name = title.trimmingCharacters(in: .whitespaces)
        let places = Array(store.state.places.values)
        var itemDay: String? = day.isEmpty ? nil : day
        var itemStart: Int? = day.isEmpty ? nil : startMin
        var dur = durationMin
        var itemTitle = name
        var newPlace: Place?
        var placeId: String?
        var role: ItemRole?

        let loc = location.trimmingCharacters(in: .whitespaces)
        if isJourney {
            let seg = Seg(id: 0, number: number,
                          from: End(name: fromName, tz: fromTz, date: fromDate, min: fromMin),
                          to: End(name: toName, tz: toTz, date: toDate, min: toMin))
            if let slot = placeJourney([seg], store.state, days: days, viewer: me) {
                itemDay = slot.day
                itemStart = slot.start
                dur = slot.dur
                role = slot.how
                let a = shortName(fromName), b = shortName(toName)
                switch slot.how {
                case .ride: if !a.isEmpty && !b.isEmpty { itemTitle = "\(name) · \(a) to \(b)" }
                case .lands: if !b.isEmpty { itemTitle = "\(name) lands at \(b)" }
                case .departs: if !a.isEmpty { itemTitle = "\(name) departs \(a)" }
                }
            } else {
                itemDay = nil
                itemStart = nil
            }
            let end = toName.trimmingCharacters(in: .whitespaces)
            if !end.isEmpty {
                if let known = places.first(where: { $0.name.lowercased() == end.lowercased() }) { placeId = known.id }
                else { newPlace = Place(id: newID("p"), name: end, city: "Anywhere", tz: toTz); placeId = newPlace!.id }
            }
        } else if let picked, loc.lowercased() == picked.name.lowercased() {
            if let known = places.first(where: { $0.gid != nil && $0.gid == picked.gid }) {
                placeId = known.id
            } else {
                newPlace = Place(id: newID("p"), name: picked.name, lat: picked.lat, lng: picked.lng,
                                 city: picked.city ?? (city.isEmpty ? "Anywhere" : city), area: picked.area,
                                 address: picked.address, gid: picked.gid, hours: picked.hours, tz: picked.tz)
                placeId = newPlace!.id
            }
        } else if !loc.isEmpty {
            if let known = places.first(where: { $0.name.lowercased() == loc.lowercased() }) { placeId = known.id }
            else { newPlace = Place(id: newID("p"), name: loc, city: city.isEmpty ? "Anywhere" : city); placeId = newPlace!.id }
        }

        var booking: Booking?
        if hasBooking {
            let bTz = isJourney ? fromTz : zoneOf(store.state, day: itemDay ?? store.state.trip.startDate)
            booking = Booking(
                id: newID("b"), type: bookingType,
                title: isJourney && !fromName.isEmpty && !toName.isEmpty ? "\(name) · \(shortName(fromName)) to \(shortName(toName))" : name,
                provider: provider.trimmingCharacters(in: .whitespaces),
                confirmation: confirmation.trimmingCharacters(in: .whitespaces),
                startDate: isJourney ? fromDate : (itemDay ?? store.state.trip.startDate),
                startTime: isJourney ? Fmt.time(fromMin, twelveHour: false) : itemStart.map { Fmt.time($0, twelveHour: false) },
                startTz: bTz,
                endDate: isJourney ? toDate : (itemDay ?? store.state.trip.startDate),
                endTime: isJourney ? Fmt.time(toMin, twelveHour: false) : itemStart.map { Fmt.time($0 + dur, twelveHour: false) },
                endTz: isJourney ? toTz : bTz,
                city: city.isEmpty ? nil : city, placeId: placeId,
                travelers: store.state.members.map(\.id).filter { travelers.contains($0) },
                details: details.isEmpty ? nil : details,
                segments: isJourney && !number.isEmpty
                    ? [Segment(number: number, from: fromName, to: toName, depDate: fromDate, depTime: Fmt.time(fromMin, twelveHour: false),
                               fromTz: fromTz, arrDate: toDate, arrTime: Fmt.time(toMin, twelveHour: false), toTz: toTz)]
                    : nil
            )
        }

        let amount = Double(cost.replacingOccurrences(of: ",", with: "."))
        let item = Item(
            id: newID("i"), kind: isJourney ? .transit : kind, title: itemTitle,
            notes: notes.isEmpty ? nil : notes, day: itemDay, startMin: itemStart, durationMin: dur,
            orderKey: newOrderKey(), placeId: placeId, bookingId: booking?.id,
            locked: booking != nil && itemDay != nil && (isJourney || lockTime),
            status: booking != nil ? .booked : (itemDay == nil ? .idea : .planned),
            city: city.isEmpty ? nil : city, votes: [], createdBy: me,
            link: link.isEmpty ? nil : link,
            costCents: booking == nil ? amount.map { toStored($0, currency) } : nil,
            currency: booking == nil && amount != nil ? currency : nil,
            role: role
        )
        if var b = booking, let amount {
            b.costCents = toStored(amount, currency)
            b.currency = currency
            booking = b
        }
        store.dispatch(.add(item: item, place: newPlace, booking: booking))
        onAdded(item.id)
        dismiss()
    }
}

/// Picks an IANA time zone, popular ones first.
struct ZonePicker: View {
    let title: String
    @Binding var zone: String

    var body: some View {
        Picker(title, selection: $zone) {
            ForEach(Self.zones(including: zone), id: \.self) { Text(Fmt.zoneCity($0)).tag($0) }
        }
    }

    static func zones(including z: String) -> [String] {
        var all = TimeZone.knownTimeZoneIdentifiers.sorted { Fmt.zoneCity($0) < Fmt.zoneCity($1) }
        if !z.isEmpty && !all.contains(z) { all.insert(z, at: 0) }
        return all
    }
}
