import SwiftUI
import UniformTypeIdentifiers
import HermesCore
import HermesSync

/// The board: columns = days, down = time of day (docs/VISION.md). Plans that overlap sit
/// side by side in lanes. Long-press a plan and drag to move it (snaps to 15 minutes, across
/// days too); drag its bottom edge to change how long it takes; double-tap empty time to
/// add a plan there; drop an idea from the list onto a day to schedule it.
struct CalendarBoard: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let days: [String]
    /// A small screen: no hour gutter labels on every line, tighter blocks.
    let compact: Bool

    @Environment(\.timeFormat24) private var h24
    @State private var drag: BoardDrag?
    @State private var scrolledFor: String?

    static let snapMin = 15
    private var gutter: CGFloat { h24 ? 34 : (compact ? 46 : 52) }

    private var settings: JSONObject { store.state.trip.settings ?? [:] }
    private var dayStart: Int { (settings["dayStart"]?.int ?? 6) * 60 }
    private var dayEnd: Int { min(24, max((settings["dayEnd"]?.int ?? 24), (settings["dayStart"]?.int ?? 6) + 4)) * 60 }
    private var hourH: CGFloat { ui.hourHeight }
    private var height: CGFloat { CGFloat(dayEnd - dayStart) / 60 * hourH }

    func y(_ min: Int) -> CGFloat { CGFloat(min - dayStart) / 60 * hourH }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        hourGutter
                        ForEach(Array(days.enumerated()), id: \.element) { index, day in
                            DayColumn(store: store, ui: ui, day: day, index: index, dayCount: days.count,
                                      dayStart: dayStart, dayEnd: dayEnd, compact: compact, drag: $drag)
                                .frame(height: height)
                                .zIndex(drag?.fromIndex == index ? 10 : 0)
                            if index < days.count - 1 { Divider() }
                        }
                    }
                    .background(alignment: .topLeading) { hourLines }
                    .coordinateSpace(.named("board"))
                    .padding(.bottom, 40)
                }
                .scrollDisabled(drag != nil)
                .onAppear { scrollToFirst(proxy) }
                .onChange(of: days) { scrollToFirst(proxy) }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .simultaneousGesture(MagnifyGesture().onChanged { v in
            ui.hourHeight = min(120, max(32, ui.hourHeight * (1 + (v.magnification - 1) * 0.08)))
        })
    }

    // MARK: Header: weekday, date, city and hotel per day

    private var header: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { day in
                DayHeader(store: store, day: day, compact: compact)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: Hours

    private var hourGutter: some View {
        // Real rows, one per hour, so each is a scroll anchor at its own height.
        VStack(spacing: 0) {
            ForEach(Array(stride(from: dayStart, to: dayEnd, by: 60)), id: \.self) { m in
                Text(hourLabel(m))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.trailing, 5)
                    .offset(y: m == dayStart ? 0 : -7)
                    .frame(width: gutter, height: hourH, alignment: .topTrailing)
                    .id("h\(m)")
            }
        }
        .frame(width: gutter, height: height, alignment: .top)
    }

    private var hourLines: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: dayStart, through: dayEnd, by: 60)), id: \.self) { m in
                Rectangle().fill(.separator.opacity(0.5)).frame(height: 0.5).offset(y: y(m))
            }
        }
        .padding(.leading, gutter)
        .frame(height: height, alignment: .topLeading)
    }

    private func hourLabel(_ m: Int) -> String {
        if h24 { return String(format: "%02d", (m / 60) % 24) }
        let h = (m / 60) % 24
        return h == 0 ? "12 AM" : h == 12 ? "Noon" : h < 12 ? "\(h) AM" : "\(h - 12) PM"
    }

    /// Opens at now (on a trip day) or just above the first plan.
    private func scrollToFirst(_ proxy: ScrollViewProxy) {
        let key = days.joined()
        guard scrolledFor != key else { return }
        scrolledFor = key
        let now = Fmt.now(in: store.state.trip.tz)
        var target: Int
        if days.contains(now.day) {
            target = now.min - 90
        } else {
            target = days.flatMap { scheduledOn(store.state, day: $0) }.compactMap(\.startMin).min() ?? 9 * 60
            target -= 30
        }
        let hour = max(dayStart, min(dayEnd - 60, (target / 60) * 60))
        DispatchQueue.main.async { proxy.scrollTo("h\(hour)", anchor: .top) }
    }
}

