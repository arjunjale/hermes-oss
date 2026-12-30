import SwiftUI
import HermesCore
import HermesSync

/// A phone trip's name, dates and people. (On a server these live on the Hermes website,
/// where people are invited by email.)
struct TripSettingsSheet: View {
    let store: TripStore
    @Environment(\.dismiss) private var dismiss
    @State private var adding = ""
    @FocusState private var addFocused: Bool

    private var trip: Trip { store.state.trip }
    private static let colorNames = ["Blue", "Orange", "Green", "Purple", "Rust", "Teal", "Pink", "Olive"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Trip") {
                    TextField("Name", text: Binding(get: { trip.name }, set: { v in
                        store.dispatch(.updateTrip(coalesce: "trip-name") { $0.name = v })
                    }))
                    // Trip dates are calendar days, held as UTC midnights: the pickers read them in UTC.
                    Group {
                        DatePicker("First day", selection: day(\.startDate), displayedComponents: .date)
                        DatePicker("Last day", selection: day(\.endDate), in: (Fmt.date(trip.startDate) ?? .distantPast)..., displayedComponents: .date)
                    }
                    .environment(\.timeZone, TimeZone(identifier: "UTC")!)
                    Picker("Time zone", selection: Binding(get: { trip.tz }, set: { tz in
                        store.dispatch(.setTripDates(startDate: trip.startDate, endDate: trip.endDate, tz: tz))
                    })) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text(Fmt.zoneCity($0) + " · " + $0).tag($0) }
                    }
                }
                Section {
                    ForEach(store.state.members) { m in
                        HStack(spacing: 12) {
                            Menu {
                                ForEach(Array(zip(memberColors, Self.colorNames)), id: \.0) { c, name in
                                    Button { store.dispatch(.updateMember(id: m.id) { $0.color = c }) } label: {
                                        Label(name, systemImage: c == m.color ? "checkmark.circle.fill" : "circle.fill")
                                    }
                                }
                            } label: {
                                Avatar(member: m, size: 30)
                            }
                            TextField("Name", text: Binding(get: { m.name }, set: { v in
                                store.dispatch(.updateMember(id: m.id, coalesce: "member-\(m.id)") { $0.name = v })
                            }))
                        }
                        .swipeActions {
                            if store.state.members.count > 1 {
                                Button("Remove", role: .destructive) { remove(m) }
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        Image(systemName: "person.badge.plus")
                            .frame(width: 30)
                            .foregroundStyle(.tint)
                        TextField("Add a person", text: $adding)
                            .focused($addFocused)
                            .submitLabel(.done)
                            .onSubmit(add)
                    }
                } header: {
                    Text("People")
                } footer: {
                    Text("Tap someone's initial to change their color; swipe to remove them.")
                }
                Section {
                    Picker("You are", selection: Binding(get: { store.memberId }, set: { store.setMe($0) })) {
                        ForEach(store.state.members) { Text($0.name).tag($0.id) }
                    }
                } footer: {
                    Text("Your votes and the plans you add are yours.")
                }
            }
            .navigationTitle("Trip and people")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// A trip date as a Date for the pickers.
    private func day(_ key: KeyPath<Trip, String>) -> Binding<Date> {
        Binding(get: { Fmt.date(trip[keyPath: key]) ?? Date() }, set: { d in
            var start = trip.startDate, end = trip.endDate
            if key == \Trip.startDate { start = Fmt.dayString(d) } else { end = Fmt.dayString(d) }
            if end < start { end = start }
            store.dispatch(.setTripDates(startDate: start, endDate: end))
        })
    }

    private func add() {
        let name = adding.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let used = Set(store.state.members.map(\.id))
        var n = store.state.members.count + 1
        while used.contains("m\(n)") { n += 1 }
        let color = memberColors[store.state.members.count % memberColors.count]
        store.dispatch(.addMember(Member(id: "m\(n)", name: name, color: color)))
        if store.memberId.isEmpty { store.setMe("m\(n)") }
        adding = ""
        addFocused = true
    }

    private func remove(_ m: Member) {
        store.dispatch(.removeMember(id: m.id))
        if m.id == store.memberId { store.setMe(store.state.members.first?.id ?? "") }
    }
}
