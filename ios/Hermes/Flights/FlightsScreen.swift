import SwiftUI
import HermesCore
import HermesSync

/// Everywhere you've flown: a globe you can turn, and a panel with your flights, airports and passport.
///
/// Closed, the panel slides up over the globe. Open, it stands beside it; half open, each gets a page.
struct FlightsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("globeStyle") private var style = GlobeStyle.satellite
    @Environment(\.colorScheme) private var scheme
    @State private var ui = FlightsUI()
    @State private var drag: CGFloat = 0

    /// Whether its tab is in front: a globe nobody sees needn't turn.
    var showing: Bool

    private var book: FlightBook { model.flights }

    var body: some View {
        PostureReader { posture, _ in
            GeometryReader { geo in
                let fit = Fit(posture, size: geo.size, safe: geo.safeAreaInsets, stop: ui.panel, drag: drag)
                ZStack(alignment: fit.alignment) {
                    Color.black.ignoresSafeArea()
                    globe(fit)
                        .ignoresSafeArea()
                    controls(fit)
                    panel(fit)
                        .frame(width: fit.panel.width, height: fit.panel.height + fit.below)
                        .offset(y: fit.below)
                        .opacity(ui.replay == nil ? 1 : 0)
                        .offset(ui.replay == nil ? .zero : fit.away)
                        .allowsHitTesting(ui.replay == nil)
                        .accessibilityHidden(ui.replay != nil)
                    if let r = ui.replay {
                        ReplayBar(replay: r, log: book.log) { withAnimation(.smooth) { ui.replay = nil } }
                            .padding(16)
                            .frame(maxWidth: 440)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    UndoToast(book: book)
                        // Over the globe, clear of the map's buttons.
                        .padding(.leading, 12)
                        .padding(.trailing, ui.replay == nil ? fit.beside + 68 : 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .sheet(item: $ui.sheet) { FlightSheetView(sheet: $0) }
        .environment(ui)
        .onChange(of: model.openedFlights, initial: true) {
            guard let f = model.openedFlights else { return }
            model.openedFlights = nil
            ui.sheet = nil
            Task {
                // Whatever was in front closes first.
                try? await Task.sleep(for: .milliseconds(600))
                ui.sheet = .review(f.found, f.from)
            }
        }
        // A trip file was opened: it's shown with the trips.
        .onChange(of: model.imported?.id) { if model.imported != nil { ui.sheet = nil } }
        .onChange(of: model.importError) { if model.importError != nil { ui.sheet = nil } }
        .onChange(of: book.log.flights.count) { _, n in
            if n == 0 { ui.path = []; ui.year = nil }
            // A page about a flight that's gone.
            ui.path.removeAll { if case .flight(let id) = $0 { !book.log.flights.contains { $0.id == id } } else { false } }
        }
    }

    // MARK: Pieces

    private func globe(_ fit: Fit) -> some View {
        GlobeView(scene: GlobeScene(log: book.log, year: ui.year, page: ui.page), style: style,
                  covered: ui.replay == nil ? fit.covered : fit.open, spins: showing && ui.sheet == nil && ui.panel != .full, replay: ui.replay) { tap in
            withAnimation(.snappy) {
                switch tap {
                case .airport(let c): ui.show(.airport(c))
                case .route(let r):
                    let on = book.log.flights(on: .route(r))
                    ui.show(on.count == 1 ? .flight(on[0].id) : .route(r))
                case .nothing: if ui.path.isEmpty { if fit.slides, ui.panel != .low { ui.panel = .low } } else { ui.path = [] }
                }
            }
        }
        .accessibilityLabel("Globe with the airports you've been to")
    }

    @ViewBuilder private func controls(_ fit: Fit) -> some View {
        if ui.replay == nil {
            VStack(spacing: 10) {
                Menu {
                    Picker("Map", selection: $style) {
                        ForEach(GlobeStyle.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                } label: { GlobeButton(symbol: style.symbol) }
                    .accessibilityLabel("Map style")
                if book.stats(year: ui.year).count > 0 {
                    Button {
                        guard let r = Replay(log: book.log, year: ui.year) else { return }
                        withAnimation(.smooth) { ui.path = []; ui.replay = r }
                    } label: { GlobeButton(symbol: "play.fill") }
                        .accessibilityLabel("Play your flights")
                }
            }
            .padding(12)
            .padding(.trailing, fit.beside)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .opacity(fit.slides && ui.panel == .full ? 0 : 1)
        }
    }

    private func panel(_ fit: Fit) -> some View {
        VStack(spacing: 0) {
            if fit.slides {
                Capsule().fill(.tertiary)
                    .frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity)
                    .frame(height: 18)
                    .contentShape(Rectangle())
                    .gesture(slide(fit))
                    .accessibilityElement()
                    .accessibilityLabel("Panel")
                    .accessibilityAdjustableAction { d in
                        withAnimation(.snappy) { ui.panel = PanelStop(rawValue: ui.panel.rawValue + (d == .increment ? 1 : -1)) ?? ui.panel }
                    }
            }
            NavigationStack(path: $ui.path) {
                FlightsHome(slide: fit.slides ? slide(fit) : nil)
                    .navigationDestination(for: FlightPage.self) { FlightPageView(page: $0) }
            }
            .safeAreaPadding(.bottom, fit.below)
        }
        .background(Color.panel)
        .clipShape(fit.shape)
        .overlay { fit.shape.stroke(.white.opacity(scheme == .dark ? 0.12 : 0), lineWidth: 1) }
        .shadow(color: .black.opacity(0.35), radius: 18)
    }

    private func slide(_ fit: Fit) -> AnyGesture<Void> {
        AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag = $0.translation.height }
            .onEnded { g in
                let to = fit.nearest(to: fit.height(ui.panel) - g.predictedEndTranslation.height)
                withAnimation(.snappy(duration: 0.32)) { ui.panel = to; drag = 0 }
            }
            .map { _ in })
    }

    /// Where the panel goes and how much of the globe it hides.
    struct Fit {
        var alignment = Alignment.bottom
        var panel = CGSize.zero
        var covered = UIEdgeInsets.zero
        /// The insets with the panel out of the way.
        var open = UIEdgeInsets.zero
        /// Where it goes when it's put away.
        var away = CGSize.zero
        var slides = false
        /// How much of the side it takes, inside the safe area.
        var beside: CGFloat { alignment == .trailing ? panel.width : 0 }
        /// How far it reaches past the safe area, to the edge of the screen.
        var below: CGFloat = 0
        private var size = CGSize.zero

        init(_ posture: Posture, size: CGSize, safe: EdgeInsets, stop: PanelStop, drag: CGFloat) {
            self.size = size
            below = safe.bottom
            open = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom + 90, right: 0)
            covered = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom, right: 0)
            switch posture {
            case .compact:
                slides = true
                open.bottom = safe.bottom + 180
                let h = min(height(.full), max(height(.low) - 20, height(stop) - drag))
                panel = CGSize(width: size.width, height: h)
                away = CGSize(width: 0, height: h)
                // Past halfway the globe is out of sight, so it needn't move.
                covered.bottom += min(h, height(.half))
            case .open:
                alignment = .trailing
                panel = CGSize(width: min(420, size.width * 0.42), height: size.height)
                away = CGSize(width: panel.width, height: 0)
                covered.right = panel.width + safe.trailing
            case .halfOpen(true):
                alignment = .trailing
                // Up to the hinge.
                panel = CGSize(width: (size.width + safe.leading - safe.trailing) / 2, height: size.height)
                away = CGSize(width: panel.width, height: 0)
                covered.right = panel.width + safe.trailing
            case .halfOpen(false):
                panel = CGSize(width: size.width, height: (size.height + safe.top - safe.bottom) / 2)
                away = CGSize(width: 0, height: panel.height)
                covered.bottom += panel.height
            }
        }

        func height(_ s: PanelStop) -> CGFloat {
            switch s {
            case .low: 112
            case .half: size.height * 0.54
            case .full: size.height - 6
            }
        }

        func nearest(to h: CGFloat) -> PanelStop { PanelStop.allCases.min { abs(height($0) - h) < abs(height($1) - h) }! }

        var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous) }
    }
}

