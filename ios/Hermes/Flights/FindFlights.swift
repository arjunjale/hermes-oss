import SwiftUI
import AuthenticationServices
import EventKit
import UniformTypeIdentifiers
import HermesCore
import HermesSync

/// Ways to fill the log in: look for flights, bring them from another app, or type them.
struct AddFlightsSheet: View {
    enum Way: Hashable { case calendar, mail, paste }
    var start: Way?

    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    @AppStorage("flightsFromTrips") private var fromTrips = true

    var body: some View {
        FinderStack {
            switch start {
            case .calendar: CalendarFinder()
            case .mail: MailFinder()
            case .paste: PasteFinder()
            case nil: hub
            }
        }
    }

    private var hub: some View {
        List {
            Section {
                way(.calendar, "calendar", .red, "My calendar", "Finds flights in the calendars on this phone")
                way(.mail, "envelope.fill", .blue, "My email", "Finds bookings and tickets airlines have sent you")
                way(.paste, "doc.on.clipboard.fill", .orange, "A file, or text I've copied", "From Flighty, TripIt, myFlightradar24, Claude, a spreadsheet…")
                Button {
                    ui.sheet = nil
                    Task { try? await Task.sleep(for: .milliseconds(550)); ui.sheet = .new }
                } label: { WayRow(symbol: "airplane", color: .indigo, title: "Type one in", detail: "Where from, where to and the day is enough") }
                    .buttonStyle(.plain)
            } footer: {
                Text("Everything is read on this phone. You see what was found before anything is added.")
            }
            Section {
                FollowCalendarToggle(title: "Flights in my calendar")
                Toggle("Flights in my trips", isOn: Binding(get: { fromTrips }, set: { fromTrips = $0; model.followTrips() })).tint(.switchOn)
            } header: {
                Text("Add by themselves")
            } footer: {
                Text("\(FollowCalendarToggle.about) Flights booked in your Hermes trips work the same way. They count once you've flown them.")
            }
            AirportWatchSection()
        }
        .navigationTitle("Add flights")
    }

    private func way(_ w: Way, _ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        NavigationLink {
            switch w {
            case .calendar: CalendarFinder()
            case .mail: MailFinder()
            case .paste: PasteFinder()
            }
        } label: { WayRow(symbol: symbol, color: color, title: title, detail: detail) }
    }
}

private struct WayRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// A sheet that finds flights, then shows them for you to choose from.
struct FinderStack<Root: View>: View {
    @ViewBuilder var root: Root
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            root
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .environment(\.closeFinder, CloseFinder(close: dismiss))
    }
}

struct CloseFinder { var close: DismissAction? }
extension EnvironmentValues { @Entry var closeFinder = CloseFinder(close: nil) }

/// What a finder came back with, pushed for review.
struct Findings: Hashable, Identifiable {
    var found: [FoundFlight]
    var skipped: [String] = []
    var from: String
    var id: String { from + (found.first?.id ?? "") + "\(found.count)" }
}

// MARK: - The calendar