/// A plan being dragged across the board.
struct BoardDrag: Equatable {
    var id: String
    var fromIndex: Int
    var translation: CGSize
    var resizing: Bool
}

struct DayHeader: View {
    let store: TripStore
    let day: String
    let compact: Bool

    var body: some View {
        let today = Fmt.now(in: store.state.trip.tz).day == day
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(Fmt.weekday(day).uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(Fmt.dayNumber(day))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(today ? .white : .primary)
                    .padding(.horizontal, today ? 6 : 0)
                    .background { if today { Capsule().fill(.red) } }
            }
            if !compact {
                let city = cityFor(store.state, day: day)
                if !city.isEmpty {
                    Text(city).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let hotel = hotelFor(store.state, night: day) {
                Label(hotel.title, systemImage: "bed.double.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 4))
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// The hotel you sleep in on a night (check-in day up to, not including, check-out).
func hotelFor(_ state: TripState, night day: String) -> Booking? {
    state.bookings.values.first { $0.type == .hotel && $0.startDate <= day && day < $0.endDate }
}

// MARK: - One day

struct DayColumn: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let day: String
    let index: Int
    let dayCount: Int
    let dayStart: Int
    let dayEnd: Int
    let compact: Bool
    @Binding var drag: BoardDrag?

    @Environment(\.timeFormat24) private var h24
    @State private var dropTarget: Int?

    private var hourH: CGFloat { ui.hourHeight }
    func y(_ min: Int) -> CGFloat { CGFloat(min - dayStart) / 60 * hourH }

    var body: some View {
        let model = dayModel(store.state, day: day)
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                // Empty time: double-tap to add a plan there; ideas from the list drop here.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { p in
                        guard store.can.edit else { return }
                        ui.composer = ComposerSeed(day: day, startMin: minute(at: p.y), durationMin: 60)
                    }
                    .onTapGesture { ui.select(nil) }

                if let t = dropTarget {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .foregroundStyle(.secondary)
                        .frame(width: w - 4, height: hourH)
                        .offset(x: 2, y: y(t))
                }

                ForEach(model.gaps, id: \.self) { gap in
                    GapMark(store: store, ui: ui, gap: gap, width: w, y: y)
                }

                ForEach(model.placed, id: \.item.id) { p in
                    let item = p.item
                    let laneW = w / CGFloat(max(1, p.lanes))
                    BlockView(store: store, item: item, conflict: model.conflicts.contains(item.id),
                              selected: ui.selected == item.id, height: blockHeight(item), compact: compact)
                        .frame(width: max(20, laneW - 3), height: blockHeight(item))
                        .offset(x: CGFloat(p.lane) * laneW + 1, y: y(item.startMin ?? dayStart))
                        .offset(dragOffset(item))
                        .zIndex(drag?.id == item.id ? 5 : 1)
                        .onTapGesture { ui.select(item.id, sheet: compact && ui.tab != .day ? true : compact) }
                        .gesture(moveGesture(item, columnWidth: w), including: store.can.edit && !item.locked ? .all : .subviews)
                        .overlay(alignment: .bottom) {
                            if store.can.edit && !item.locked && ui.selected == item.id {
                                resizeHandle(item)
                                    .offset(x: CGFloat(p.lane) * laneW, y: y(item.startMin ?? dayStart) + blockHeight(item) - 10)
                                    .frame(width: max(20, laneW - 3), alignment: .center)
                            }
                        }
                        .contextMenu { BlockMenu(store: store, ui: ui, item: item) }
                }

                if let ghost = ghostSlot() {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .foregroundStyle(.primary.opacity(0.6))
                        .overlay(alignment: .topLeading) {
                            Text(Fmt.time(ghost.start, twelveHour: !h24))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .padding(4)
                        }
                        .frame(width: w - 4, height: y(ghost.start + ghost.dur) - y(ghost.start))
                        .offset(x: 2, y: y(ghost.start))
                        .allowsHitTesting(false)
                }

                NowLine(store: store, day: day, y: y)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
            .dropDestination(for: String.self, isEnabled: store.can.edit) { ids, session in
                dropTarget = nil
                guard let raw = ids.first, raw.hasPrefix("hermes-item:") else { return }
                let id = String(raw.dropFirst("hermes-item:".count))
                guard let item = store.state.items[id], !item.locked else { return }
                store.dispatch(.move(id: id, day: day, startMin: min(dayEnd - item.durationMin, minute(at: session.location.y))))
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: dropTarget = minute(at: session.location.y)
                default: dropTarget = nil
                }
            }
        }
    }

    private func minute(at y: CGFloat) -> Int {
        let m = dayStart + Int((y / hourH * 60).rounded())
        let snapped = (m / CalendarBoard.snapMin) * CalendarBoard.snapMin
        return max(dayStart, min(dayEnd - CalendarBoard.snapMin, snapped))
    }

    private func blockHeight(_ item: Item) -> CGFloat {
        max(compact ? 22 : 20, CGFloat(item.durationMin) / 60 * hourH - 2)
    }

    // MARK: Drag to move, drag the edge to resize

    private func dragOffset(_ item: Item) -> CGSize {
        guard let d = drag, d.id == item.id, !d.resizing else { return .zero }
        return d.translation
    }

    private func moveGesture(_ item: Item, columnWidth: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("board")))
            .onChanged { value in
                guard case .second(true, let d) = value else { return }
                if drag == nil { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                drag = BoardDrag(id: item.id, fromIndex: index, translation: d?.translation ?? .zero, resizing: false)
                columnW = columnWidth
            }
            .onEnded { value in
                defer { drag = nil }
                guard case .second(true, let d?) = value, let target = target(item, translation: d.translation, columnWidth: columnWidth) else { return }
                store.dispatch(.move(id: item.id, day: target.day, startMin: target.start))
            }
    }

    @State private var columnW: CGFloat = 100

    private func target(_ item: Item, translation: CGSize, columnWidth: CGFloat) -> (day: String, start: Int)? {
        guard let start = item.startMin else { return nil }
        let shift = Int((translation.width / max(1, columnWidth)).rounded())
        let days = Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate)
        guard let di = days.firstIndex(of: day) else { return nil }
        let newDay = days[max(0, min(days.count - 1, di + shift))]
        let raw = start + Int((translation.height / hourH * 60).rounded())
        let snapped = Int((Double(raw) / Double(CalendarBoard.snapMin)).rounded()) * CalendarBoard.snapMin
        return (newDay, max(0, min(24 * 60 - item.durationMin, snapped)))
    }

