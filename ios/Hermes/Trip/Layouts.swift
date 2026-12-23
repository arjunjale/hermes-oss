import SwiftUI
import HermesCore
import HermesSync

// The three layouts of a trip. They share TripUI, so the selected plan and the day you're
// on survive folding and unfolding.

// MARK: - Compact: the Duo closed, or any phone

struct CompactTripView: View {
    let store: TripStore
    @Bindable var ui: TripUI
    var onClose: (() -> Void)?

    var body: some View {
        NavigationStack {
            Group {
                switch ui.tab {
                case .today:
                    TodayView(store: store, ui: ui)
                case .itinerary:
                    ItineraryList(store: store, ui: ui, compact: true)
                case .day:
                    VStack(spacing: 0) {
                        DayPager(store: store, ui: ui, span: 1)
                        CalendarBoard(store: store, ui: ui, days: [ui.focusDay], compact: true)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("View", selection: $ui.tab) {
                    Text("Today").tag(TripUI.Tab.today)
                    Text("Plan").tag(TripUI.Tab.itinerary)
                    Text("Day").tag(TripUI.Tab.day)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onClose?() } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("Trips")
                }
                ToolbarItem(placement: .principal) { TripTitle(store: store) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    TripMenu(store: store, ui: ui)
                    if store.can.edit {
                        Button { ui.composer = ComposerSeed(day: ui.tab == .itinerary ? nil : ui.focusDay) } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("New plan")
                    }
                }
            }
        }
        .sheet(isPresented: $ui.detailSheet) {
            if let id = ui.selected {
                NavigationStack {
                    PlanDetailView(store: store, ui: ui, itemId: id)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { ui.detailSheet = false } }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }
}

// MARK: - Open: the Duo opened flat, or an iPad

struct OpenTripView: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let width: CGFloat
    var onClose: (() -> Void)?

    private var sidebarWidth: CGFloat { min(360, max(300, width * 0.28)) }
    private static let inspectorWidth: CGFloat = 340

    /// On the Duo's inner screen there isn't room for the list, the board and the inspector at
    /// once: an open plan takes the list's place. A wide iPad keeps all three.
    private var showSidebar: Bool {
        switch ui.full {
        case .calendar: false
        case .list: true
        case nil: ui.selected == nil || width - sidebarWidth - Self.inspectorWidth >= CalendarBoard.minDayWidth * 3 + 60
        }
    }

    private var span: Int {
        fittingSpan(ui, width: width - (showSidebar ? sidebarWidth : 0) - (ui.selected != nil ? Self.inspectorWidth : 0))
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                if showSidebar {
                    ItineraryList(store: store, ui: ui, compact: false, fullScreen: true)
                        .frame(width: ui.full == .list ? nil : sidebarWidth)
                        .transition(.move(edge: .leading))
                }
                if ui.full != .list {
                    if showSidebar { Divider() }
                    VStack(spacing: 0) {
                        DayPager(store: store, ui: ui, span: span, fullScreen: true)
                        CalendarBoard(store: store, ui: ui, days: windowDays(store: store, ui: ui, span: span), compact: false, zooms: true)
                    }
                    .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy, value: showSidebar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onClose?() } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("Trips")
                }
                ToolbarItem(placement: .principal) { TripTitle(store: store) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    OnlineAvatars(store: store)
                    if ui.full != .list { SpanPicker(ui: ui) }
                    TripMenu(store: store, ui: ui)
                    if store.can.edit {
                        Button { ui.composer = ComposerSeed() } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New plan")
                    }
                }
            }
            .inspector(isPresented: Binding(get: { ui.selected != nil }, set: { if !$0 { ui.select(nil) } })) {
                if let id = ui.selected {
                    PlanPane(store: store, ui: ui, itemId: id, inspector: true)
                        .inspectorColumnWidth(min: 300, ideal: Self.inspectorWidth, max: 420)
                }
            }
        }
    }
}

// MARK: - Half open: two pages, split at the fold

