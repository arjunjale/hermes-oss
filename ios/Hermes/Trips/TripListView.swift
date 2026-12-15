import SwiftUI
import UniformTypeIdentifiers
import HermesCore
import HermesSync

/// Your trips: on now, coming up, and past. Trips on this phone and, if you've connected a
/// Hermes server, the ones there.
struct TripListView: View {
    @Environment(AppModel.self) private var model
    @State private var open: TripRef?
    @State private var sheet: ListSheet?
    @State private var importing = false
    @State private var deleting: String?
    @State private var notice: String?

    enum ListSheet: Identifiable {
        case newTrip, settings, paste, server
        case shareCopy(String), publish(String)
        case result(ImportResult)

        var id: String {
            switch self {
            case .newTrip: "new"
            case .settings: "settings"
            case .paste: "paste"
            case .server: "server"
            case .shareCopy(let id): "copy:\(id)"
            case .publish(let id): "publish:\(id)"
            case .result(let r): "result:\(r.id)"
            }
        }
    }

    private struct Entry: Identifiable {
        var ref: TripRef
        var summary: TripSummary
        var source: TripCard.Source
        var id: String { ref.id }
    }

    private var entries: [Entry] {
        let phone = model.localTrips.map { Entry(ref: .local($0.id), summary: summarize($0.state, slug: $0.id), source: .phone) }
        let host = model.server?.host ?? ""
        let server = (model.me?.trips ?? []).filter { !$0.archived }
            .map { Entry(ref: .server($0.slug), summary: $0, source: .server(host)) }
        return phone + server
    }

    private var sections: [(String, [Entry])] {
        var now: [Entry] = [], next: [Entry] = [], past: [Entry] = []
        for e in entries {
            switch TripPhase(start: e.summary.startDate, end: e.summary.endDate, tz: e.summary.tz) {
            case .now: now.append(e)
            case .upcoming: next.append(e)
            case .past: past.append(e)
            }
        }
        return [("On now", now), ("Coming up", next.sorted { $0.summary.startDate < $1.summary.startDate }),
                ("Past", past.sorted { $0.summary.startDate > $1.summary.startDate })].filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    serverStatus
                    if sections.isEmpty && !model.loading {
                        empty
                    }
                    ForEach(sections, id: \.0) { title, trips in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
                                ForEach(trips) { e in
                                    Button { open = e.ref } label: { TripCard(trip: e.summary, source: e.source) }
                                        .buttonStyle(.plain)
                                        .contextMenu { menu(for: e) }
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
                    Button { sheet = .settings } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        addMenu
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add a trip")
                }
            }
            .overlay(alignment: .bottom) {
                if let notice {
                    Text(notice)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { self.notice = nil }
                }
            }
            .animation(.snappy, value: notice)
        }
        .task { await model.refresh() }
        .fullScreenCover(item: $open) { ref in
            if let store = model.store(for: ref) {
                TripScreen(store: store, onClose: {
                    model.closed(ref)
                    open = nil
                })
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .newTrip:
                NewTripSheet { ref in present(ref) }
            case .settings: SettingsSheet()
            case .paste: PasteTripSheet()
            case .server: ServerSheet()
            case .shareCopy(let id):
                if let saved = model.localTrips.first(where: { $0.id == id }) { ShareCopySheet(state: saved.state) }
            case .publish(let id):
                PublishSheet(tripId: id) { slug in present(.server(slug)) }
            case .result(let r):
                ImportResultSheet(result: r) { present(.local(r.tripId)) }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .text]) { result in
            if case .success(let url) = result { model.importFile(url) }
        }
        .onChange(of: model.imported?.id) {
            guard let r = model.imported else { return }
            model.imported = nil
            // Whatever was in front (the paste sheet, the file picker, a trip) closes first.
            sheet = nil
            open = nil
            Task {
                try? await Task.sleep(for: .milliseconds(550))
                sheet = .result(r)
            }
        }
        .onChange(of: model.openRequest) {
            guard let r = model.openRequest else { return }
            model.openRequest = nil
            present(r)
        }
        .alert("Couldn't add that trip", isPresented: Binding(get: { model.importError != nil }, set: { if !$0 { model.importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.importError ?? "")
        }
        .confirmationDialog("Delete this trip from your phone?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete trip", role: .destructive) {
                if let id = deleting { model.deleteLocal(id) }
            }
        } message: {
            Text("Its plans and files are removed from this phone. Copies you've shared aren't affected.")
        }
    }