    /// Where a dragged plan would land, drawn in the target column.
    private func ghostSlot() -> (start: Int, dur: Int)? {
        guard let d = drag, let item = store.state.items[d.id] else { return nil }
        if d.resizing {
            guard item.day == day, let start = item.startMin else { return nil }
            return (start, resized(item, d.translation.height))
        }
        guard let t = target(item, translation: d.translation, columnWidth: columnW), t.day == day else { return nil }
        return (t.start, item.durationMin)
    }

    private func resized(_ item: Item, _ dy: CGFloat) -> Int {
        let raw = item.durationMin + Int((dy / hourH * 60).rounded())
        return max(CalendarBoard.snapMin, Int((Double(raw) / Double(CalendarBoard.snapMin)).rounded()) * CalendarBoard.snapMin)
    }

    private func resizeHandle(_ item: Item) -> some View {
        Capsule()
            .fill(.white)
            .overlay(Capsule().strokeBorder(item.kind.color, lineWidth: 2))
            .frame(width: 28, height: 8)
            .padding(8)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("board"))
                .onChanged { v in drag = BoardDrag(id: item.id, fromIndex: index, translation: v.translation, resizing: true) }
                .onEnded { v in
                    drag = nil
                    guard let start = item.startMin else { return }
                    store.dispatch(.resize(id: item.id, startMin: start, durationMin: resized(item, v.translation.height)))
                })
            .accessibilityLabel("Change how long it takes")
    }
}

// MARK: - A plan on the board

struct BlockView: View {
    let store: TripStore
    let item: Item
    let conflict: Bool
    let selected: Bool
    let height: CGFloat
    let compact: Bool

    @Environment(\.timeFormat24) private var h24

