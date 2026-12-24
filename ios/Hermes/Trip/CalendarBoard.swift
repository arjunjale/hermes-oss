import SwiftUI
import HermesCore
import HermesSync

/// The board: columns = days, down = time of day (docs/VISION.md). Plans that overlap sit
/// side by side in lanes. Hold empty time and drag to make a plan; hold a plan to pick it up,
/// then drag it anywhere (the calendar scrolls and turns days under your finger) or let go for
/// its handles and actions. Tap empty time to mark an hour, swipe sideways for other days, and
/// drop an idea from the list onto a day to schedule it.
struct CalendarBoard: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let days: [String]
    /// A small screen: no hour gutter labels on every line, tighter blocks.
    let compact: Bool
    /// Tapping a date switches between that day alone and several.
    var zooms = false

    @Environment(\.timeFormat24) private var h24
    @State private var drag: BoardDrag?
    @State private var position = ScrollPosition(idType: String.self)
    @State private var scroll = BoardScroll()
    @State private var width: CGFloat = 0
    @State private var slide = BoardSlide()
    /// While they slide, the days on either side are drawn too.
    @State private var sliding = false
    @State private var pinchedFrom: CGFloat?
    @State private var spanBefore = 3

    /// Narrower than this and a day column can't show a plan's title.
    static let minDayWidth: CGFloat = 150
    /// Full screen, a week is worth narrower columns.
    static let minDayWidthFullScreen: CGFloat = 100
    private var gutter: CGFloat { h24 ? 34 : (compact ? 46 : 52) }

    private var scale: BoardScale {
        let settings: JSONObject = store.state.trip.settings ?? [:]
        let open = settings["dayStart"]?.int ?? 6
        return BoardScale(open: open * 60, close: min(24, max(settings["dayEnd"]?.int ?? 24, open + 4)) * 60,
                          hourHeight: ui.hourHeight, compact: compact)
    }

    private var columnWidth: CGFloat { max(1, (width - gutter) / CGFloat(max(1, days.count))) }

    var body: some View {
        let scale = scale
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    hourGutter(scale)
                    columns(scale)
                }
                .frame(height: scale.height, alignment: .top)
                .background(alignment: .topLeading) { hourLines(scale) }
                .contentShape(Rectangle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .gesture(BoardHold(respond: respond, on: handle))
                .overlay(alignment: .topLeading) { activeLayer(scale) }
                .padding(.bottom, 40)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { g in
                [g.contentOffset.y + g.contentInsets.top, g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom, g.contentSize.height]
            } action: { _, g in
                scroll.y = g[0]; scroll.viewport = g[1]; scroll.content = g[2]
            }
            .coordinateSpace(.named(BoardHold.viewport))
        }
        .background(Color(uiColor: .systemBackground))
        .simultaneousGesture(pinch)
        .simultaneousGesture(swipe)
        .onAppear { position.scrollTo(y: scale.y(firstHour)) }
        .onChange(of: days) { old, new in daysChanged(from: old, to: new) }
    }

    // MARK: Header: weekday, date, city and hotels per day

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    dayHeader(day).frame(maxWidth: .infinity)
                }
            }
            .overlay(alignment: .topLeading) {
                ForEach(neighbors, id: \.day) { n in
                    dayHeader(n.day).frame(width: columnWidth).offset(x: CGFloat(n.index) * columnWidth)
                }
            }
            .animation(nil, value: days)
            .modifier(Slid(slide: slide))
            .clipped()
        }
        .padding(.vertical, 6)
    }

    private func dayHeader(_ day: String) -> some View {
        DayHeader(store: store, ui: ui, day: day, compact: compact, onTapDate: zooms ? { zoom(day) } : nil)
    }

    private func zoom(_ day: String) {
        if days.count > 1 {
            spanBefore = ui.span
            ui.focusDay = day
            ui.span = 1
        } else {
            ui.span = spanBefore
        }
    }

    // MARK: Hours

    private func hourGutter(_ scale: BoardScale) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stride(from: scale.open, to: scale.close, by: 60)), id: \.self) { m in
                Text(hourLabel(m))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.trailing, 5)
                    .offset(y: m == scale.open ? 0 : -7)
                    .frame(width: gutter, height: scale.hourHeight, alignment: .topTrailing)
            }
        }
        .frame(width: gutter, height: scale.height, alignment: .top)
    }

    private func hourLines(_ scale: BoardScale) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: scale.open, through: scale.close, by: 60)), id: \.self) { m in
                Rectangle().fill(.separator.opacity(0.5)).frame(height: 0.5).offset(y: scale.y(m))
            }
        }
        .padding(.leading, gutter)
        .frame(height: scale.height, alignment: .topLeading)
    }

    private func hourLabel(_ m: Int) -> String {
        if h24 { return String(format: "%02d", (m / 60) % 24) }
        let h = (m / 60) % 24
        return h == 0 ? "12 AM" : h == 12 ? "Noon" : h < 12 ? "\(h) AM" : "\(h - 12) PM"
    }

    // MARK: Days

    private func columns(_ scale: BoardScale) -> some View {
        HStack(alignment: .top, spacing: 0) {
            // By position, not by day: turning a page slides the whole row (daysChanged).
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                dayColumn(day, scale)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) { if index > 0 { Divider() } }
            }
        }
        .overlay(alignment: .topLeading) {
            ForEach(neighbors, id: \.day) { n in
                dayColumn(n.day, scale)
                    .frame(width: columnWidth)
                    .overlay(alignment: .leading) { Divider() }
                    .offset(x: CGFloat(n.index) * columnWidth)
            }
        }
        .animation(nil, value: days)
        .modifier(Slid(slide: slide))
        // Room at the sides for the ring around an open plan.
        .mask { Rectangle().padding(.horizontal, -3) }
    }

    private func dayColumn(_ day: String, _ scale: BoardScale) -> some View {
        DayColumn(store: store, ui: ui, day: day, scale: scale, drag: drag,
                  onTap: { minute in tapEmpty(day, minute) },
                  onTapPlan: { id in tapPlan(id) })
    }

    /// The days just off either side, by their place relative to the first one shown.
    private var neighbors: [(index: Int, day: String)] {
        guard sliding, let first = days.first else { return [] }
        let trip = store.state.trip
        return (Array(-days.count..<0) + Array(days.count..<2 * days.count)).compactMap { i in
            let day = Fmt.addDays(first, i)
            return day >= trip.startDate && day <= trip.endDate ? (i, day) : nil
        }
    }

    private func settle() {
        withAnimation(.snappy(duration: 0.3)) { slide.x = 0 } completion: {
            if slide.x == 0 { sliding = false }
        }
    }

    /// Now (on a trip day) or just above the first plan.
    private var firstHour: Int {
        let now = Fmt.now(in: store.state.trip.tz)
        let first = days.contains(now.day)
            ? now.min - 90
            : (spans(days).map(\.start).min() ?? 9 * 60) - 30
        return max(scale.open, min(scale.close - 60, (first / 60) * 60))
    }

    /// When the plans on some days start and end. A flight counts for its first hour, where its name is.
    private func spans(_ days: [String]) -> [(start: Int, end: Int)] {
        let zones = TripZones(store.state, viewer: store.memberId)
        return days.flatMap { d in
            scheduledOn(store.state, day: d).compactMap { p in p.startMin.map { ($0, $0 + p.durationMin) } }
                + legsToShow(zones, day: d).map { ($0.start, min($0.end, $0.start + 60)) }
        }
    }

    /// Slides the new days in from the side they're on, and scrolls to their plans if none are in view.
    private func daysChanged(from old: [String], to new: [String]) {
        guard let a = old.first, let b = new.first else { return }
        if old.count == new.count {
            let turned = CGFloat(max(-new.count, min(new.count, Fmt.daysBetween(a, b))))
            var now = Transaction()
            now.disablesAnimations = true
            withTransaction(now) {
                sliding = true
                slide.x += turned * columnWidth
            }
        }
        settle()
        guard drag == nil else { return }
        let plans = spans(new)
        let inView = plans.contains { scale.y($0.end) > scroll.y + 50 && scale.y($0.start) < scroll.y + scroll.viewport - 50 }
        if !plans.isEmpty && !inView { withAnimation(.snappy) { position.scrollTo(y: scale.y(firstHour)) } }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { v in
                guard drag == nil, pinchedFrom == nil else { return }
                guard slide.x != 0 || abs(v.translation.width) > abs(v.translation.height) * 2 else { return }
                if !sliding { sliding = true }
                slide.x = v.translation.width
            }
            .onEnded { v in
                guard slide.x != 0 else { return }
                let far = abs(v.predictedEndTranslation.width) > min(160, columnWidth * 0.5)
                if !(far && drag == nil && turnDays(store: store, ui: ui, from: days, by: v.translation.width < 0 ? days.count : -days.count)) {
                    settle()
                }
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let from = pinchedFrom ?? ui.hourHeight
                pinchedFrom = from
                let old = ui.hourHeight
                ui.hourHeight = min(160, max(28, from * v.magnification))
                // The middle of what you see stays put.
                let middle = scroll.viewport / 2
                position.scrollTo(y: max(0, (scroll.y + middle) * ui.hourHeight / old - middle))
            }
            .onEnded { _ in pinchedFrom = nil }
    }

    // MARK: Taps

    private func tapEmpty(_ day: String, _ minute: Int) {
        guard !justHeld else { return }
        if ui.editing != nil || ui.draft != nil {
            ui.editing = nil
            ui.draft = nil
        } else if ui.selected != nil && !compact {
            ui.select(nil)
        } else {
            ui.select(nil)
            guard store.can.edit else { return }
            ui.draft = scale.rules.touched(day: day, minute: minute)
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func tapPlan(_ id: String) {
        guard !justHeld else { return }
        ui.select(id, sheet: compact)
    }

    private var justHeld: Bool { drag != nil || Date().timeIntervalSince(scroll.heldAt) < 0.25 }

    // MARK: What a touch is on

    /// What's picked up: a plan showing its handles, or time marked for a new one.
    private struct Active {
        var id: String?
        var slot: TimeSlot
        var rect: CGRect
        var locked = false
    }

    private var active: Active? {
        if let id = ui.editing {
            guard let item = store.state.items[id], let day = item.day, let start = item.startMin, let i = days.firstIndex(of: day),
                  let p = dayModel(store.state, day: day).placed.first(where: { $0.item.id == id }) else { return nil }
            return Active(id: id, slot: TimeSlot(day: day, start: start, duration: item.durationMin),
                          rect: scale.rect(p, width: columnWidth).offsetBy(dx: left(of: i), dy: 0), locked: item.locked)
        }
        if let d = ui.draft, let i = days.firstIndex(of: d.day) {
            return Active(slot: d, rect: scale.rect(d, width: columnWidth).offsetBy(dx: left(of: i), dy: 0))
        }
        return nil
    }

    private func left(of column: Int) -> CGFloat { gutter + CGFloat(column) * columnWidth }

    private func column(at x: CGFloat) -> Int { max(0, min(days.count - 1, Int(((x - gutter) / columnWidth).rounded(.down)))) }

    private enum Hit { case start(Active), end(Active), body(Active), plan(Item), empty(String, Int), outside }

    private func hit(_ p: CGPoint) -> Hit {
        guard p.x >= gutter, p.y >= 0, p.y <= scale.height, !days.isEmpty else { return .outside }
        if let a = active {
            // The handles are at opposite corners, so both are in reach on a short plan.
            let r = a.rect
            if !a.locked && p.x > r.minX - 12 && p.x < r.maxX + 12 {
                if abs(p.y - r.minY) < 18 && p.x >= r.midX { return .start(a) }
                if abs(p.y - r.maxY) < 18 && p.x < r.midX { return .end(a) }
            }
            if r.contains(p) { return .body(a) }
        }
        let i = column(at: p.x)
        let inColumn = CGPoint(x: p.x - left(of: i), y: p.y)
        if let on = dayModel(store.state, day: days[i]).placed.last(where: { scale.rect($0, width: columnWidth).contains(inColumn) }) {
            return .plan(on.item)
        }
        return .empty(days[i], scale.minute(at: p.y))
    }

    // MARK: Holding and dragging

    private func respond(to p: CGPoint) -> BoardHold.Response {
        guard store.can.edit else { return .ignore }
        switch hit(p) {
        case .outside: return .ignore
        case .start, .end: return .now
        case .body(let a): return a.locked ? .ignore : .now
        case .plan, .empty: return .wait
        }
    }

    private func handle(_ e: BoardHold.Event) {
        switch e {
        case .began(let t): began(t.board)
        case .moved(let t): moved(t.board)
        case .tick(let t, let dt): tick(t, dt)
        case .ended: ended()
        case .cancelled:
            if drag?.fresh == true { ui.editing = nil }
            drag = nil
        }
    }

    private func began(_ p: CGPoint) {
        slide.x = 0
        scroll.edge = 0
        scroll.push = 0
        func take(_ id: String?, _ kind: BoardDrag.Kind, _ slot: TimeSlot, fresh: Bool) {
            drag = BoardDrag(item: id, kind: kind, origin: slot, slot: slot, fresh: fresh, from: p, fromView: p.y - scroll.y)
        }
        switch hit(p) {
        case .outside: break
        case .start(let a): take(a.id, .start, a.slot, fresh: false)
        case .end(let a): take(a.id, .end, a.slot, fresh: false)
        case .body(let a): take(a.id, .move(grab: scale.minute(at: p.y) - a.slot.start), a.slot, fresh: false)
        case .plan(let item):
            ui.draft = nil
            ui.editing = item.id
            if !compact && ui.selected != nil { ui.selected = item.id } // the details beside it follow
            guard !item.locked, let day = item.day, let start = item.startMin else {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                store.show("Booked: its time is fixed. Unlock it to move it.")
                return
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            take(item.id, .move(grab: scale.minute(at: p.y) - start), TimeSlot(day: day, start: start, duration: item.durationMin), fresh: true)
        case .empty(let day, let minute):
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            ui.editing = nil
            ui.draft = nil
            take(nil, .create(from: minute), scale.rules.touched(day: day, minute: minute), fresh: true)
        }
    }

    private func moved(_ p: CGPoint) {
        guard var d = drag else { return }
        if !d.moved {
            guard hypot(p.x - d.from.x, p.y - d.from.y) > 8 else { return }
            d.moved = true
        }
        let m = scale.minute(at: p.y)
        d.slot = switch d.kind {
        case .create(let held): scale.rules.stretched(day: d.origin.day, from: held, to: m)
        case .move(let grab): scale.rules.moved(d.origin, to: days[column(at: p.x)], start: m - grab)
        case .start: scale.rules.starting(d.origin, at: m)
        case .end: scale.rules.ending(d.origin, at: m)
        }
        guard d != drag else { return }
        if d.slot != drag?.slot { UISelectionFeedbackGenerator().selectionChanged() }
        drag = d
    }

    /// Near the top or bottom the calendar scrolls; resting at the side turns to the next day.
    private func tick(_ t: BoardHold.Touch, _ dt: TimeInterval) {
        guard let d = drag, d.moved else { return }
        let zone: CGFloat = 48
        let above = zone - t.view.y, below = t.view.y - (scroll.viewport - zone)
        let push = above > 0 ? -min(1, above / zone) : below > 0 ? min(1, below / zone) : 0
        // Only once you've gone towards that side, and gently at first: you may just be aiming there.
        if push * (t.board.y - scroll.y - d.fromView) > 12 {
            scroll.push = min(1, scroll.push + dt / 0.8)
            let y = max(0, min(scroll.content - scroll.viewport, scroll.y + push * (0.5 + 2 * abs(push)) * ui.hourHeight * scroll.push * dt))
            if y != scroll.y { position.scrollTo(y: y) }
        } else {
            scroll.push = 0
        }
        if case .move = d.kind {
            let side = t.board.x < gutter ? -1 : t.board.x > width - 24 ? 1 : 0
            scroll.edge = side == 0 ? 0 : scroll.edge + dt
            if scroll.edge > 0.6 {
                scroll.edge = -0.25 // a little longer before the next one
                if turnDays(store: store, ui: ui, from: days, by: side) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
        }
        moved(t.board)
    }

    private func ended() {
        scroll.heldAt = Date()
        guard let d = drag else { return }
        drag = nil
        guard let id = d.item else {
            // Time for a new plan. Letting go of a hold goes on to name it; so does tapping it.
            ui.draft = d.slot
            if d.fresh || !d.moved { compose(d.slot) }
            return
        }
        guard d.moved else {
            // Held and let go: its handles and actions stay up. A tap on it then opens it.
            if !d.fresh, case .move = d.kind { ui.select(id, sheet: compact) }
            return
        }
        if d.fresh { ui.editing = nil }
        guard d.slot != d.origin else { return }
        switch d.kind {
        case .move:
            store.dispatch(.move(id: id, day: d.slot.day, startMin: d.slot.start))
            let time = Fmt.time(d.slot.start, twelveHour: !h24)
            store.show(d.slot.day == d.origin.day ? "Moved to \(time)" : "Moved to \(Fmt.weekday(d.slot.day)), \(time)", undo: true)
        default:
            store.dispatch(.resize(id: id, startMin: d.slot.start, durationMin: d.slot.duration))
            store.show("Now \(Fmt.duration(d.slot.duration))", undo: true)
        }
    }

    private func compose(_ s: TimeSlot) {
        ui.composer = ComposerSeed(day: s.day, startMin: s.start, durationMin: s.duration)
    }

    // MARK: What's picked up, drawn over the days

    @ViewBuilder
    private func activeLayer(_ scale: BoardScale) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let d = drag {
                if let i = days.firstIndex(of: d.slot.day) {
                    let r = liveRect(d, scale).offsetBy(dx: left(of: i), dy: 0)
                    Group {
                        if let id = d.item, let item = store.state.items[id] {
                            BlockView(store: store, item: item.at(d.slot), conflict: false, selected: true, height: r.height, compact: compact)
                        } else {
                            DraftBlock(slot: d.slot, height: r.height)
                        }
                    }
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .modifier(PickedUp(rect: r, handles: true))
                    .animation(.snappy(duration: 0.12), value: r)
                    .allowsHitTesting(false)
                    times(d.slot, scale)
                }
            } else if let a = active {
                Group {
                    if a.id == nil { DraftBlock(slot: a.slot, height: a.rect.height) } else { Color.clear }
                }
                .modifier(PickedUp(rect: a.rect, handles: !a.locked))
                .modifier(Slid(slide: slide))
                .allowsHitTesting(false)
                times(a.slot, scale)
                if let id = a.id, let item = store.state.items[id] {
                    let bar = BlockBar(store: store, ui: ui, item: item, compact: compact)
                    bar.offset(barOrigin(a.rect, width: bar.width))
                }
            }
        }
        .frame(height: scale.height, alignment: .topLeading)
    }

    /// Moving takes the whole column; a resize stays in the plan's own lane.
    private func liveRect(_ d: BoardDrag, _ scale: BoardScale) -> CGRect {
        var r = scale.rect(d.slot, width: columnWidth)
        if case .move = d.kind { return r }
        if let id = d.item, let p = dayModel(store.state, day: d.origin.day).placed.first(where: { $0.item.id == id }) {
            let lane = scale.rect(p, width: columnWidth)
            r.origin.x = lane.minX
            r.size.width = lane.width
        }
        return r
    }

    /// Start and end beside the hours, where your finger isn't.
    @ViewBuilder
    private func times(_ s: TimeSlot, _ scale: BoardScale) -> some View {
        ForEach([s.start, s.end], id: \.self) { m in
            Text(Fmt.time(m, twelveHour: !h24))
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 3)
                .frame(width: gutter - 2, height: 16)
                .background(Color(uiColor: .systemBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(.tint, lineWidth: 1))
                .offset(x: 1, y: scale.y(m) - 8)
        }
        .allowsHitTesting(false)
    }

    /// Above the plan, or below it, or at the top of what you can see: wherever there's room.
    private func barOrigin(_ r: CGRect, width w: CGFloat) -> CGSize {
        let h = BlockBar.height, gap: CGFloat = 12
        var y = r.minY - h - gap
        if y < scroll.y + 2 { y = r.maxY + gap }
        if y + h > scroll.y + scroll.viewport - 4 { y = max(scroll.y + 8, r.minY + gap) }
        let x = max(gutter + 2, min(width - w - 4, r.midX - w / 2))
        return CGSize(width: x, height: y)
    }
}

/// Turns the calendar by `n` days, stopping at the ends of the trip. False if it was already there.
@MainActor @discardableResult
func turnDays(store: TripStore, ui: TripUI, from days: [String], by n: Int) -> Bool {
    let all = Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate)
    guard let first = days.first, let i = all.firstIndex(of: first) else { return false }
    let j = max(0, min(all.count - days.count, i + n))
    guard j != i else { return false }
    ui.focusDay = all[j]
    return true
}