/// Reads events on a background thread, with an event store of its own.
enum CalendarReader {
    struct Source: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        var account: String
        var color: UInt32
    }

    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static var refused: Bool { [.denied, .restricted, .writeOnly].contains(EKEventStore.authorizationStatus(for: .event)) }

    static func ask() async -> Bool { (try? await EKEventStore().requestFullAccessToEvents()) ?? false }

    static func sources() -> [Source] {
        EKEventStore().calendars(for: .event).filter { $0.type != .birthday }.map { c in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            UIColor(cgColor: c.cgColor).getRed(&r, green: &g, blue: &b, alpha: nil)
            func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, v * 255))) }
            return Source(id: c.calendarIdentifier, title: c.title, account: c.source?.title ?? "", color: byte(r) << 16 | byte(g) << 8 | byte(b))
        }
        .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
    }

    /// Goes back a year at a time: the calendar answers for at most four at once.
    nonisolated static func flights(skipping skip: Set<String>, from: Date, to: Date, progress: @escaping @Sendable (_ year: Int, _ events: Int, _ flights: Int) -> Void) async -> (found: [FoundFlight], calendars: Set<String>) {
        await Task.detached(priority: .userInitiated) {
            let store = EKEventStore()
            let calendars = store.calendars(for: .event).filter { $0.type != .birthday && !skip.contains($0.calendarIdentifier) }
            guard !calendars.isEmpty else { return ([], []) }
            var out: [FoundFlight] = [], used: Set<String> = [], seen: Set<String> = [], events = 0, end = to
            let cal = Calendar.current
            while end > from, !Task.isCancelled {
                let start = max(from, cal.date(byAdding: .year, value: -1, to: end) ?? from)
                store.enumerateEvents(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars)) { e, _ in
                    events += 1
                    let calendar = e.calendar?.calendarIdentifier ?? ""
                    used.insert(calendar)
                    let title = e.title ?? "", place = e.location ?? "", notes = String((e.notes ?? "").prefix(4000))
                    guard e.status != .canceled, mayBeFlight(title: title, location: place, notes: notes), let left = e.startDate, let landed = e.endDate else { return }
                    let id = "\(e.calendarItemExternalIdentifier ?? e.eventIdentifier ?? title)\(e.hasRecurrenceRules ? ":\(Int(left.timeIntervalSince1970))" : "")"
                    // An event over New Year is in both years.
                    guard seen.insert(id).inserted else { return }
                    let event = CalendarEvent(id: id, title: title, location: place, notes: notes, start: left, end: landed, allDay: e.isAllDay,
                                              tz: e.timeZone?.identifier ?? TimeZone.current.identifier)
                    if var f = readFlight(event) { f.calendar = calendar; out.append(f) }
                }
                progress(cal.component(.year, from: start), events, out.count)
                end = start
            }
            return (out, used)
        }.value
    }
}

/// Turns noticing flights on or off, and says what's in its way.
struct AirportWatchSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let watch = model.airportWatch
        Section {
            Toggle("Flights my phone notices", isOn: Binding(get: { watch.isOn }, set: { watch.turn(on: $0) })).tint(.switchOn)
            if let t = watch.trouble {
                VStack(alignment: .leading, spacing: 8) {
                    Label(say(t), systemImage: "exclamationmark.triangle.fill").font(.footnote).labelStyle(.titleAndIcon)
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                        .font(.footnote.weight(.semibold))
                }
            }
        } footer: {
            Text("When your phone goes from one airport to another, Hermes adds the flight, even if it isn't open. It can't tell the airline or the times. It needs your location set to Always, and goes by cell towers and Wi-Fi, so it uses little battery. Only the last place and airport are kept, on this phone.")
        }
        .animation(.snappy, value: watch.trouble)
    }

    private func say(_ t: AirportWatch.Trouble) -> String {
        switch t {
        case .refused: "Hermes can't see your location. In Settings, tap Location and choose Always."
        case .onlyInUse: "Hermes can only see your location while it's open, and it won't be when you land. In Settings, tap Location and choose Always."
        case .vague: "Hermes only gets a rough location, too rough to tell an airport. In Settings, tap Location and turn on Precise Location."
        case .noRefresh: "Background App Refresh is off for Hermes, so it may miss flights when it isn't open."
        }
    }
}

/// Turns following the calendar on or off, asking to read it if need be.
struct FollowCalendarToggle: View {
    static let about = "Hermes looks each time you open it, and adds new flights. If one that's still ahead is moved or taken off your calendar, it's changed here too. You can undo each time."
    let title: String
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var refused = false

    var body: some View {
        Toggle(title, isOn: Binding(get: { model.followsCalendar }, set: { on in
            Task {
                if on, !(await model.askForCalendar()) { refused = true; return }
                model.followsCalendar = on
            }
        }))
        .tint(.switchOn)
        .alert("Hermes can't read your calendar", isPresented: $refused) {
            Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
            Button("Not now", role: .cancel) {}
        } message: { Text("In Settings, choose Calendars, then Full Access. Hermes only reads: it never adds or changes events.") }
    }
}