    var body: some View {
        let booking = item.bookingId.flatMap { store.state.bookings[$0] }
        let place = item.placeId.flatMap { store.state.places[$0] }
        let isNote = item.kind == .note
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: symbolFor(item, booking: booking))
                    .font(.caption2.weight(.bold))
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(height > 44 ? 2 : 1)
                Spacer(minLength: 0)
                if item.locked { Image(systemName: "lock.fill").font(.system(size: 8)) }
                if conflict { Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.yellow) }
            }
            if height > 34, let start = item.startMin {
                Text("\(Fmt.time(start, twelveHour: !h24))–\(Fmt.time(start + item.durationMin, twelveHour: !h24))")
                    .font(.caption2.monospacedDigit())
                    .opacity(0.85)
            }
            if height > 56, let place {
                Text(place.area ?? place.name)
                    .font(.caption2)
                    .opacity(0.85)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if height > 70, let booking, !booking.travelers.isEmpty, booking.travelers.count < store.state.members.count {
                AvatarStack(members: booking.travelers.compactMap { store.state.member($0) }, size: 14)
            }
        }
        .foregroundStyle(isNote ? Color.primary : .white)
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isNote ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(item.kind.color))
            if isNote {
                RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary, lineWidth: 2).padding(-1.5)
            } else if conflict {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.red, lineWidth: 1.5)
            }
        }
        .shadow(color: .black.opacity(selected ? 0.18 : 0), radius: 6, y: 2)
        .accessibilityElement(children: .combine)
        .accessibilityHint(item.locked ? "Booked; its time is fixed" : "Touch and hold to move")
    }
}

/// Travel time between two plans, and the red band when the connection doesn't fit.
struct GapMark: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let gap: Gap
    let width: CGFloat
    let y: (Int) -> CGFloat

    @Environment(\.timeFormat24) private var h24

    var body: some View {
        let top = y(gap.startMin)
        let bottom = y(gap.startMin + max(0, gap.gapMin))
        let h = max(0, bottom - top)
        ZStack {
            if gap.warn {
                Rectangle()
                    .fill(Color.red.opacity(0.12))
                    .overlay(Rectangle().strokeBorder(Color.red.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .frame(width: width - 4, height: max(16, h))
            }
            pill
        }
        .frame(width: width - 4, height: max(16, h))
        .offset(x: 2, y: top)
        .onTapGesture { ui.leg = LegTarget(from: gap.fromId, to: gap.toId) }
    }

    private var pill: some View {
        HStack(spacing: 3) {
            if let t = gap.travel {
                Image(systemName: t.mode.symbol)
                Text(Fmt.duration(t.minutes))
            }
            if gap.warn {
                Text("short \(Fmt.duration(gap.short)) · leave by \(Fmt.time(gap.leaveBy, twelveHour: !h24))")
            }
        }
        .font(.system(size: 9, weight: .semibold).monospacedDigit())
        .foregroundStyle(gap.warn ? .red : .secondary)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(.background, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// A red line at the current time on today's column.
struct NowLine: View {
    let store: TripStore
    let day: String
    let y: (Int) -> CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let now = Fmt.now(in: zoneOf(store.state, day: day), at: ctx.date)
            if now.day == day {
                HStack(spacing: 0) {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Rectangle().fill(.red).frame(height: 1.5)
                }
                .offset(x: -3, y: y(now.min) - 3.5)
                .allowsHitTesting(false)
            }
        }
    }
}

/// Long-press menu on a plan.
struct BlockMenu: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let item: Item

    var body: some View {
        Button { ui.select(item.id, sheet: true) } label: { Label("Open", systemImage: "info.circle") }
        if store.can.edit {
            if !item.locked && item.day != nil {
                Button { store.dispatch(.unschedule(id: item.id)) } label: { Label("Move to Unplanned", systemImage: "tray.and.arrow.down") }
            }
            if !item.locked {
                Button(role: .destructive) {
                    if ui.selected == item.id { ui.select(nil) }
                    store.dispatch(.delete(id: item.id))
                } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }
}

/// Asks the server's AI for every connection on a day.
func askAIForDay(store: TripStore, ui: TripUI, day: String) async {
    guard let api = store.client else { return }
    let items = scheduledOn(store.state, day: day).filter { $0.kind != .note }
    let pairs = zip(items, items.dropFirst()).map { (from: $0.0.id, to: $0.1.id) }
    guard !pairs.isEmpty else { store.show("Nothing to ask: this day has fewer than two plans."); return }
    ui.askingAI = true
    store.show("Asking AI for travel times…")
    defer { ui.askingAI = false }
    do {
        let n = try await api.askTravel(slug: store.slug, pairs: pairs, replace: false)
        store.show(n == 0 ? "No new travel times." : "Updated \(n) travel time\(n == 1 ? "" : "s").")
    } catch {
        store.show(error.localizedDescription)
    }
}
