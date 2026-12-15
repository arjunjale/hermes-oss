import SwiftUI
import HermesCore
import HermesSync

/// Your trips: on now, coming up, and past.
struct TripListView: View {
    @Environment(AppModel.self) private var model
    @State private var open: String?
    @State private var creating = false
    @State private var settings = false

    private var sections: [(String, [TripSummary])] {
        let trips = (model.me?.trips ?? []).filter { !$0.archived }
        var now: [TripSummary] = [], next: [TripSummary] = [], past: [TripSummary] = []
        for t in trips {
            switch TripPhase(start: t.startDate, end: t.endDate, tz: t.tz) {
            case .now: now.append(t)
            case .upcoming: next.append(t)
            case .past: past.append(t)
            }
        }
        return [("On now", now), ("Coming up", next.sorted { $0.startDate < $1.startDate }),
                ("Past", past.sorted { $0.startDate > $1.startDate })].filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let error = model.error, model.me != nil {
                        Label(error, systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if sections.isEmpty && !model.loading {
                        ContentUnavailableView {
                            Label("No trips yet", systemImage: "suitcase")
                        } description: {
                            Text(model.me?.canCreateTrips == true
                                 ? "Start one, then invite your friends from Hermes on the web."
                                 : "When someone adds you to a trip, it shows up here.")
                        }
                        .padding(.top, 60)
                    }
                    ForEach(sections, id: \.0) { title, trips in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                                ForEach(trips) { trip in
                                    Button { open = trip.slug } label: { TripCard(trip: trip) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .refreshable { await model.refresh() }
            .navigationTitle(greeting)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { settings = true } label: { Image(systemName: "person.crop.circle") }
                        .accessibilityLabel("Account")
                }
                if model.me?.canCreateTrips == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { creating = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New trip")
                    }
                }
            }
            .overlay {
                if model.loading && model.me == nil { ProgressView() }
            }
        }
        .task { await model.refresh() }
        .fullScreenCover(item: Binding(get: { open.map(SlugID.init) }, set: { open = $0?.id })) { s in
            if let store = model.store(for: s.id) {
                TripScreen(store: store, onClose: { open = nil })
            }
        }
        .sheet(isPresented: $creating) {
            NewTripSheet { slug in
                creating = false
                open = slug
            }
        }
        .sheet(isPresented: $settings) { AccountSheet() }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 5 ? "Up late" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }
}

struct SlugID: Identifiable, Hashable { let id: String }

struct TripCard: View {
    let trip: TripSummary

    private var phase: TripPhase { TripPhase(start: trip.startDate, end: trip.endDate, tz: trip.tz) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(trip.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                Spacer()
                Text(phase.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isNow ? AnyShapeStyle(Kind.nature.color.opacity(0.18)) : AnyShapeStyle(.fill.tertiary), in: Capsule())
                    .foregroundStyle(isNow ? Kind.nature.color : .secondary)
            }
            Text(Fmt.range(trip.startDate, trip.endDate))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !trip.route.isEmpty {
                Text(route)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            DayStrip(trip: trip)
            HStack {
                AvatarStack(members: trip.people.enumerated().map { Member(id: "\($0.offset)", name: $0.element.name, color: $0.element.color) })
                Spacer()
                Text("\(trip.plans) plans" + (trip.unplanned > 0 ? " · \(trip.unplanned) ideas" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }

    private var isNow: Bool { if case .now = phase { true } else { false } }

    /// Consecutive repeats collapsed: Tokyo → Hakone → Kyoto.
    private var route: String {
        var out: [String] = []
        for c in trip.route where out.last != c { out.append(c) }
        return out.joined(separator: " → ")
    }
}

/// One column per trip day, a stack of that day's plans by category (in a fixed order), so the
/// shape of the trip reads at a glance: busy days, food days, travel days. As on the web.
struct DayStrip: View {
    let trip: TripSummary
    var height: CGFloat = 26

    var body: some View {
        let days = Array(Fmt.days(from: trip.startDate, to: trip.endDate).prefix(120))
        let totals = days.map { (trip.days[$0] ?? [:]).values.reduce(0, +) }
        let most = CGFloat(max(4, totals.max() ?? 0))
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(days.enumerated()), id: \.element) { i, d in
                let counts = trip.days[d] ?? [:]
                let total = totals[i]
                let bar = total == 0 ? height * 0.32 : height * max(0.1, CGFloat(total) / most)
                VStack(spacing: 0) {
                    if total == 0 {
                        Rectangle().fill(Color.secondary.opacity(0.15))
                    } else {
                        ForEach(kindOrder.filter { (counts[$0.rawValue] ?? 0) > 0 }, id: \.self) { k in
                            Rectangle().fill(k.color)
                                .frame(height: bar * CGFloat(counts[k.rawValue] ?? 0) / CGFloat(total))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: bar)
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("\(days.count) days, \(trip.plans - trip.unplanned) plans scheduled")
    }
}

struct NewTripSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onCreated: (String) -> Void
    @State private var name = ""
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(6 * 86_400)
    @State private var tz = TimeZone.current.identifier
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name, like Japan in spring", text: $name)
                DatePicker("First day", selection: $start, displayedComponents: .date)
                DatePicker("Last day", selection: $end, in: start..., displayedComponents: .date)
                Picker("Time zone", selection: $tz) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text(Fmt.zoneCity($0) + " · " + $0).tag($0) }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("New trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
    }

    private func create() {
        saving = true
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        Task {
            do {
                let slug = try await model.createTrip(name: name.trimmingCharacters(in: .whitespaces), start: f.string(from: start),
                                                      end: f.string(from: max(start, end)), tz: tz)
                onCreated(slug)
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

struct AccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("timeFormat") private var timeFormat = "12h"

    var body: some View {
        NavigationStack {
            Form {
                Section("Signed in") {
                    LabeledContent("Email", value: model.me?.email ?? "–")
                    LabeledContent("Server", value: model.server?.host ?? "–")
                    if model.me?.owner == true { LabeledContent("Role", value: "Site owner") }
                }
                Section("Display") {
                    Picker("Clock", selection: $timeFormat) {
                        Text("12-hour").tag("12h")
                        Text("24-hour").tag("24h")
                    }
                }
                Section {
                    Button("Sign out", role: .destructive) {
                        dismiss()
                        model.signOut()
                    }
                    Button("Use a different server") {
                        dismiss()
                        model.changeServer()
                    }
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
