import SwiftUI
import HermesCore

/// A flight or train, leg by leg: its number, where from and to, and the time at each end in that
/// place's own time. The airport brings its time zone, and the date it lands is worked out.
struct JourneyFields: View {
    @Binding var segs: [Seg]
    let train: Bool
    /// Where it will show, worked out by whoever saves it.
    var footer: String?
    /// Whether another leg can be added.
    var connects = true

    @Environment(\.timeFormat24) private var h24
    /// The time whose wheel is open.
    @State private var open: Clock?
    @FocusState private var focus: Field?

    fileprivate enum Side: Hashable { case from, to }
    private struct Clock: Hashable { var id: Int; var side: Side }
    fileprivate enum Field: Hashable { case number(Int), place(Int, Side) }

    private var word: String { train ? "train" : "flight" }

    var body: some View {
        ForEach(Array(segs.enumerated()), id: \.element.id) { i, seg in
            Section {
                number(seg)
                EndField(label: "From", end: end(seg.id, .from), train: train, focus: $focus, field: .place(seg.id, .from)) { focus = .place(seg.id, .to) }
                EndField(label: "To", end: end(seg.id, .to), train: train, focus: $focus, field: .place(seg.id, .to)) { focus = nil }
                clock("Departs", seg, .from) {
                    DatePicker("Departure date", selection: date(i), displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.timeZone, Self.utc)
                }
                clock("Arrives", seg, .to) {
                    if seg.to.min != nil { Text(Fmt.day(seg.to.date)).foregroundStyle(.secondary) }
                }
                if connects, i == segs.count - 1 {
                    Button { connect(after: seg) } label: { Label("Add a connection", systemImage: "plus") }
                }
            } header: {
                if segs.count > 1 {
                    HStack {
                        Text("\(word.capitalized) \(i + 1)")
                        Spacer()
                        Button("Remove") { withAnimation { segs = settled(segs.filter { $0.id != seg.id }) } }
                            .font(.footnote)
                    }
                    .textCase(nil)
                }
            } footer: {
                if i < segs.count - 1 { layover(i) } else { summary }
            }
        }
        .onChange(of: focus) { if focus != nil { open = nil } }
    }