    /// Opens a trip once any sheet or trip in front has gone (SwiftUI drops a cover
    /// presented while another presentation is still closing).
    private func present(_ ref: TripRef) {
        let wait = sheet != nil || open != nil
        sheet = nil
        open = nil
        Task {
            if wait { try? await Task.sleep(for: .milliseconds(550)) }
            open = ref
        }
    }

    // MARK: - Pieces

    @ViewBuilder private var addMenu: some View {
        Button { sheet = .newTrip } label: { Label("New trip", systemImage: "plus") }
        Button { sheet = .paste } label: { Label("Paste a trip", systemImage: "doc.on.clipboard") }
        Button { importing = true } label: { Label("Import a file…", systemImage: "square.and.arrow.down") }
        Divider()
        Button { copyGuide() } label: { Label("Copy instructions for Claude", systemImage: "text.badge.star") }
        Button { model.addSample() } label: { Label("Add the sample trip", systemImage: "sparkles") }
    }

    @ViewBuilder private func menu(for e: Entry) -> some View {
        if case .local(let id) = e.ref {
            Button { sheet = .shareCopy(id) } label: { Label("Send a copy…", systemImage: "square.and.arrow.up") }
            Button { sheet = .publish(id) } label: { Label("Share live…", systemImage: "person.2.wave.2") }
            Divider()
            Button(role: .destructive) { deleting = id } label: { Label("Delete…", systemImage: "trash") }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No trips yet", systemImage: "suitcase")
        } description: {
            Text("Start one here, or let Claude plan it: copy the instructions for Claude, paste them into Claude with your ideas, then paste its answer here. Trips stay on this phone.")
        } actions: {
            Button("New trip") { sheet = .newTrip }
                .buttonStyle(.borderedProminent)
            Button("Paste a trip") { sheet = .paste }
            Button("Copy instructions for Claude") { copyGuide() }
            Button("Add the sample trip") { model.addSample() }
        }
        .padding(.top, 40)
    }

    @ViewBuilder private var serverStatus: some View {
        if model.serverPhase == .signIn, let host = model.server?.host {
            HStack {
                Label("Sign in to \(host) to see trips shared with you.", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.footnote)
                Spacer()
                Button("Sign in") { sheet = .server }
                    .font(.footnote.weight(.semibold))
            }
        } else if let error = model.error, model.serverReady {
            Label(error, systemImage: "wifi.exclamationmark")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func copyGuide() {
        UIPasteboard.general.string = TripFileGuide.text
        show("Copied. Paste it into Claude, then tell it about your trip.")
    }

    private func show(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if notice == text { notice = nil }
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 5 ? "Up late" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }
}

struct TripCard: View {
    /// As the web app words it: plans on the calendar, then ideas not yet on a day.
    private var stats: String {
        let scheduled = trip.plans - trip.unplanned
        var bits = [scheduled == 0 ? "Nothing planned yet" : "\(scheduled) \(scheduled == 1 ? "plan" : "plans")"]
        if trip.unplanned > 0 { bits.append("\(trip.unplanned) \(trip.unplanned == 1 ? "idea" : "ideas")") }
        return bits.joined(separator: " · ")
    }

    enum Source: Equatable {
        case phone
        case server(String)
    }

    let trip: TripSummary
    var source: Source = .phone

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
            HStack {
                Text(Fmt.range(trip.startDate, trip.endDate))
                Spacer()
                switch source {
                case .phone: Label("On this phone", systemImage: "iphone")
                case .server(let host): Label(host, systemImage: "person.2.wave.2").lineLimit(1)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .labelStyle(SmallLabel())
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
                Text(stats)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top) // as tall as the others in its row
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

/// An icon and a caption, tighter than the default label.
struct SmallLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title.font(.caption)
        }
    }
}

struct NewTripSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onCreated: (TripRef) -> Void
    @AppStorage(AppModel.myNameKey) private var savedName = ""
    @State private var name = ""
    @State private var myName = ""
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(6 * 86_400)
    @State private var tz = TimeZone.current.identifier
    @State private var live = false
    @State private var error: String?
    @State private var saving = false