struct CalendarFinder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @AppStorage("skippedCalendars") private var skipped = ""
    @State private var sources: [CalendarReader.Source] = []
    @State private var scanning: Task<Void, Never>?
    @State private var progress = (year: 0, events: 0, flights: 0)
    @State private var findings: Findings?
    @State private var nothing = false

    private var allowed: Bool { model.calendarAllowed }
    private var skip: Set<String> { Set(skipped.split(separator: "\n").map(String.init)) }

    var body: some View {
        List {
            if CalendarReader.refused && !allowed {
                Section {
                    Text("Hermes isn't allowed to read your calendar.")
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                } footer: { Text("Choose Calendars, then Full Access. Hermes only reads: it never adds or changes events.") }
            } else {
                Section {
                    if scanning != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { ProgressView(); Text(progress.year == 0 ? "Looking…" : "Looking at \(String(progress.year))…").font(.headline) }
                            Text("\(progress.events.formatted()) events · \(counted(progress.flights, "flight"))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                        }
                        Button("Stop", role: .cancel) { scanning?.cancel() }
                    } else {
                        Button(action: scan) { Label("Find my flights", systemImage: "sparkle.magnifyingglass").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                            .prominentButton()
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                } footer: {
                    Text(nothing ? "There were no flights in \(progress.events.formatted()) events. An event counts if it names a flight, like “UA 837” or “SFO to NRT”."
                         : "Looks through every event, back to the start, for flight numbers and airports. It happens on this phone, and nothing in your calendar changes.")
                }
                if !sources.isEmpty {
                    Section("Calendars to look in") {
                        ForEach(sources) { s in
                            Toggle(isOn: Binding(get: { !skip.contains(s.id) }, set: { on in
                                var k = skip
                                if on { k.remove(s.id) } else { k.insert(s.id) }
                                skipped = k.sorted().joined(separator: "\n")
                            })) {
                                HStack(spacing: 10) {
                                    Circle().fill(Color(uiColor: UIColor(hex: s.color))).frame(width: 10, height: 10)
                                    VStack(alignment: .leading) { Text(s.title); if !s.account.isEmpty { Text(s.account).font(.caption).foregroundStyle(.secondary) } }
                                }
                            }
                            .tint(.switchOn)
                        }
                    }
                }
                Section {
                    FollowCalendarToggle(title: "Add new flights by themselves")
                } footer: { Text(FollowCalendarToggle.about) }
                Section {
                    Text("Only seeing the last month? Your phone may not have your older events. In the Settings app, open Apps, then Calendar, then Sync, and choose All Events. Give it a few minutes and look again.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("My calendar")
        .navigationDestination(item: $findings) { f in ReviewFlights(found: f.found, skipped: f.skipped, from: f.from) }
        .onAppear { if allowed { sources = CalendarReader.sources() } }
        .onChange(of: allowed) { if allowed { sources = CalendarReader.sources() } }
        .onDisappear { scanning?.cancel() }
    }

    private func scan() {
        nothing = false
        progress = (0, 0, 0)
        scanning = Task {
            guard await model.askForCalendar() else { scanning = nil; return }
            let now = Date()
            let (found, _) = await withTaskCancellationHandler {
                await CalendarReader.flights(skipping: skip, from: Date(timeIntervalSince1970: 631_152_000), to: now.addingTimeInterval(400 * 86_400)) { y, e, f in
                    Task { @MainActor in progress = (y, e, f) }
                }
            } onCancel: {}
            let stopped = Task.isCancelled
            scanning = nil
            let all = model.flights.log.completed(found)
            if all.isEmpty { nothing = !stopped } else { findings = Findings(found: all, from: "your calendar") }
        }
    }
}

// MARK: - Email

struct MailFinder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.webAuthenticationSession) private var webSignIn
    @AppStorage("mailAccount") private var saved = Data()
    @State private var email = ""
    @State private var password = ""
    @State private var host = ""
    @State private var everything = false
    @State private var scanning: Task<Void, Never>?
    @State private var progress = MailProgress()
    @State private var error: String?
    @State private var findings: Findings?
    @State private var nothing = false

    private var account: MailAccount? { try? JSONDecoder().decode(MailAccount.self, from: saved) }
    private var lookup: MailAccount.Lookup { MailAccount.provider(for: email.trimmingCharacters(in: .whitespaces)) }
    private static func key(_ email: String) -> String { "mail:\(email.lowercased())" }

    /// Nil when this copy of the app wasn't given a client ID.
    private static let google: GoogleSignIn? = {
        var standIn: URL?
        #if DEBUG
        standIn = ProcessInfo.processInfo.environment["HERMES_GOOGLE_STANDIN"].flatMap(URL.init)
        #endif
        return GoogleSignIn(clientID: Bundle.main.object(forInfoDictionaryKey: "HermesGoogleClientID") as? String ?? "", standIn: standIn)
    }()

    var body: some View {
        List {
            if scanning != nil { working } else if let account, Keychain.token(for: Self.key(account.email)) != nil { ready(account) } else { signIn }
        }
        .navigationTitle("My email")
        .navigationDestination(item: $findings) { f in ReviewFlights(found: f.found, skipped: f.skipped, from: f.from) }
        .onDisappear { scanning?.cancel() }
    }

    private var working: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack { ProgressView(); Text(step).font(.headline) }
                if progress.step == .reading, progress.of > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.of))
                    Text("\(progress.done.formatted()) of \(counted(progress.of, "email")) · \(counted(progress.flights, "flight"))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                } else if progress.of > 0 {
                    Text("\(counted(progress.of, "email")) to read").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Button("Stop", role: .cancel) { scanning?.cancel() }
        } footer: {
            if account?.isGoogle == true {
                Text("Your whole mailbox was searched, and these are the emails that look like they're about flights. Google lets an app open about 100 a minute, so this can take a while. Keep Hermes open.")
            } else {
                Text("This can take a few minutes for a big mailbox. Keep Hermes open.")
            }
        }
    }

    private var step: String {
        switch progress.step {
        case .connecting: "Connecting…"
        case .searching: "Searching all your mail…"
        case .sorting: "Picking out travel emails…"
        case .reading: "Reading the ones about flights…"
        }
    }

    @ViewBuilder private func ready(_ a: MailAccount) -> some View {
        Section {
            LabeledContent("Account", value: a.email)
            if let c = a.checked {
                LabeledContent("Last checked", value: c.formatted(date: .abbreviated, time: .omitted))
                Toggle("Look through everything again", isOn: $everything).tint(.switchOn)
            }
            Button { scan(a) } label: { Label(a.checked == nil || everything ? "Find my flights" : "Check for new ones", systemImage: "sparkle.magnifyingglass").font(.headline) }
        } footer: { problem }
        Section {
            Button("Remove this account", role: .destructive) {
                if a.isGoogle, let google = Self.google, let key = Keychain.token(for: Self.key(a.email)) { Task { await google.forget(key) } }
                Keychain.setToken(nil, for: Self.key(a.email))
                saved = Data()
                email = a.isGoogle ? "" : a.email
                nothing = false; error = nil
            }
        } footer: { Text(a.isGoogle ? "Your flights stay. Google stops letting Hermes read your mail." : "Your flights stay. The app password is deleted from this phone.") }
    }

    @ViewBuilder private var problem: some View {
        if let error { Text(error).foregroundStyle(.red) } else if nothing { Text("No flights in the emails there.") } else {
            Text("Emails are opened read-only and stay unread. They're read on this phone, and only the flights are kept.")
        }
    }

    @ViewBuilder private var signIn: some View {
        if let google = Self.google {
            Section {
                Button { signIn(with: google) } label: { Text("Sign in with Google").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                    .prominentButton()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                if let error, email.isEmpty { Text(error).foregroundStyle(.red) } else { Text("For Gmail. Google lets Hermes read your mail and nothing else: it can't send, change or delete any.") }
            }
        }
        Section {
            TextField("Email address", text: $email)
                .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            if case .closed = lookup {} else if email.contains("@") {
                SecureField("App password", text: $password).textContentType(.password)
                if case .unknown(let guess) = lookup {
                    LabeledContent("Mail server") {
                        TextField(guess, text: $host).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    }
                }
            }
        } header: {
            if Self.google != nil { Text("Another account") }
        } footer: {
            if Self.google == nil || !email.isEmpty { problem }
        }
        if case .closed(let who) = lookup, email.contains("@") {
            Section {
                Text("\(who) only lets in apps it has approved, so Hermes can't look there. You can save your flight emails as files and add those, or ask Claude to go through your mail.")
                NavigationLink("Add a file, or text I've copied") { PasteFinder() }
            }
        } else if email.contains("@") {
            Section {
                Button { start() } label: { Text("Find my flights").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                    .prominentButton()
                    .disabled(password.isEmpty || !email.contains("."))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if case .known(let p) = lookup {
                Section("Getting an app password") {
                    Text(steps(p)).font(.subheadline)
                    if let u = URL(string: p.passwordPage) { Button("Open \(p.name)'s page") { openURL(u) } }
                }
            } else {
                Section { Text("Use your mail password, or an app password if your provider has them.").font(.footnote).foregroundStyle(.secondary) }
            }
        } else {
            Section {
                Label("Works with Gmail, iCloud, Yahoo, Fastmail and most others", systemImage: "envelope")
                Label("Nothing is sent, moved or marked as read", systemImage: "eye")
                Label("Your phone talks to your mail provider directly, with nobody in between", systemImage: "iphone")
            }
            .font(.subheadline)
        }
    }

    private func steps(_ p: MailAccount.Provider) -> String {
        switch p.name {
        case "Gmail": "An app password is a separate one, just for this, that you can cancel at any time. Your usual password won't work.\n\n1. Open Google's page below and sign in.\n2. Name it Hermes and tap Create.\n3. Copy the 16 letters and paste them above.\n\nGoogle only offers this once 2-Step Verification is on."
        case "iCloud": "An app password is a separate one, just for this, that you can cancel at any time.\n\n1. Open Apple's page below and sign in.\n2. Choose App-Specific Passwords, then the plus button, and name it Hermes.\n3. Copy it and paste it above."
        default: "\(p.name) wants a separate password for this, called an app password. You can cancel it at any time.\n\nMake one on the page below, name it Hermes, then copy it and paste it above."
        }
    }

    private func signIn(with google: GoogleSignIn) {
        email = ""; error = nil; nothing = false
        Task {
            do {
                let attempt = google.begin()
                let back = try await webSignIn.authenticate(using: attempt.page, callback: .customScheme(google.scheme), additionalHeaderFields: [:])
                let key = try await google.finish(back, attempt)
                let a = MailAccount.google(try await GmailReader.address(google, key))
                Keychain.setToken(key.refresh, for: Self.key(a.email))
                saved = (try? JSONEncoder().encode(a)) ?? Data()
                scan(a)
            } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private func start() {
        let e = email.trimmingCharacters(in: .whitespaces)
        let h: String = switch lookup {
        case .known(let p): p.host
        case .unknown(let guess): host.trimmingCharacters(in: .whitespaces).isEmpty ? guess : host.trimmingCharacters(in: .whitespaces)
        case .closed: ""
        }
        scan(MailAccount(email: e, host: h), password: password)
    }

    private func scan(_ a: MailAccount, password new: String? = nil) {
        guard let secret = new ?? Keychain.token(for: Self.key(a.email)) else { return }
        error = nil; nothing = false
        progress = MailProgress()
        // A couple of months over again: bookings change after they're made.
        let since = everything ? nil : a.checked.map { $0.addingTimeInterval(-60 * 86_400) }
        scanning = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false; scanning = nil }
            do {
                let told: @Sendable (MailProgress) -> Void = { p in Task { @MainActor in progress = p } }
                let found: [FoundFlight]
                if a.isGoogle {
                    guard let google = Self.google else { throw MailError.signedOut }
                    found = try await GmailReader.flights(google, GoogleKey(refresh: secret), since: since, progress: told)
                } else {
                    found = try await MailReader.flights(in: a, password: secret, since: since, progress: told)
                }
                // It let us in, so it's worth keeping.
                var a = a
                a.checked = Date()
                Keychain.setToken(secret, for: Self.key(a.email))
                saved = (try? JSONEncoder().encode(a)) ?? Data()
                password = ""; everything = false
                if found.isEmpty { nothing = true } else { findings = Findings(found: model.flights.log.completed(found), from: "your email") }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
                if error as? MailError == .signedOut { Keychain.setToken(nil, for: Self.key(a.email)); saved = Data(); email = "" }
            }
        }
    }
}

// MARK: - Files and pasted text

struct PasteFinder: View {
    @State private var picking = false
    @State private var error: String?
    @State private var findings: Findings?
    @State private var copied = false

    var body: some View {
        List {
            Section {
                Button { picking = true } label: { Label("Choose files…", systemImage: "folder") }
                HStack {
                    Text("Text you've copied")
                    Spacer()
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in read(strings.joined(separator: "\n").data(using: .utf8).map { [($0, "")] } ?? []) }
                    }
                    .tint(.underWhite)
                    .buttonBorderShape(.capsule)
                }
            } footer: {
                if let error { Text(error).foregroundStyle(.red) } else { Text("A spreadsheet or JSON file, a calendar file (.ics), saved emails (.eml or .mbox), or the text of a booking.") }
            }
            Section("From another app") {
                how("Flighty", "Settings, then Account Data, then Export My Flights.")
                how("myFlightradar24", "On its website: Settings, then Export.")
                how("OpenFlights", "On its website: Settings, then Backup.")
                how("TripIt", "Turn on calendar sharing in its settings, then use My calendar here.")
                how("App in the Air", "The text file it emailed you when you asked for your data.")
            }
            Section {
                Button {
                    UIPasteboard.general.string = FlightGuide.text
                    copied = true
                } label: { Label(copied ? "Copied" : "Copy instructions for Claude", systemImage: copied ? "checkmark" : "text.badge.star") }
            } header: { Text("With Claude") } footer: {
                Text("Paste these into Claude along with whatever you have: emails, screenshots, a list from memory. If your Claude is connected to your email, it can look there itself. Then copy its answer and paste it above.")
            }
        }
        .navigationTitle("Files and text")
        .navigationDestination(item: $findings) { f in ReviewFlights(found: f.found, skipped: f.skipped, from: f.from) }
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            read(urls.compactMap { u in
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                return (try? Data(contentsOf: u)).map { ($0, u.lastPathComponent) }
            })
        }
    }

    private static let types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .json, .plainText, .text, .emailMessage, .calendarEvent, .html]
        + ["mbox", "eml", "ics", "csv"].compactMap { UTType(filenameExtension: $0) }

    private func how(_ app: String, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(app).font(.subheadline.weight(.semibold)); Text(what).font(.footnote).foregroundStyle(.secondary) }
    }

    private func read(_ files: [(Data, String)]) {
        error = nil
        guard !files.isEmpty else { return }
        Task {
            let out = await FlightFiles.read(files)
            if out.found.isEmpty { error = out.skipped.first ?? FlightFileError.notFlights.localizedDescription } else { findings = out }
        }
    }
}

