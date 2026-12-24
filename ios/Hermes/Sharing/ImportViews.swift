import SwiftUI
import HermesCore
import HermesSync

/// The instructions that teach Claude (or any assistant) to write a trip file: bundled
/// from Resources/TripFileGuide.md, copied whole by "Copy instructions for Claude".
enum TripFileGuide {
    static var text: String {
        guard let url = Bundle.main.url(forResource: "TripFileGuide", withExtension: "md"),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return s
    }
}

/// Paste a trip Claude wrote (the whole reply is fine) to add it to your trips.
struct PasteTripSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in
                            text = strings.joined(separator: "\n")
                            add()
                        }
                    }
                    .tint(.underWhite)
                    TextEditor(text: $text)
                        .font(.footnote.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: 200)
                } footer: {
                    Text("Paste the trip Claude wrote for you. Its whole answer is fine; Hermes finds the trip in it.")
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button {
                        UIPasteboard.general.string = TripFileGuide.text
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy instructions for Claude", systemImage: copied ? "checkmark" : "text.badge.star")
                    }
                } footer: {
                    Text("First time? Paste these into Claude, then tell it about your trip: where, when, who's coming, what's booked. It answers with a trip to paste here.")
                }
            }
            .navigationTitle("Paste a trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func add() {
        do {
            try model.importTrip(data: Data(text.utf8))
            dismiss()
        } catch let e as TripFileError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What a new trip from a file came in as, and what was fixed on the way.
struct ImportResultSheet: View {
    let result: ImportResult
    let onOpen: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(result.name).font(.title2.bold())
                        Text([count(result.plans, "plan", "plans"), result.ideas > 0 ? count(result.ideas, "idea", "ideas") : nil,
                              count(result.people, "person", "people")].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                if !result.notes.isEmpty {
                    Section {
                        ForEach(result.notes, id: \.self) { Text($0).font(.subheadline) }
                    } header: {
                        Text("Fixed while adding it")
                    } footer: {
                        Text("Everything else came in as written. You can change any of it in the trip.")
                    }
                }
            }
            .navigationTitle("Trip added")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Open trip") { onOpen() } }
            }
        }
    }
}

private func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
