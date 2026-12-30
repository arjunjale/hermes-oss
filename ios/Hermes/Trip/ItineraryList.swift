import SwiftUI
import HermesCore
import HermesSync

/// The trip as a list: Unplanned ideas (ranked by votes), plans outside the trip's dates,
/// then each day's plans in order with the connections that don't fit.
struct ItineraryList: View {
    let store: TripStore
    @Bindable var ui: TripUI
    /// On a phone a tapped plan opens as a sheet; beside the board it opens in the inspector.
    let compact: Bool
    /// Show just this day (the half-open layout's second page).
    var onlyDay: String?
    /// Offer to give the list the whole screen (when it's beside the calendar).
    var fullScreen = false

    @Environment(\.timeFormat24) private var h24

    /// Any wider than this and a row is hard to read across.
    private static let maxWidth: CGFloat = 800

    private var days: [String] {
        if let onlyDay { return [onlyDay] }
        return Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate)
    }

    private var ideas: [Item] {
        store.state.items.values
            .filter { $0.day == nil || $0.startMin == nil }
            .sorted { ($0.votes.count, $1.orderKey) > ($1.votes.count, $0.orderKey) }
    }

    private var outside: [Item] {
        let t = store.state.trip
        return store.state.items.values
            .filter { $0.isScheduled && ($0.day! < t.startDate || $0.day! > t.endDate) }
            .sorted { ($0.day!, $0.startMin!) < ($1.day!, $1.startMin!) }
    }

    var body: some View {
        let zones = TripZones(store.state, viewer: store.memberId)
        let free = store.can.editBookings && store.can.edit ? freeNights(store.state, viewer: store.memberId) : []
        let list = ScrollViewReader { proxy in
            List(selection: Binding(get: { compact ? nil : ui.selected }, set: { ui.select($0) })) {
                if onlyDay == nil {
                    unplannedSection
                    if !outside.isEmpty {
                        Section {
                            ForEach(outside) { item in
                                row(item, showDate: true)
                            }
                        } header: {
                            Label("Not in trip", systemImage: "calendar.badge.exclamationmark")
                        } footer: {
                            Text("These fall outside the trip's dates now. Drag one onto a day to bring it back.")
                        }
                    }
                }
                ForEach(days, id: \.self) { day in
                    daySection(day, legs: legsToShow(zones, day: day), free: free.first { $0.from == day || onlyDay != nil && $0.from <= day && day < $0.to }).id(day)
                }
            }
            .listStyle(.insetGrouped)
            .onAppear { if onlyDay == nil, !ui.focusDay.isEmpty { proxy.scrollTo(ui.focusDay, anchor: .top) } }
        }
        if fullScreen {
            list
                .frame(maxWidth: Self.maxWidth)
                .paneMargins()
                .safeAreaInset(edge: .top, spacing: 0) {
                    PaneBar(title: "Plan") { FullScreenButton(ui: ui, pane: .list) }
                }
        } else {
            list
        }
    }

    // MARK: Unplanned

    private var unplannedSection: some View {
        Section(isExpanded: $ui.unplannedOpen) {
            if ideas.isEmpty {
                Text("Ideas without a day and time land here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(ideas) { item in
                IdeaRow(store: store, item: item)
                    .tag(item.id)
                    .contentShape(Rectangle())
                    .onTapGesture { open(item) }
                    .draggable("hermes-item:\(item.id)") {
                        Label(item.title, systemImage: item.kind.symbol)
                            .padding(8)
                            .background(item.kind.color, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.white)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) { deleteAction(item) }
            }
            if store.can.edit {
                Button { ui.composer = ComposerSeed() } label: {
                    Label("Add an idea", systemImage: "plus")
                }
            }
        } header: {
            HStack {
                Text("Unplanned")
                Text("\(ideas.count)").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Days

    /// `free`: the nights from here on with nowhere to stay.
    private func daySection(_ day: String, legs: [Piece], free: FreeNights?) -> some View {
        let model = dayModel(store.state, day: day)
        let items = model.placed.map(\.item)
        let rows = dayRows(items, legs)
        let gaps = Dictionary(model.gaps.map { ($0.toId, $0) }, uniquingKeysWith: { a, _ in a })
        let index = (Fmt.days(from: store.state.trip.startDate, to: store.state.trip.endDate).firstIndex(of: day) ?? 0) + 1
        return Section {
            ForEach(hotelsFor(store.state, night: day)) { hotel in
                Button { ui.stay = .edit(hotel.id) } label: {
                    Label(hotel.title, systemImage: "bed.double.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let free {
                Button { ui.stay = .new(day) } label: {
                    Label(onlyDay != nil || free.count == 1 ? "Add a hotel" : "Add a hotel for \(free.count) nights", systemImage: "plus")
                        .font(.footnote)
                }
            }
            if rows.isEmpty {
                Text("Nothing planned")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .onTapGesture(count: 2) { if store.can.edit { ui.composer = ComposerSeed(day: day, startMin: 10 * 60, durationMin: 60) } }
            }
            ForEach(rows) { r in
                if let leg = r.leg {
                    LegRow(store: store, leg: leg)
                        .contentShape(Rectangle())
                        .onTapGesture { if let item = leg.itemId.flatMap({ store.state.items[$0] }) { open(item) } }
                }
                if let item = r.item {
                    VStack(alignment: .leading, spacing: 6) {
                        if let gap = gaps[item.id], gap.warn || gap.travel != nil {
                            GapRow(gap: gap, h24: h24)
                                .onTapGesture { ui.leg = LegTarget(from: gap.fromId, to: gap.toId) }
                        }
                        PlanRow(store: store, item: item, conflict: model.conflicts.contains(item.id))
                            .contentShape(Rectangle())
                            .onTapGesture { open(item) }
                    }
                    .tag(item.id)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) { deleteAction(item) }
                    .swipeActions(edge: .leading) {
                        if store.can.edit && !item.locked {
                            Button { unplan(item, store: store) } label: { Label("Unplan", systemImage: "tray.and.arrow.down") }
                                .tint(.gray)
                        }
                    }
                    .contextMenu { BlockMenu(store: store, ui: ui, item: item) }
                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.day(day)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text("Day \(index)")
                Spacer()
                Text(cityFor(store.state, day: day))
            }
            .textCase(nil)
            .contentShape(Rectangle())
            .onTapGesture { ui.focusDay = day }
        }
    }

    @ViewBuilder
    private func row(_ item: Item, showDate: Bool) -> some View {
        PlanRow(store: store, item: item, conflict: false, showDate: showDate)
            .tag(item.id)
            .contentShape(Rectangle())
            .onTapGesture { open(item) }
            .draggable("hermes-item:\(item.id)")
    }

    @ViewBuilder
    private func deleteAction(_ item: Item) -> some View {
        if store.can.edit && !item.locked {
            Button(role: .destructive) {
                delete(item, store: store, ui: ui)
            } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func open(_ item: Item) {
        if let d = item.day { ui.focusDay = d }
        ui.select(item.id, sheet: compact && onlyDay == nil)
    }
}

/// A day's plans with the flights that leave that day, in order.
struct DayRow: Identifiable {
    var item: Item?
    var leg: Piece?
    var id: String { item?.id ?? "leg:\(leg?.bookingId ?? ""):\(leg?.start ?? 0)" }
    var start: Int { item?.startMin ?? leg?.start ?? 0 }
}

func dayRows(_ items: [Item], _ legs: [Piece]) -> [DayRow] {
    var out = items.map { DayRow(item: $0) }
    for leg in legs {
        out.insert(DayRow(leg: leg), at: out.firstIndex { $0.start > leg.start } ?? out.count)
    }
    return out
}

/// A flight or train on the day it leaves: "NH 7, SFO 11:05 AM → HND 3:20 PM".
struct LegRow: View {
    let store: TripStore
    let leg: Piece

    @Environment(\.timeFormat24) private var h24

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.time(leg.start, twelveHour: !h24)).font(.footnote.monospacedDigit().weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(Fmt.duration((leg.arrMs - leg.depMs) / 60_000)).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: h24 ? 44 : 58, alignment: .trailing)
            KindBadge(kind: .transit, symbol: store.state.bookings[leg.bookingId]?.type.symbol ?? "airplane", size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(leg.number).font(.subheadline.weight(.medium))
                Text(leg.route(twelveHour: !h24)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension Piece {
    /// "SFO 11:05 AM → HND 3:20 PM (Sat)": each end in its own time.
    func route(twelveHour: Bool) -> String {
        let a = msToZoned(depMs, fromTz), b = msToZoned(arrMs, toTz)
        func end(_ name: String, _ min: Int) -> String { [shortName(name), Fmt.time(min, twelveHour: twelveHour)].filter { !$0.isEmpty }.joined(separator: " ") }
        return "\(end(from, a.min)) → \(end(to, b.min))\(a.date == b.date ? "" : " (\(Fmt.weekday(b.date)))")"
    }
}

struct PlanRow: View {
    let store: TripStore
    let item: Item
    let conflict: Bool
    var showDate = false

    @Environment(\.timeFormat24) private var h24

    var body: some View {
        let booking = item.bookingId.flatMap { store.state.bookings[$0] }
        let place = item.placeId.flatMap { store.state.places[$0] }
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                if let s = item.startMin {
                    Text(Fmt.time(s, twelveHour: !h24)).font(.footnote.monospacedDigit().weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(Fmt.duration(item.durationMin)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: h24 ? 44 : 58, alignment: .trailing)
            KindBadge(kind: item.kind, symbol: symbolFor(item, booking: booking), size: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(3)
                    if item.locked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary) }
                    if conflict { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red) }
                }
                if showDate, let d = item.day {
                    Text(Fmt.day(d)).font(.caption).foregroundStyle(.red)
                }
                if let place {
                    Text([place.area, place.city].compactMap { $0 }.filter { !$0.isEmpty }.first ?? place.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let booking, !booking.travelers.isEmpty, booking.travelers.count < store.state.members.count {
                    AvatarStack(members: booking.travelers.compactMap { store.state.member($0) }, size: 16)
                }
            }
            Spacer(minLength: 0)
            if !item.votes.isEmpty {
                // Not a Label: in a list that reserves a wide icon column, which the title needs.
                HStack(spacing: 3) {
                    Image(systemName: "hand.thumbsup.fill")
                    Text("\(item.votes.count)")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct IdeaRow: View {
    let store: TripStore
    let item: Item

    var body: some View {
        let mine = item.votes.contains(store.memberId)
        let booking = item.bookingId.flatMap { store.state.bookings[$0] }
        HStack(spacing: 10) {
            KindBadge(kind: item.kind, symbol: symbolFor(item, booking: booking), size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                if let p = item.placeId.flatMap({ store.state.places[$0] }) {
                    Text(p.city.isEmpty ? p.name : p.city).font(.caption).foregroundStyle(.secondary)
                } else if let c = item.city, !c.isEmpty {
                    Text(c).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                guard !store.memberId.isEmpty else { store.show("Only people on this trip can vote."); return }
                store.dispatch(.vote(id: item.id, memberId: store.memberId))
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: mine ? "hand.thumbsup.fill" : "hand.thumbsup")
                    Text("\(item.votes.count)").monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(mine ? AnyShapeStyle(Color.primary.opacity(0.12)) : AnyShapeStyle(.fill.quaternary), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!store.can.vote)
            .accessibilityLabel(mine ? "Remove your vote" : "Vote for this")
        }
    }
}

struct GapRow: View {
    let gap: Gap
    let h24: Bool

    var body: some View {
        HStack(spacing: 4) {
            Rectangle().fill(gap.warn ? Color.red : Color.secondary.opacity(0.4)).frame(width: 2, height: 14)
            if let t = gap.travel {
                Image(systemName: t.mode.symbol)
                Text("\(Fmt.duration(t.minutes)) \(t.mode.label)")
                if t.source == .ai { Text("· AI").foregroundStyle(.tertiary) }
            }
            if gap.warn {
                Text("· short \(Fmt.duration(gap.short)), leave by \(Fmt.time(gap.leaveBy, twelveHour: !h24))").foregroundStyle(.red)
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.leading, h24 ? 44 : 58)
    }
}