/// Reads files off the main thread: a mailbox can be big.
enum FlightFiles {
    nonisolated static func read(_ files: [(Data, String)]) async -> Findings {
        await Task.detached(priority: .userInitiated) {
            var found: [FoundFlight] = [], skipped: [String] = [], from = "what you copied"
            for (data, name) in files {
                do {
                    let f = try readFlightFile(data, name: name)
                    found += f.found
                    skipped += f.skipped
                    from = ["Flighty", "myFlightradar24", "OpenFlights", "App in the Air", "Hermes"].contains(f.kind) ? f.kind : files.count > 1 ? "\(files.count) files" : name.isEmpty ? from : name
                } catch { skipped.append((name.isEmpty ? "" : "\(name): ") + error.localizedDescription) }
            }
            return Findings(found: found, skipped: skipped, from: from)
        }.value
    }
}

/// What to give Claude to get a list this app can read.
enum FlightGuide {
    static let text = """
    I keep a log of every flight I've taken, in an app called Hermes. Please make a list of my flights from what I give you. \
    If you can search my email or calendar, look there too, as far back as it goes: booking confirmations, e-tickets, itineraries, boarding passes and receipts from airlines and travel sites.

    Answer with one JSON code block in this shape, one entry for each takeoff (a trip with a connection is two entries):

    ```json
    {"flights": [
      {"date": "2023-10-01", "from": "BLR", "to": "DEL", "flight": "6E 2134", "departs": "06:10", "arrives": "08:55",
       "airline": "IndiGo", "aircraft": "Airbus A320neo", "registration": "", "seat": "14C", "class": "economy", "reason": "leisure", "confirmation": "PQR45T", "note": ""}
    ]}
    ```

    Rules:
    - date, from and to are required. from and to are three-letter airport codes. date is the day it left, as YYYY-MM-DD.
    - Times are 24-hour local times at each airport. If it lands on another day, write arrives as "2023-10-02T08:55".
    - class is economy, premium, business or first. reason is leisure, business, crew or other.
    - Leave out anything you don't know. Don't guess dates, times or flight numbers.
    - If a flight was changed, use the last version. Leave out cancelled flights, and flights booked for other people.
    - After the list, tell me about anything you weren't sure of.
    """
}

