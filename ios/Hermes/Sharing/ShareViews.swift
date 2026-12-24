import SwiftUI
import UniformTypeIdentifiers
import HermesCore
import HermesSync

/// Sends a trip out of the app: as text for a friend to read, or as a JSON file that Hermes
/// (or Claude) opens. Nothing needs a server. It's a copy: later changes don't follow it.
struct ExportSheet: View {
    let state: TripState
    @Environment(\.dismiss) private var dismiss
    @AppStorage("timeFormat") private var timeFormat = "12h"
    @State private var format = Format.text
    @State private var includePrivate = false
    @State private var file: URL?
    @State private var copied = false

    private enum Format { case text, json }

    private var hasPrivate: Bool {
        state.bookings.values.contains { !$0.confirmation.isEmpty || !($0.details ?? [:]).isEmpty }
    }
    private var hasFiles: Bool { state.items.values.contains { !($0.attachments ?? []).isEmpty } }
    private var data: Data { TripFile.write(state, includePrivate: includePrivate) }
    private var itinerary: TripText? {
        TripText(state, range: Fmt.range, day: Fmt.day, time: { Fmt.time($0, twelveHour: timeFormat != "24h") })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Format", selection: $format) {
                        Text("Text").tag(Format.text)
                        Text("JSON").tag(Format.json)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                switch format {
                case .text: textSections
                case .json: jsonSections
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: format) { copied = false }
            .task(id: includePrivate) {
                copied = false
                file = write()
            }
        }
    }

    // MARK: Text

    @ViewBuilder private var textSections: some View {
        if let itinerary {
            Section {
                ShareLink(item: itinerary.plain, subject: Text(state.trip.name),
                          preview: SharePreview(state.trip.name, icon: Image(systemName: "suitcase"))) {
                    Label("Send the itinerary", systemImage: "square.and.arrow.up")
                }
                copyButton("Copy the itinerary") { UIPasteboard.general.items = [itinerary.pasteboardItem] }
            } footer: {
                Text("For anyone to read. Ideas without a day, notes, costs and confirmation codes aren't in it.")
            }
            Section("Preview") {
                ForEach(Array(itinerary.parts.enumerated()), id: \.offset) { _, part in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(part.heading).font(.subheadline.weight(.bold))
                        Text(part.lines.joined(separator: "\n")).font(.subheadline).lineSpacing(3)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowSeparator(.hidden)
                }
            }
        } else {
            Section {
                Text("There's nothing to send yet. Give a plan a day and a time, and it shows up here.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: JSON

    @ViewBuilder private var jsonSections: some View {
        Section {
            if let file {
                ShareLink(item: file, preview: SharePreview(state.trip.name, icon: Image(systemName: "suitcase"))) {
                    Label("Send the trip file", systemImage: "square.and.arrow.up")
                }
            }
            copyButton("Copy the JSON") { UIPasteboard.general.string = String(decoding: data, as: UTF8.self) }
        } footer: {
            Text("For someone with Hermes, who gets their own copy of the whole trip, or for Claude to work on. Later changes don't follow it: send it again, or share the trip live.")
        }
        if hasPrivate {
            Section {
                Toggle("Include confirmation codes", isOn: $includePrivate).tint(.switchOn)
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

    private func copyButton(_ title: String, copy: @escaping () -> Void) -> some View {
        Button {
            copy()
            copied = true
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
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

private extension TripText {
    /// Bare text, plus the same with bold headings for apps that take it (Notes, Mail).
    var pasteboardItem: [String: Any] {
        var item: [String: Any] = [UTType.utf8PlainText.identifier: plain]
        let regular = UIFont(name: "Helvetica", size: 13) ?? .systemFont(ofSize: 13)
        let bold = UIFont(name: "Helvetica-Bold", size: 13) ?? .boldSystemFont(ofSize: 13)
        let rich = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            rich.append(NSAttributedString(string: (i == 0 ? "" : "\n") + part.heading + "\n", attributes: [.font: bold]))
            rich.append(NSAttributedString(string: part.lines.joined(separator: "\n") + "\n", attributes: [.font: regular]))
        }
        if let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length),
                                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            item[UTType.rtf.identifier] = rtf
        }
        return item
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
            Text("The trip moves to \(host) and becomes a live one, files on plans included. It's still saved whole on this phone, so it opens even if you lose the server.")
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