    private func number(_ seg: Seg) -> some View {
        HStack {
            TextField(train ? "Train number" : "Flight number", text: Binding(get: { seg.number }, set: { v in change(seg.id) { $0.number = v } }))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($focus, equals: .number(seg.id))
                .submitLabel(.next)
                .onSubmit { focus = .place(seg.id, .from) }
                .onChange(of: focus) { old, _ in
                    guard !train, old == .number(seg.id) else { return }
                    // A moment later: during the change itself the last key typed may not be in yet.
                    Task { change(seg.id) { $0.number = tidyFlightNumber($0.number) } }
                }
            if !train, let a = airline(of: seg.number) { Text(a).foregroundStyle(.secondary) }
        }
        // The line under the row starts at the number, not at the airline.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    // MARK: Times

    /// A row like Calendar's: tap the time and its wheel opens underneath.
    @ViewBuilder
    private func clock(_ label: String, _ seg: Seg, _ side: Side, @ViewBuilder day: () -> some View) -> some View {
        let end = side == .from ? seg.from : seg.to
        let key = Clock(id: seg.id, side: side)
        HStack {
            Text(label)
            Spacer()
            day()
            Button {
                focus = nil
                if end.min == nil { change(seg.id) { set(&$0, side) { $0.min = 12 * 60 } } }
                withAnimation { open = open == key ? nil : key }
            } label: {
                Text(end.min.map { Fmt.time($0, twelveHour: !h24) } ?? "Set time")
                    .monospacedDigit()
                    .foregroundStyle(open == key ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.fill.tertiary, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(label) time")
            .accessibilityValue(end.min.map { Fmt.time($0, twelveHour: !h24) } ?? "Not set")
        }
        if open == key {
            DatePicker("\(label) time", selection: Binding(get: { PlanDetailView.date(minutes: end.min ?? 12 * 60) },
                                                           set: { d in change(seg.id) { set(&$0, side) { $0.min = PlanDetailView.minutes(d) } } }),
                       displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
        }
    }

    private static let utc = TimeZone(identifier: "UTC")!

    private func date(_ i: Int) -> Binding<Date> {
        Binding(get: { segs.indices.contains(i) ? Fmt.date(segs[i].from.date) ?? Date() : Date() }, set: { d in
            guard segs.indices.contains(i) else { return }
            // The first one takes its connections along.
            if i == 0 { segs = moved(segs, to: Fmt.dayString(d)) } else {
                segs[i].from.date = Fmt.dayString(d)
                segs = settled(segs)
            }
        })
    }

    // MARK: What it adds up to

    private var summary: some View {
        let minutes = journeyMinutes(segs)
        let stops = segs.count - 1
        return VStack(alignment: .leading, spacing: 4) {
            if let minutes {
                Text(stops > 0 ? "\(Fmt.duration(minutes)) in all · \(stops) stop\(stops == 1 ? "" : "s")" : Fmt.duration(minutes))
            } else {
                Text("Times are local to each \(train ? "station" : "airport").")
            }
            if let footer { Text(footer) }
        }
    }

    private func layover(_ i: Int) -> some View {
        let gap = layovers(segs)[i]
        let place = segs[i].to.name.isEmpty ? "" : " in \(shortName(segs[i].to.name))"
        return Text(gap.map { "\(Fmt.duration($0))\(place) between \(word)s\($0 < 45 ? ", which is tight" : "")" } ?? "Connection\(place)")
            .foregroundStyle((gap ?? 60) < 45 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
    }

    // MARK: Changes

    private func connect(after seg: Seg) {
        var next = newSeg(seg.to.tz, from: seg.to)
        next.to.date = next.from.date
        withAnimation { segs.append(next) }
        focus = .number(next.id)
    }

    private func set(_ s: inout Seg, _ side: Side, _ f: (inout End) -> Void) {
        if side == .from { f(&s.from) } else { f(&s.to) }
    }

    private func change(_ id: Int, _ f: (inout Seg) -> Void) {
        guard let i = segs.firstIndex(where: { $0.id == id }) else { return }
        var new = segs
        f(&new[i])
        if new != segs { segs = settled(new) }
    }

    private func end(_ id: Int, _ side: Side) -> Binding<End> {
        Binding(get: {
            let s = segs.first { $0.id == id }
            return (side == .from ? s?.from : s?.to) ?? emptyEnd("UTC")
        }, set: { v in change(id) { set(&$0, side) { $0 = v } } })
    }
}

/// An airport or a station. Airports are suggested as you type: the well-known ones at once, with no
/// connection, and any other from Apple Maps.
private struct EndField: View {
    let label: String
    @Binding var end: End
    let train: Bool
    var focus: FocusState<JourneyFields.Field?>.Binding
    let field: JourneyFields.Field
    let next: () -> Void

    @State private var hits: [MapSearch.Hit] = []

    private var focused: Bool { focus.wrappedValue == field }
    private var known: Airport? { train ? nil : airport(named: end.name) }
    private var suggestions: [Airport] { train || !focused || known?.label == end.name ? [] : findAirports(end.name) }

    var body: some View {
        LabeledContent(label) {
            TextField(train ? "Station" : "Airport or city", text: Binding(get: { end.name }, set: typed))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused(focus, equals: field)
                .submitLabel(.next)
                .onSubmit {
                    if let first = suggestions.first { pick(first) } else { next() }
                }
        }
        .onChange(of: focused) { _, on in
            // Left with just a code typed: write it out (a moment later, once the last key is in).
            if !on { Task { if let known, known.label != end.name { take(known) } } }
        }
        .task(id: focused ? end.name : "") { await search() }

        ForEach(suggestions) { a in
            choice(a.label, "\(zoneCity(a.tz)) time") { pick(a) }
        }
        if focused && suggestions.isEmpty {
            ForEach(hits) { h in
                choice(h.name, h.detail) { pick(h) }
            }
        }
        // Known airports bring their time zone. For anywhere else it's yours to set.
        if !end.name.isEmpty && !focused && known?.tz != end.tz && end.place == nil {
            ZonePicker(title: "Local time in", zone: Binding(get: { end.tz }, set: { end.tz = $0 }))
        }
    }

    private func choice(_ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "airplane.circle.fill").font(.title3).foregroundStyle(Kind.transit.color)
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(Color.primary)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
        }
    }

    private func typed(_ text: String) {
        guard text != end.name else { return }
        end.name = text
        end.place = nil
        if let known { end.tz = known.tz }
    }

    private func take(_ a: Airport) {
        end.name = a.label
        end.tz = a.tz
        end.place = nil
    }

    private func pick(_ a: Airport) {
        take(a)
        next()
    }

    private func pick(_ h: MapSearch.Hit) {
        end.name = h.name
        end.place = Picked(gid: "", name: h.name, address: h.address ?? "", lat: h.lat, lng: h.lng, city: town(city: h.city, region: h.region), kind: .transit, tz: h.tz)
        if let tz = h.tz { end.tz = tz }
        hits = []
        next()
    }

    private func search() async {
        let text = end.name.trimmingCharacters(in: .whitespaces)
        guard !train, focused, end.place == nil, text.count >= 3, known == nil, findAirports(text).isEmpty else { hits = []; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let found = await MapSearch.airports(text)
        if !Task.isCancelled { hits = found }
    }
}
