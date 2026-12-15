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

    private var sidebarWidth: CGFloat { min(340, max(280, width * 0.28)) }
    private static let inspectorWidth: CGFloat = 340
    /// Narrower than this and a day column can't show a plan's title.
    private static let minDayWidth: CGFloat = 150

    /// On the Duo's inner screen there isn't room for the list, the board and the inspector at
    /// once: an open plan takes the list's place. A wide iPad keeps all three.
    private var showSidebar: Bool {
        ui.selected == nil || width - sidebarWidth - Self.inspectorWidth >= Self.minDayWidth * 3 + 60
    }

    /// The days that fit at a readable width, up to the span picked.
    private var span: Int {
        let board = width - (showSidebar ? sidebarWidth : 0) - (ui.selected != nil ? Self.inspectorWidth : 0) - 60
        return max(1, min(ui.span, Int(board / Self.minDayWidth)))
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                if showSidebar {
                    ItineraryList(store: store, ui: ui, compact: false)
                        .frame(width: sidebarWidth)
                        .transition(.move(edge: .leading))
                    Divider()
                }
                VStack(spacing: 0) {
                    DayPager(store: store, ui: ui, span: span)
                    CalendarBoard(store: store, ui: ui, days: windowDays(store: store, ui: ui, span: span), compact: false)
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
                    Picker("Days", selection: $ui.span) {
                        Text("1").tag(1)
                        Text("3").tag(3)
                        Text("7").tag(7)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                    TripMenu(store: store, ui: ui)
                    if store.can.edit {
                        Button { ui.composer = ComposerSeed() } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New plan")
                    }
                }
            }
            .inspector(isPresented: Binding(get: { ui.selected != nil }, set: { if !$0 { ui.select(nil) } })) {
                if let id = ui.selected {
                    PlanDetailView(store: store, ui: ui, itemId: id)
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
                // First page: the calendar for the day (or three, if there's room).
                VStack(spacing: 0) {
                    DayPager(store: store, ui: ui, span: pageSpan)
                    CalendarBoard(store: store, ui: ui, days: windowDays(store: store, ui: ui, span: pageSpan), compact: true)
                }
                .frame(width: sideBySide ? size.width / 2 : nil, height: sideBySide ? nil : size.height / 2)
                Divider()
                // Second page: the plan you picked, else the day's list.
                Group {
                    if let id = ui.selected {
                        PlanDetailView(store: store, ui: ui, itemId: id)
                    } else {
                        ItineraryList(store: store, ui: ui, compact: true, onlyDay: ui.focusDay)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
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
                    if ui.selected != nil {
                        Button { ui.select(nil) } label: { Image(systemName: "list.bullet") }
                            .accessibilityLabel("Show the day")
                    }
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
              !windowDays(store: store, ui: ui, span: pageSpan).contains(day) else { return }
        ui.focusDay = day
    }

    private var pageSpan: Int {
        let pageWidth = sideBySide ? size.width / 2 : size.width
        return pageWidth > 700 ? 3 : 1
    }
}

// MARK: - Day navigation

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
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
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
        let days = windowDays(store: store, ui: ui, span: span)
        guard let first = days.first, let i = all.firstIndex(of: first) else { return }
        let j = max(0, min(all.count - 1, i + n))
        withAnimation(.snappy) { ui.focusDay = all[j] }
    }

    private func jumpToToday() {
        let today = Fmt.now(in: store.state.trip.tz).day
        if all.contains(today) { withAnimation(.snappy) { ui.focusDay = today } }
    }
}