// MARK: - Choosing what to add

struct ReviewFlights: View {
    let skipped: [String]
    let from: String
    @Environment(AppModel.self) private var model
    @Environment(\.closeFinder) private var finder
    @State private var found: [FoundFlight]
    @State private var on: Set<String> = []
    @State private var editing: FoundFlight?
    @State private var placing = true
    @State private var extra: [String: Airport] = [:]
    @State private var showSkipped = false
    @State private var ready = false

    init(found: [FoundFlight], skipped: [String], from: String) {
        _found = State(initialValue: found)
        self.skipped = skipped
        self.from = from
    }

    private var log: FlightLog {
        var l = model.flights.log
        l.airports.merge(extra) { a, _ in a }
        return l
    }

    var body: some View {
        let log = log
        let new = found.filter { $0.state == .new && $0.doubt == nil && placed($0, log) }
        let check = found.filter { $0.state == .new && ($0.doubt != nil || !placed($0, log)) }
        let adds = found.filter { if case .adds = $0.state { true } else { false } }
        let known = found.count { $0.state == .known }
        List {
            if ready && new.isEmpty && check.isEmpty && adds.isEmpty {
                ContentUnavailableView("Nothing new", systemImage: "checkmark.circle", description: Text("\(known == 1 ? "The flight" : "All \(known) flights") in \(from) \(known == 1 ? "is" : "are") in your log already."))
            }
            if !check.isEmpty {
                Section { ForEach(check) { row($0, log) } } header: { Text("Check these") } footer: { Text("Hermes wasn't sure about \(check.count == 1 ? "this one" : "these"). Tap the pencil to fix one, or tick it if it's right.") }
            }
            if !new.isEmpty {
                Section { ForEach(new) { row($0, log) } } header: {
                    HStack {
                        Text(counted(new.count, "flight"))
                        Spacer()
                        let ids = Set(new.map(\.id))
                        Button(ids.isSubset(of: on) ? "None" : "All") { if ids.isSubset(of: on) { on.subtract(ids) } else { on.formUnion(ids) } }.font(.subheadline)
                    }
                    .textCase(nil)
                }
            }
            if !adds.isEmpty {
                Section { ForEach(adds) { row($0, log) } } header: { Text("More about flights you have") } footer: { Text("Fills in what's blank, like a seat or a time. Nothing you've written is changed.") }
            }
            if known > 0, !(new.isEmpty && check.isEmpty && adds.isEmpty) { Section { Text("\(counted(known, "more")) \(known == 1 ? "is" : "are") in your log already.").foregroundStyle(.secondary) } }
            if !skipped.isEmpty {
                Section {
                    DisclosureGroup("\(counted(skipped.count, "line")) left out", isExpanded: $showSkipped) { ForEach(Array(skipped.prefix(100).enumerated()), id: \.offset) { Text($0.element).font(.footnote) } }
                }
            }
        }
        .navigationTitle("Found in \(from)")
        .navigationBarBackButtonHidden(false)
        .safeAreaInset(edge: .bottom) {
            if !on.isEmpty {
                Button(action: add) { Text(adding).font(.headline).frame(maxWidth: .infinity, minHeight: 36) }
                    .prominentButton()
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.bar)
            } else if new.isEmpty && check.isEmpty {
                Button { finder.close?() } label: { Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 36) }
                    .prominentButton()
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .task { await setUp() }
        .sheet(item: $editing) { f in
            FlightForm(target: .found(f) { g in
                guard let i = found.firstIndex(where: { $0.id == f.id }) else { return }
                found[i].flight = g
                found[i].doubt = nil
                on.insert(f.id)
            })
        }
    }

