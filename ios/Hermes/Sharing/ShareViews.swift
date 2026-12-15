import SwiftUI
import HermesCore
import HermesSync

/// Sends a trip as a file. Anyone with Hermes opens it to get their own copy; nothing
/// needs a server. It's a copy: later changes don't follow it.
struct ShareCopySheet: View {
    let state: TripState
    @Environment(\.dismiss) private var dismiss
    @State private var includePrivate = false
    @State private var file: URL?
    @State private var copied = false

    private var hasPrivate: Bool {
        state.bookings.values.contains { !$0.confirmation.isEmpty || !($0.details ?? [:]).isEmpty }
    }
    private var hasFiles: Bool { state.items.values.contains { !($0.attachments ?? []).isEmpty } }
    private var data: Data { TripFile.write(state, includePrivate: includePrivate) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let file {
                        ShareLink(item: file, preview: SharePreview(state.trip.name, icon: Image(systemName: "suitcase"))) {
                            Label("Send the trip file", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button {
                        UIPasteboard.general.string = String(decoding: data, as: UTF8.self)
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy as text", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                } footer: {
                    Text("Send it by AirDrop, Messages or email; whoever opens it in Hermes gets their own copy. Later changes don't follow it: send a new copy, or share the trip live.")
                }
                if hasPrivate {
                    Section {
                        Toggle("Include confirmation codes", isOn: $includePrivate)
                    } footer: {
                        Text("Confirmation codes and booking details such as seats and door codes. Leave this off unless everyone you send it to should have them.")
                    }
                }
                if hasFiles {
                    Section {
                        Label("Files on plans aren't included.", systemImage: "paperclip")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Send a copy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: includePrivate) {
                copied = false
                file = write()
            }
        }
    }

    /// The file, named for the trip, in a folder of its own so the name can be the trip's.
    private func write() -> URL? {
        let name = state.trip.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        let dir = FileManager.default.temporaryDirectory.appending(path: "share-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: (name.isEmpty ? "Trip" : name) + ".json")
        return (try? data.write(to: url)) != nil ? url : nil
    }
}

/// Moves a trip from this phone to your Hermes server, so the people on it see it and
/// every change live.
struct PublishSheet: View {
    let tripId: String
    let onDone: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var me = ""
    @State private var emails: [String: String] = [:]
    @State private var working: String?
    @State private var error: String?
    @State private var connecting = false
    @State private var result: Publish.Result?

    private var state: TripState? { model.store(for: .local(tripId))?.state }
    private var host: String { model.server?.host ?? "your server" }

    var body: some View {
        NavigationStack {
            Form {
                if !model.serverReady {
                    Section {
                        Button("Connect a server…") { connecting = true }
                    } footer: {
                        Text("Sharing live needs a Hermes server: yours (it can run on a Mac that stays on) or a friend's. Without one, send a copy instead.")
                    }
                } else if model.me?.canCreateTrips != true {
                    Text("\(host) doesn't let you create trips. Ask whoever runs it, or send a copy instead.")
                } else if let state {
                    form(state)
                }
            }
            .navigationTitle("Share live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working != nil) }
                if model.serverReady && model.me?.canCreateTrips == true {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Share") { publish() }
                            .disabled(working != nil || me.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $connecting) { ServerSheet() }
            .alert("Your trip is live", isPresented: Binding(get: { result != nil }, set: { _ in })) {
                Button("Open trip") { if let slug = result?.slug { onDone(slug) } }
            } message: {
                Text((result?.notes ?? []).joined(separator: "\n\n"))
            }
            .onAppear {
                if me.isEmpty { me = model.store(for: .local(tripId))?.memberId ?? state?.members.first?.id ?? "" }
            }
        }
        .interactiveDismissDisabled(working != nil)
    }

    @ViewBuilder private func form(_ state: TripState) -> some View {
        Section {
            Picker("You are", selection: $me) {
                ForEach(state.members) { Text($0.name).tag($0.id) }
            }
        } footer: {
            Text("You'll be the trip's admin on \(host).")
        }
        let others = state.members.filter { $0.id != me }
        if !others.isEmpty {
            Section {
                ForEach(others) { m in
                    TextField("\(m.name)'s email", text: Binding(get: { emails[m.id] ?? "" }, set: { emails[m.id] = $0 }))
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Invite by email (optional)")
            } footer: {
                Text("They sign in with a code emailed to them. Anyone without an email is left off for now, with their votes and their place on bookings; you can invite them later.")
            }
        }
        Section {
            if let working {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(working).foregroundStyle(.secondary)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        } footer: {
            Text("The trip moves to \(host): it leaves this phone's list and comes back as a live trip, which still opens offline. Files on plans are uploaded too.")
        }
    }

    private func publish() {
        working = "Starting…"
        error = nil
        Task {
            do {
                let r = try await model.publish(tripId, me: me, emails: emails) { step in working = step }
                working = nil
                if r.notes.isEmpty { onDone(r.slug) } else { result = r }
            } catch {
                working = nil
                self.error = error.localizedDescription
            }
        }
    }
}