private struct GlobeButton: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
            .environment(\.colorScheme, .dark)
    }
}

// MARK: - The panel's first page

struct FlightsHome: View {
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    let slide: AnyGesture<Void>?

    var body: some View {
        @Bindable var ui = ui
        let book = model.flights
        // Only flights still to come, say from a trip, is no log yet.
        let none = book.stats().count == 0
        VStack(spacing: 0) {
            header(book, none: none)
                .contentShape(Rectangle())
                .gesture(slide, isEnabled: slide != nil)
            if none {
                NoFlights(ahead: book.log.inOrder.filter { !book.log.flown($0) })
            } else {
                Picker("Show", selection: $ui.tab) {
                    ForEach(FlightTab.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                switch ui.tab {
                case .flights: FlightList()
                case .airports: AirportList()
                case .passport: PassportView()
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .background(Color.panel)
    }

    private func header(_ book: FlightBook, none: Bool) -> some View {
        let s = book.stats(year: ui.year)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Menu {
                    Picker("When", selection: Binding(get: { ui.year }, set: { y in withAnimation(.snappy) { ui.year = y } })) {
                        Text("All time").tag(Int?.none)
                        ForEach(book.log.years(), id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(none ? "Flights" : ui.year.map(String.init) ?? "All time").font(.title2.bold())
                        if !none { Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary) }
                    }
                    .foregroundStyle(Color.primary)
                }
                .disabled(none)
                Text(none ? "Every airport you've been to" : [counted(s.count, "flight"), counted(s.airports.count, "airport"), counted(s.countries.count, "country", "countries")].joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            Button { ui.sheet = .add } label: {
                Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(.fill.tertiary, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add flights")
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, slide == nil ? 14 : 2)
        .padding(.bottom, 10)
    }
}

func counted(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")" }

private struct NoFlights: View {
    @Environment(FlightsUI.self) private var ui
    /// Flights that haven't left yet.
    let ahead: [LoggedFlight]

    var body: some View {
        PanelList {
            VStack(spacing: 14) {
                Text("Where have you flown?")
                    .font(.title3.weight(.semibold))
                Text("Hermes can find your flights in your calendar and email, or you can type them in. They stay on this phone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    Button { ui.sheet = .calendar } label: { Label("Look in my calendar", systemImage: "calendar").frame(maxWidth: .infinity, minHeight: 32) }
                        .prominentButton()
                    Button { ui.sheet = .mail } label: { Label("Look in my email", systemImage: "envelope").frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.bordered)
                    Button { ui.sheet = .new } label: { Label("Type one in", systemImage: "airplane").frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.bordered)
                    Button("Other ways to add flights") { ui.sheet = .add }
                        .buttonStyle(.borderless)
                        .font(.subheadline.weight(.medium))
                        .padding(.top, 4)
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: 360)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            if !ahead.isEmpty {
                Section(panel: "Coming up") { FlightRows(flights: ahead, year: false) }
            }
        }
    }
}

extension View {
    /// Scrolling a list in a half-raised panel raises it the rest of the way; pulling down at the top lowers it.
    func panelScroll() -> some View { modifier(PanelScroll()) }
}

private struct PanelScroll: ViewModifier {
    @Environment(FlightsUI.self) private var ui
    @State private var dragging = false

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, new in dragging = new == .interacting }
            .onScrollGeometryChange(for: Int.self) { g in
                let y = g.contentOffset.y + g.contentInsets.top
                return y > 24 ? 1 : y < -56 ? -1 : 0
            } action: { _, pull in
                guard dragging else { return }
                if pull == 1, ui.panel != .full { withAnimation(.snappy(duration: 0.32)) { ui.panel = .full } }
                if pull == -1, ui.panel == .full { withAnimation(.snappy(duration: 0.32)) { ui.panel = .half } }
            }
    }
}

// MARK: - The replay's counters

private struct ReplayBar: View {
    @Bindable var replay: Replay
    let log: FlightLog
    let close: () -> Void
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        let f = replay.flights[replay.index], flown = replay.done ? replay.flights.count : replay.index + 1
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(f.from) → \(f.to)")
                    .font(.title3.bold().monospaced())
                Spacer()
                Text(Fmt.monthYear(f.date))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack {
                number(flown, flown == 1 ? "flight" : "flights")
                number(replay.airports, replay.airports == 1 ? "airport" : "airports")
                number(Int(unit.from(km: replay.km)), unit.long)
            }
            HStack(spacing: 10) {
                if !replay.done {
                    Button { replay.paused.toggle() } label: { Label(replay.paused ? "Play" : "Pause", systemImage: replay.paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity) }
                }
                Button(action: close) { Text("Done").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.glass)
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .environment(\.colorScheme, .dark)
    }

    private func number(_ n: Int, _ what: String) -> some View {
        VStack(spacing: 0) {
            Text(n.formatted()).font(.title2.weight(.semibold).monospacedDigit())
            Text(what).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// "Added 12 flights · Undo"
private struct UndoToast: View {
    let book: FlightBook

    var body: some View {
        Group {
            if let t = book.undoTitle {
                HStack(spacing: 14) {
                    Text(t).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                    Button("Undo") { withAnimation { book.undo() } }
                        .font(.subheadline.weight(.bold))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: book.undoCount) {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled { withAnimation { book.clearUndo() } }
                }
            }
        }
        .animation(.snappy, value: book.undoTitle)
    }
}