    private func placed(_ f: FoundFlight, _ log: FlightLog) -> Bool { log.airport(f.flight.from) != nil && log.airport(f.flight.to) != nil }

    private func row(_ f: FoundFlight, _ log: FlightLog) -> some View {
        HStack(spacing: 10) {
            Button {
                guard placed(f, log) else { editing = f; return }
                if on.contains(f.id) { on.remove(f.id) } else { on.insert(f.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: on.contains(f.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(on.contains(f.id) ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tertiary))
                    VStack(alignment: .leading, spacing: 3) {
                        FlightRow(flight: f.flight, log: log, narrow: true)
                        if let d = placed(f, log) ? f.doubt : f.doubt ?? missing(f, log) { Text("\(Image(systemName: "questionmark.circle.fill")) \(d)").font(.caption.weight(.medium)).foregroundStyle(.orange) }
                        if f.doubt != nil, !f.origin.isEmpty { Text("“\(f.origin)”").font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on.contains(f.id) ? .isSelected : [])
            if f.state == .new {
                Button { editing = f } label: { Image(systemName: "pencil").font(.subheadline.weight(.semibold)).frame(width: 34, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Edit")
            }
        }
    }

    /// "Add 5 flights", "Add 5, fill in 1"
    private var adding: String {
        let picked = found.filter { on.contains($0.id) }, new = picked.count { $0.state == .new }, rest = picked.count - new
        return new == 0 ? "Fill in \(counted(rest, "flight"))" : rest == 0 ? "Add \(counted(new, "flight"))" : "Add \(new), fill in \(rest)"
    }

    private func missing(_ f: FoundFlight, _ log: FlightLog) -> String {
        let lost = [f.flight.from, f.flight.to].filter { log.airport($0) == nil && !$0.isEmpty }
        return lost.isEmpty ? "Which airports?" : placing ? "Looking up \(lost.joined(separator: " and "))…" : "Hermes doesn't know \(lost.joined(separator: " or "))"
    }

    private func setUp() async {
        guard !ready else { return }
        found = model.flights.log.compare(found)
        on = Set(found.filter { $0.doubt == nil && $0.state != .known && placed($0, model.flights.log) }.map(\.id))
        ready = true
        // Small airports the app has no record of: Apple Maps knows most by their code.
        let lost = Set(found.flatMap { [$0.flight.from, $0.flight.to] }).filter { $0.count == 3 && model.flights.log.airport($0) == nil }
        for code in lost.sorted().prefix(30) {
            guard let h = await MapSearch.airports(code).first(where: { $0.name.contains(code) || $0.name.localizedCaseInsensitiveContains("airport") }), let tz = h.tz else { continue }
            extra[code] = Airport(code: code, city: town(city: h.city, region: h.region).isEmpty ? h.name : town(city: h.city, region: h.region), tz: tz, country: h.country, lat: h.lat, lon: h.lng)
        }
        placing = false
    }

    private func add() {
        let picked = found.filter { on.contains($0.id) }
        let used = Set(picked.flatMap { [$0.flight.from, $0.flight.to] })
        let new = picked.count { $0.state == .new }
        model.flights.change(new > 0 ? "Added \(counted(new, "flight"))" : "Updated \(counted(picked.count, "flight"))") { l in
            for (c, a) in extra where used.contains(c) { l.airports[c] = a }
            l.add(picked)
            // What you've left unticked isn't added by itself later.
            for f in found where f.state == .new && !on.contains(f.id) { if let r = f.flight.ref, r.hasPrefix("cal:") { l.dismissed.insert(r) } }
        }
        finder.close?()
    }
}