struct HalfOpenTripView: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let sideBySide: Bool
    let size: CGSize
    var onClose: (() -> Void)?

    var body: some View {
        NavigationStack {
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                // First page: the calendar for the day (or three, if there's room), or the whole
                // trip's list if that's what is full screen.
                Group {
                    if ui.full == .list {
                        ItineraryList(store: store, ui: ui, compact: false, fullScreen: true)
                    } else {
                        VStack(spacing: 0) {
                            DayPager(store: store, ui: ui, span: span, fullScreen: true)
                            CalendarBoard(store: store, ui: ui, days: windowDays(store: store, ui: ui, span: span), compact: twoPages, zooms: !twoPages)
                        }
                    }
                }
                .frame(width: twoPages && sideBySide ? size.width / 2 : nil, height: twoPages && !sideBySide ? size.height / 2 : nil)
                if twoPages {
                    Divider()
                    // Second page: the plan you picked, else the day's list.
                    Group {
                        if let id = ui.selected {
                            PlanPane(store: store, ui: ui, itemId: id)
                        } else {
                            ItineraryList(store: store, ui: ui, compact: true, onlyDay: ui.focusDay, fullScreen: true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .animation(.snappy, value: twoPages)
            .onAppear(perform: followSelection)
            .onChange(of: ui.selected) { followSelection() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onClose?() } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("Trips")
                }
                ToolbarItem(placement: .principal) { TripTitle(store: store) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if ui.full == .calendar && !twoPages { SpanPicker(ui: ui) }
                    TripMenu(store: store, ui: ui)
                    if store.can.edit {
                        Button { ui.composer = ComposerSeed(day: ui.focusDay) } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New plan")
                    }
                }
            }
        }
    }

    /// The calendar page shows the day of the plan open on the other page.
    private func followSelection() {
        guard let id = ui.selected, let day = store.state.items[id]?.day,
              !windowDays(store: store, ui: ui, span: span).contains(day) else { return }
        ui.focusDay = day
    }

    /// Something on each side of the fold. A full-screen pane goes across it, until you open a plan.
    private var twoPages: Bool { ui.full == nil || ui.selected != nil }

    private var span: Int {
        guard twoPages else { return fittingSpan(ui, width: size.width) }
        let pageWidth = sideBySide ? size.width / 2 : size.width
        return pageWidth > 700 ? 3 : 1
    }
}

/// An open plan beside the calendar or the list, with a way to close it.
private struct PlanPane: View {
    let store: TripStore
    let ui: TripUI
    let itemId: String
    /// In an inspector, which brings its own margins and background.
    var inspector = false

    var body: some View {
        let plan = PlanDetailView(store: store, ui: ui, itemId: itemId)
        Group {
            if inspector { plan } else { plan.paneMargins() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            PaneBar(title: "Details") {
                PaneButton(symbol: "xmark", label: "Close plan") { withAnimation(.snappy) { ui.select(nil) } }
            }
        }
    }
}

/// How many days the calendar shows side by side.
private struct SpanPicker: View {
    @Bindable var ui: TripUI

    var body: some View {
        Picker("Days", selection: $ui.span) {
            Text("1").tag(1)
            Text("3").tag(3)
            Text("7").tag(7)
        }
        .pickerStyle(.segmented)
        .frame(width: 120)
    }
}

// MARK: - Day navigation

/// The days that fit a calendar `width` wide at a readable size, up to the span picked.
private func fittingSpan(_ ui: TripUI, width: CGFloat) -> Int {
    let day = ui.full == .calendar && ui.selected == nil ? CalendarBoard.minDayWidthFullScreen : CalendarBoard.minDayWidth
    return max(1, min(ui.span, Int((width - 60) / day)))
}

/// The days the calendar shows: `span` days from the focus day, kept inside the trip.
func windowDays(store: TripStore, ui: TripUI, span: Int? = nil) -> [String] {
    let span = span ?? ui.span
    let all = Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate)
    guard !all.isEmpty else { return [] }
    let i = all.firstIndex(of: ui.focusDay) ?? 0
    let start = max(0, min(i, all.count - span))
    return Array(all[start..<min(all.count, start + span)])
}

/// Previous / next and the dates in view, above the calendar.
struct DayPager: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let span: Int
    /// Offer to give the calendar the whole screen (when there's a list beside it to hide).
    var fullScreen = false

    private var all: [String] { Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate) }

    var body: some View {
        let days = windowDays(store: store, ui: ui, span: span)
        let i = all.firstIndex(of: days.first ?? "") ?? 0
        HStack {
            Button { move(-span) } label: { Image(systemName: "chevron.left") }
                .disabled(i == 0)
                .accessibilityLabel("Earlier")
            Spacer()
            VStack(spacing: 0) {
                Text(days.count == 1 ? Fmt.dayLong(days[0]) : "\(Fmt.shortDate(days.first ?? "")) – \(Fmt.shortDate(days.last ?? ""))")
                    .font(.subheadline.weight(.semibold))
                Text(days.count == 1 ? "Day \(i + 1) of \(all.count) · \(cityLabel(days[0]))" : "Days \(i + 1)–\(i + days.count) of \(all.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onTapGesture(count: 2) { jumpToToday() }
            Spacer()
            Button { move(span) } label: { Image(systemName: "chevron.right") }
                .disabled(i + days.count >= all.count)
                .accessibilityLabel("Later")
            if fullScreen { FullScreenButton(ui: ui, pane: .calendar) }
        }
        .padding(.leading)
        .padding(.trailing, fullScreen ? 6 : nil)
        .padding(.vertical, fullScreen ? 0 : 6)
        .background(.bar)
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if abs(v.translation.width) > abs(v.translation.height) { move(v.translation.width < 0 ? span : -span) }
        })
    }

    private func cityLabel(_ day: String) -> String {
        let c = cityFor(store.state, day: day)
        return c.isEmpty ? Fmt.weekdayLong(day) : c
    }

    private func move(_ n: Int) {
        turnDays(store: store, ui: ui, from: windowDays(store: store, ui: ui, span: span), by: n)
    }

    private func jumpToToday() {
        let today = Fmt.now(in: store.state.trip.tz).day
        if all.contains(today) { ui.focusDay = today }
    }
}