    private var canGoLive: Bool { model.serverReady && model.me?.canCreateTrips == true }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like Japan in spring", text: $name)
                    DatePicker("First day", selection: $start, displayedComponents: .date)
                    DatePicker("Last day", selection: $end, in: start..., displayedComponents: .date)
                    Picker("Time zone", selection: $tz) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text(Fmt.zoneCity($0) + " · " + $0).tag($0) }
                    }
                }
                Section {
                    TextField("Your name", text: $myName)
                        .textContentType(.givenName)
                } footer: {
                    Text("Add the people coming along from the trip's menu.")
                }
                if canGoLive, let host = model.server?.host {
                    Section {
                        Picker("Keep it", selection: $live) {
                            Text("On this phone").tag(false)
                            Text("On \(host)").tag(true)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } footer: {
                        Text(live ? "Everyone you invite sees it and every change live." : "You can share it live later.")
                    }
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
            .onAppear { if myName.isEmpty { myName = savedName } }
        }
    }

    private func create() {
        saving = true
        Task {
            do {
                let ref = try await model.createTrip(name: name.trimmingCharacters(in: .whitespaces), start: Fmt.localDayString(start),
                                                     end: Fmt.localDayString(max(start, end)), tz: tz, myName: myName, live: live && canGoLive)
                onCreated(ref)
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("timeFormat") private var timeFormat = "12h"
    @AppStorage("theme") private var theme = "system"
    @AppStorage(AppModel.myNameKey) private var myName = ""
    @State private var connecting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $myName)
                        .textContentType(.givenName)
                } header: {
                    Text("You")
                } footer: {
                    Text("When you add a trip from a file, Hermes uses this to find you on it.")
                }
                Section {
                    Picker("Theme", selection: Binding(get: { theme }, set: { model.setPref("theme", $0) })) {
                        Text("Match my device").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    Picker("Clock", selection: Binding(get: { timeFormat }, set: { model.setPref("timeFormat", $0) })) {
                        Text("12-hour").tag("12h")
                        Text("24-hour").tag("24h")
                    }
                } header: {
                    Text("Display")
                } footer: {
                    if model.serverReady { Text("Also saved to your account on \(model.server?.host ?? "your server"), so the Hermes website uses them too.") }
                }
                server
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $connecting) { ServerSheet() }
        }
    }

    @ViewBuilder private var server: some View {
        Section {
            switch model.serverPhase {
            case .none:
                Button("Connect a server…") { connecting = true }
            case .signIn:
                LabeledContent("Server", value: model.server?.host ?? "–")
                Button("Sign in…") { connecting = true }
                Button("Forget this server", role: .destructive) { model.forgetServer() }
            case .ready:
                LabeledContent("Email", value: model.me?.email ?? "–")
                LabeledContent("Server", value: model.server?.host ?? "–")
                if model.me?.owner == true { LabeledContent("Role", value: "Site owner") }
                Button("Sign out", role: .destructive) { model.signOut() }
                Button("Forget this server", role: .destructive) { model.forgetServer() }
            }
        } header: {
            Text("Sharing live (optional)")
        } footer: {
            Text("A Hermes server lets the people on a trip see it and every change live. Without one, your trips stay on this phone and you can send copies.")
        }
    }
}
