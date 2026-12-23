import SwiftUI
import HermesCore
import HermesSync

/// Trip mode, for the closed phone in your pocket: what's on now, what's next and when to
/// leave for it, then the rest of today. Before the trip, a countdown and the first day.
struct TodayView: View {
    let store: TripStore
    @Bindable var ui: TripUI

    @Environment(\.timeFormat24) private var h24

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let trip = store.state.trip
            let phase = TripPhase(start: trip.startDate, end: trip.endDate, tz: trip.tz, now: ctx.date)
            let day: String = {
                if case .now = phase { return Fmt.now(in: zoneOf(store.state, day: Fmt.now(in: trip.tz, at: ctx.date).day), at: ctx.date).day }
                if case .past = phase { return trip.endDate }
                return trip.startDate
            }()
            let nowMin: Int = {
                if case .now = phase { return Fmt.now(in: zoneOf(store.state, day: day), at: ctx.date).min }
                return -1
            }()
            let model = dayModel(store.state, day: day)
            let items = model.placed.map(\.item)
            let current = items.last { ($0.startMin ?? 0) <= nowMin && nowMin < ($0.endMin ?? 0) && $0.kind != .note }
            let next = items.first { ($0.startMin ?? 0) > nowMin && $0.kind != .note }
            let gapToNext = next.flatMap { n in model.gaps.first { $0.toId == n.id } }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(phase.label.uppercased())
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(Fmt.dayLong(day)).font(.title2.bold())
                        HStack(spacing: 6) {
                            let city = cityFor(store.state, day: day)
                            if !city.isEmpty { Text(city) }
                            if let hotel = hotelFor(store.state, night: day) {
                                Text("·")
                                Button { ui.stay = .edit(hotel.id) } label: {
                                    Label(hotel.title, systemImage: "bed.double.fill").lineLimit(1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }

                    if let current {
                        NowCard(store: store, title: "Now", item: current, accent: current.kind.color, detail: "until \(Fmt.time(current.endMin ?? 0, twelveHour: !h24))")
                            .onTapGesture { ui.select(current.id, sheet: true) }
                    }
                    if let next {
                        let leave = gapToNext.map { "leave by \(Fmt.time($0.leaveBy, twelveHour: !h24))" }
                        NowCard(store: store, title: nowMin >= 0 ? "Next" : "First up", item: next, accent: next.kind.color,
                                detail: ["at \(Fmt.time(next.startMin ?? 0, twelveHour: !h24))", leave].compactMap { $0 }.joined(separator: " · "),
                                warn: gapToNext?.warn == true ? "Tight: short \(Fmt.duration(gapToNext!.short))" : nil)
                            .onTapGesture { ui.select(next.id, sheet: true) }
                    }
                    if current == nil && next == nil && nowMin >= 0 {
                        Text("Nothing else planned today.").foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(nowMin >= 0 ? "Today" : "The first day")
                            .font(.headline)
                        ForEach(items) { item in
                            PlanRow(store: store, item: item, conflict: model.conflicts.contains(item.id))
                                .opacity((item.endMin ?? 0) <= nowMin ? 0.45 : 1)
                                .contentShape(Rectangle())
                                .onTapGesture { ui.select(item.id, sheet: true) }
                            Divider()
                        }
                        if items.isEmpty { Text("Nothing planned yet.").foregroundStyle(.secondary) }
                    }

                    let warnings = model.gaps.filter(\.warn).count + model.conflicts.count / 2
                    if warnings > 0 {
                        Label("\(warnings) connection\(warnings == 1 ? "" : "s") to check today", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.red)
                            .onTapGesture { ui.focusDay = day; ui.tab = .day }
                    }
                }
                .padding()
            }
        }
    }
}

struct NowCard: View {
    let store: TripStore
    let title: String
    let item: Item
    let accent: Color
    let detail: String
    var warn: String?

    var body: some View {
        let place = item.placeId.flatMap { store.state.places[$0] }
        let booking = item.bookingId.flatMap { store.state.bookings[$0] }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased()).font(.caption.weight(.heavy))
                Spacer()
                Image(systemName: symbolFor(item, booking: booking))
            }
            .opacity(0.85)
            Text(item.title).font(.title3.weight(.bold)).lineLimit(2)
            Text(detail).font(.subheadline.weight(.medium))
            if let place {
                Text(place.address ?? place.name).font(.footnote).opacity(0.85).lineLimit(2)
            }
            if let booking, !booking.confirmation.isEmpty {
                Text("Confirmation \(booking.confirmation)").font(.footnote.monospaced()).opacity(0.9)
            }
            if let warn {
                Label(warn, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.white.opacity(0.2), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.kind == .note ? Color.gray : accent, in: RoundedRectangle(cornerRadius: 18))
    }
}