private extension Item {
    /// This plan as it would be at another time.
    func at(_ s: TimeSlot) -> Item {
        var i = self
        i.day = s.day
        i.startMin = s.start
        i.durationMin = s.duration
        return i
    }
}

/// Puts something at its place on the board, with a handle at each end.
private struct PickedUp: ViewModifier {
    let rect: CGRect
    let handles: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) { if handles { handle.offset(x: -12, y: -7) } }
            .overlay(alignment: .bottomLeading) { if handles { handle.offset(x: 12, y: 7) } }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }

    private var handle: some View {
        Circle()
            .fill(Color(uiColor: .systemBackground))
            .overlay(Circle().strokeBorder(.tint, lineWidth: 3))
            .frame(width: 14, height: 14)
    }
}

/// Time marked for a new plan.
private struct DraftBlock: View {
    let slot: TimeSlot
    let height: CGFloat

    @Environment(\.timeFormat24) private var h24

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("New plan", systemImage: "plus")
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
            if height > 34 {
                Text("\(Fmt.time(slot.start, twelveHour: !h24))–\(Fmt.time(slot.end, twelveHour: !h24)) · \(Fmt.duration(slot.duration))")
                    .font(.caption2.monospacedDigit())
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 6).fill(Color(uiColor: .systemBackground).opacity(0.7))
            RoundedRectangle(cornerRadius: 6).fill(.tint.opacity(0.14))
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2))
    }
}

