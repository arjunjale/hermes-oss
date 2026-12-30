import SwiftUI
import HermesCore
import HermesSync

/// How you get from one plan to the next. Set by hand (nothing overwrites it), or ask the
/// server's AI, which knows trains and ferries Google can't route (D19).
struct LegEditor: View {
    let store: TripStore
    let target: LegTarget

    @Environment(\.dismiss) private var dismiss
    @State private var mode: LegMode = .walk
    @State private var minutes = 15
    @State private var note = ""
    @State private var asking = false
    @State private var error: String?

    private var key: String { target.id }
    private var from: Item? { store.state.items[target.from] }
    private var to: Item? { store.state.items[target.to] }
    private var current: Leg? { store.state.legs[key] }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let from, let to {
                        Text("\(from.title) → \(to.title)").font(.headline)
                    }
                    if let from, let to, let t = travelBetween(store.state, from, to) {
                        Text("Now: \(Fmt.duration(t.minutes)) \(t.mode.label)" + (t.note.map { " · \($0)" } ?? ""))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Set by hand") {
                    Picker("How", selection: $mode) {
                        ForEach(LegMode.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    Stepper(value: $minutes, in: 1...1440, step: minutes < 30 ? 1 : 5) {
                        LabeledContent("Takes", value: Fmt.duration(minutes))
                    }
                    TextField("Note (which line, where to change)", text: $note, axis: .vertical)
                }
                .disabled(!store.can.edit)

                if store.can.askAI && store.mode == .server {
                    Section {
                        Button {
                            Task { await ask() }
                        } label: {
                            HStack {
                                Label("Ask AI", systemImage: "sparkles")
                                if asking { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(asking)
                    } footer: {
                        Text("The trip's AI estimates door-to-door time, including trains and ferries. It can take a little while.")
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
                if current?.source == .manual && store.can.edit {
                    Section {
                        Button("Reset to automatic", role: .destructive) {
                            store.dispatch(.setLegs([key: nil]))
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Getting there")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if store.can.edit {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            store.dispatch(.setLegs([key: Leg(id: key, mode: mode, minutes: minutes, source: .manual,
                                                              note: note.isEmpty ? nil : note)]))
                            dismiss()
                        }
                    }
                }
            }
        }
        .onAppear {
            if let from, let to, let t = travelBetween(store.state, from, to) {
                mode = t.mode
                minutes = max(1, t.minutes)
                note = t.note ?? ""
            }
        }
    }

    private func ask() async {
        guard let api = store.client else { return }
        asking = true
        error = nil
        defer { asking = false }
        do {
            _ = try await api.askTravel(slug: store.slug, pairs: [(target.from, target.to)], replace: true)
            dismiss() // the new leg arrives as a live update
        } catch {
            self.error = error.localizedDescription
        }
    }
}