/// What you can do with a plan you've held: beside it, while its handles show.
private struct BlockBar: View {
    static let height: CGFloat = 48
    private static let buttonWidth: CGFloat = 66

    let store: TripStore
    @Bindable var ui: TripUI
    let item: Item
    let compact: Bool

    var width: CGFloat { Self.buttonWidth * (item.locked ? 2 : 4) + 8 }

    var body: some View {
        HStack(spacing: 0) {
            button("Details", "info.circle") { ui.select(item.id, sheet: compact) }
            if item.locked {
                button("Unlock", "lock.open") { store.dispatch(.update(id: item.id) { $0.locked = false }) }
            } else {
                button("Duplicate", "plus.square.on.square") { duplicate(item, store: store, ui: ui) }
                button("Unplan", "tray.and.arrow.down") {
                    ui.editing = nil
                    unplan(item, store: store)
                }
                button("Delete", "trash", tint: .red) { delete(item, store: store, ui: ui) }
            }
        }
        .padding(.horizontal, 4)
        .frame(width: width, height: Self.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
    }

    private func button(_ title: String, _ symbol: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(width: Self.buttonWidth, height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A copy right after the plan, without its booking, votes and files.
@MainActor
private func duplicate(_ item: Item, store: TripStore, ui: TripUI) {
    var copy = item
    copy.id = newID("i")
    copy.orderKey = newOrderKey()
    copy.bookingId = nil
    copy.role = nil
    copy.votes = []
    copy.attachments = nil
    copy.createdBy = store.memberId
    copy.status = .planned
    if let end = item.endMin, end + item.durationMin <= 24 * 60 { copy.startMin = end }
    store.dispatch(.add(item: copy))
    ui.editing = copy.id
    store.show("Duplicated", undo: true)
}

@MainActor
func unplan(_ item: Item, store: TripStore) {
    store.dispatch(.unschedule(id: item.id))
    store.show("Moved to Unplanned", undo: true)
}

@MainActor
func delete(_ item: Item, store: TripStore, ui: TripUI) {
    if ui.selected == item.id { ui.select(nil) }
    ui.editing = nil
    store.dispatch(.delete(id: item.id))
    store.show("Deleted “\(item.title)”", undo: true)
}

struct DayHeader: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let day: String
    let compact: Bool
    var onTapDate: (() -> Void)?

    var body: some View {
        VStack(spacing: 2) {
            if let onTapDate {
                Button(action: onTapDate) { date }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows this day alone, or several days")
            } else {
                date
            }
            let hotels = hotelsFor(store.state, night: day)
            ForEach(hotels) { h in
                Button { ui.stay = .edit(h.id) } label: {
                    chip(Label(h.title, systemImage: "bed.double.fill"))
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the hotel")
            }
            if hotels.isEmpty && store.can.edit && store.can.editBookings && day < store.state.trip.endDate && !isMoving(store.state, night: day, viewer: store.memberId) {
                Button { ui.stay = .new(day) } label: {
                    chip(Label("Hotel", systemImage: "plus"))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.tertiary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a hotel")
            }
        }
        .padding(.horizontal, 3)
    }

    private var date: some View {
        let today = Fmt.now(in: store.state.trip.tz).day == day
        return VStack(spacing: 2) {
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
                // The line stays when there's no city, so the hotels line up.
                Text(city.isEmpty ? " " : city).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func chip(_ label: some View) -> some View {
        label
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
    }
}

/// The hotel you sleep in on a night (check-in day up to, not including, check-out).
func hotelFor(_ state: TripState, night day: String) -> Booking? {
    hotelsFor(state, night: day).first
}

// MARK: - One day

struct DayColumn: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let day: String
    let scale: BoardScale
    let drag: BoardDrag?
    let onTap: (Int) -> Void
    let onTapPlan: (String) -> Void

    @Environment(\.timeFormat24) private var h24
    @State private var dropTarget: Int?

    var body: some View {
        let model = dayModel(store.state, day: day)
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { p in onTap(scale.minute(at: p.y)) }

                if let t = dropTarget {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .foregroundStyle(.secondary)
                        .frame(width: w - 4, height: scale.hourHeight)
                        .offset(x: 2, y: scale.y(t))
                }

                ForEach(legsToShow(TripZones(store.state, viewer: store.memberId), day: day), id: \.self) { leg in
                    LegBlock(store: store, leg: leg, scale: scale)
                        .frame(width: w - 4)
                        .offset(x: 2, y: scale.y(max(scale.open, leg.start)))
                        .onTapGesture { if let id = leg.itemId { onTapPlan(id) } }
                }

                ForEach(model.gaps, id: \.self) { gap in
                    GapMark(store: store, ui: ui, gap: gap, width: w, y: scale.y)
                }

                ForEach(model.placed, id: \.item.id) { p in
                    let item = p.item
                    let r = scale.rect(p, width: w)
                    BlockView(store: store, item: item, conflict: model.conflicts.contains(item.id),
                              selected: ui.selected == item.id || ui.editing == item.id, height: r.height, compact: scale.compact)
                        .opacity(opacity(item))
                        .onTapGesture { onTapPlan(item.id) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityActions { BlockActions(store: store, ui: ui, item: item) }
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }

                NowLine(store: store, day: day, y: scale.y)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
            .dropDestination(for: String.self, isEnabled: store.can.edit) { ids, session in
                dropTarget = nil
                guard let raw = ids.first, raw.hasPrefix("hermes-item:") else { return }
                let id = String(raw.dropFirst("hermes-item:".count))
                guard let item = store.state.items[id], !item.locked else { return }
                let start = max(scale.open, min(scale.close - item.durationMin, minute(at: session.location.y)))
                store.dispatch(.move(id: id, day: day, startMin: start))
                store.show("Moved to \(Fmt.weekday(day)), \(Fmt.time(start, twelveHour: !h24))", undo: true)
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: dropTarget = minute(at: session.location.y)
                default: dropTarget = nil
                }
            }
        }
    }

    /// A plan on the move leaves a faint copy where it was; one being resized is drawn above.
    private func opacity(_ item: Item) -> Double {
        guard let d = drag, d.item == item.id else { return 1 }
        if case .move = d.kind { return d.moved ? 0.3 : 0 }
        return 0
    }

    private func minute(at y: CGFloat) -> Int {
        max(scale.open, min(scale.close - SlotRules.step, scale.minute(at: y) / SlotRules.step * SlotRules.step))
    }
}

/// The hold actions, for VoiceOver.
private struct BlockActions: View {
    let store: TripStore
    let ui: TripUI
    let item: Item

    var body: some View {
        if store.can.edit && !item.locked, let day = item.day, let start = item.startMin {
            Button("Move 15 minutes earlier") { store.dispatch(.move(id: item.id, day: day, startMin: max(0, start - 15))) }
            Button("Move 15 minutes later") { store.dispatch(.move(id: item.id, day: day, startMin: min(1440 - 15, start + 15))) }
            Button("Duplicate") { duplicate(item, store: store, ui: ui) }
            Button("Move to Unplanned") { unplan(item, store: store) }
            Button("Delete") { delete(item, store: store, ui: ui) }
        }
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

/// A flight in the air, behind the day's plans: it isn't a plan of its own, so it's drawn quietly and
/// can't be moved. Its card marks where it lands.
struct LegBlock: View {
    let store: TripStore
    let leg: Piece
    let scale: BoardScale

    @Environment(\.timeFormat24) private var h24
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let height = scale.y(min(scale.close, leg.end)) - scale.y(max(scale.open, leg.start)) - 2
        if height > 8 {
            HStack(alignment: .top, spacing: 0) {
                Rectangle().fill(Kind.transit.color).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Label(leg.number, systemImage: store.state.bookings[leg.bookingId]?.type.symbol ?? "airplane")
                        .labelStyle(.titleAndIcon)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if height > 34 {
                        Text(leg.route(twelveHour: !h24)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                Spacer(minLength: 0)
            }
            .frame(height: height, alignment: .top)
            .background(Kind.transit.color.opacity(scheme == .dark ? 0.35 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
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

/// Long-press menu on a plan in the list.
struct BlockMenu: View {
    let store: TripStore
    @Bindable var ui: TripUI
    let item: Item

    var body: some View {
        Button { ui.select(item.id, sheet: true) } label: { Label("Open", systemImage: "info.circle") }
        if store.can.edit && !item.locked {
            if item.day != nil {
                Button { unplan(item, store: store) } label: { Label("Move to Unplanned", systemImage: "tray.and.arrow.down") }
            }
            Button(role: .destructive) { delete(item, store: store, ui: ui) } label: { Label("Delete", systemImage: "trash") }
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
