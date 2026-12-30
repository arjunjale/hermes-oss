import Foundation

// Mirrors design/src/model.ts: derived views over TripState (lane layout, travel gaps,
// connection warnings). See D13 (padding) and D24 (connection checks).
//
// Where the TS walks `Object.values(...)` and the first match or a sort tie depends on object
// order, this walks entities by key (the server sends them sorted by key), so results are
// deterministic.

public struct Placed: Hashable, Sendable {
    public var item: Item
    public var lane: Int
    public var lanes: Int

    public init(item: Item, lane: Int, lanes: Int) {
        self.item = item; self.lane = lane; self.lanes = lanes
    }
}

/// Where a travel time came from: a stored leg's source, or the straight-line estimate.
public enum TravelSource: String, Codable, Hashable, Sendable {
    case google, ai, manual, estimate

    public init(_ source: LegSource) {
        switch source {
        case .google: self = .google
        case .ai: self = .ai
        case .manual: self = .manual
        }
    }

    /// SOURCE_LABEL.
    public var label: String {
        switch self {
        case .google: "Google"
        case .ai: "AI"
        case .manual: "set by hand"
        case .estimate: "est."
        }
    }
}

extension LegMode {
    /// MODE_LABEL.
    public var label: String {
        switch self {
        case .walk: "walk"
        case .transit: "metro/bus"
        case .train: "train"
        case .drive: "drive"
        case .taxi: "taxi"
        case .flight: "flight"
        }
    }
}

public struct Travel: Hashable, Sendable {
    public var minutes: Int
    public var mode: LegMode
    public var km: Double
    public var source: TravelSource
    public var note: String?
    public var simulated: Bool?

    public init(minutes: Int, mode: LegMode, km: Double, source: TravelSource, note: String? = nil, simulated: Bool? = nil) {
        self.minutes = minutes; self.mode = mode; self.km = km; self.source = source; self.note = note
        self.simulated = simulated
    }
}

public func legKey(_ fromId: String, _ toId: String) -> String { "\(fromId)>\(toId)" }

/// Time needed between two plans for one person (or several sharing it).
/// Padding is invisible on the board unless it makes a connection impossible.
public struct Gap: Hashable, Sendable {
    public var fromId: String
    public var toId: String
    /// End of the earlier block, as drawn.
    public var startMin: Int
    /// Drawn time between the blocks.
    public var gapMin: Int
    public var travel: Travel?
    /// Wind-down after the earlier plan (e.g. clearing the airport).
    public var padAfter: Int
    /// Arrive-early before the later plan (e.g. airport check-in).
    public var padBefore: Int
    /// Time needed between being free and the later plan's deadline.
    public var need: Int
    /// Slack on top of travel (trip settings travelBuffer, travelBufferPct).
    public var buffer: Int
    /// When they can leave the earlier plan (arrival padding counts from landing).
    public var freeAt: Int
    /// When they'd get to the later plan: freeAt + travel.
    public var arriveAt: Int
    /// Latest arrival: start - padBefore, or a window's cutoff.
    public var readyBy: Int
    /// The later plan is a window (hotel check-in): arriving after its start is fine.
    public var window: Bool
    /// Minutes after a window's start they'd arrive (shown as a note, not a warning).
    public var late: Int
    public var warn: Bool
    /// Minutes missing when warn.
    public var short: Int
    /// Latest time to leave the earlier plan's place.
    public var leaveBy: Int
    /// Member ids this applies to; empty = everyone.
    public var who: [String]

    public init(fromId: String, toId: String, startMin: Int, gapMin: Int, travel: Travel?, padAfter: Int,
                padBefore: Int, need: Int, buffer: Int, freeAt: Int, arriveAt: Int, readyBy: Int, window: Bool,
                late: Int, warn: Bool, short: Int, leaveBy: Int, who: [String]) {
        self.fromId = fromId; self.toId = toId; self.startMin = startMin; self.gapMin = gapMin; self.travel = travel
        self.padAfter = padAfter; self.padBefore = padBefore; self.need = need; self.buffer = buffer
        self.freeAt = freeAt; self.arriveAt = arriveAt; self.readyBy = readyBy; self.window = window
        self.late = late; self.warn = warn; self.short = short; self.leaveBy = leaveBy; self.who = who
    }
}

/// How a plan's start time behaves in connection checks.
/// - fixed: you must be there by the start (flights, trains, reservations, tickets, most plans).
/// - window: the start is when it opens; arriving later is fine until the cutoff (hotel check-in).
/// - none: not a place you go (notes); skipped by connection checks.
public enum Timing: Hashable, Sendable {
    case fixed
    case window(cutoff: Int)
    case none

    public var isWindow: Bool {
        if case .window = self { true } else { false }
    }
}

/// Slack on top of travel time: the larger of a fixed number of minutes and a share of the
/// trip (trip settings travelBuffer, default 10 min, and travelBufferPct, default 15%).
/// No travel, no buffer.
public func bufferFor(_ state: TripState, _ travelMin: Int) -> Int {
    if travelMin <= 0 { return 0 }
    let s = state.trip.settings
    let fixed = settingNumber(s, "travelBuffer") ?? 10
    let pct = settingNumber(s, "travelBufferPct") ?? 15
    return Int(Swift.max(fixed, jsRound(Double(travelMin) * pct / 100)))
}

/// Latest hotel check-in, in minutes after midnight; 24:00 unless the trip says otherwise.
public let defaultLateCheckIn = 24 * 60

public func timingOf(_ state: TripState, _ item: Item) -> Timing {
    if item.kind == .note { return .none }
    let b = bookingOf(state, item)
    let cutoff = state.trip.settings?["lateCheckIn"]?.int ?? defaultLateCheckIn
    let windowEnd = Swift.max(cutoff, (item.startMin ?? 0) + item.durationMin)
    if let b, b.type == .hotel {
        // Checking in is a window; checking out is a deadline.
        if item.day == b.startDate && item.day != b.endDate { return .window(cutoff: windowEnd) }
        return .fixed
    }
    if b == nil && item.kind == .stay { return .window(cutoff: windowEnd) }
    return .fixed
}

/// A flight's arrival block starts at touchdown; its "after" time (immigration, bags) runs from then.
public func isArrival(_ state: TripState, _ item: Item) -> Bool {
    guard let b = bookingOf(state, item), b.type == .flight, let day = item.day else { return false }
    return day == b.endDate && day != b.startDate
}

public struct DayModel: Hashable, Sendable {
    public var placed: [Placed]
    public var gaps: [Gap]
    public var conflicts: Set<String>

    public init(placed: [Placed], gaps: [Gap], conflicts: Set<String>) {
        self.placed = placed; self.gaps = gaps; self.conflicts = conflicts
    }
}

public struct Padding: Hashable, Sendable {
    public var before: Int
    public var after: Int
    /// Why: "flight departure", "restaurant", ...
    public var source: String

    public init(before: Int, after: Int, source: String) {
        self.before = before; self.after = after; self.source = source
    }
}

/// Padding from the trip's settings (Connections), falling back to the built-in amounts.
private func padSetting(_ settings: JSONObject?, _ key: String, _ fallback: Int) -> Int {
    if case .number? = settings?[key], let n = settings?[key]?.int { return n }
    return fallback
}

public func defaultPadding(_ item: Item, booking: Booking? = nil, settings: JSONObject? = nil) -> Padding {
    let fb = padSetting(settings, "flightBefore", 120)
    let fa = padSetting(settings, "flightAfter", 60)
    guard let booking else {
        // [before, after] in minutes by category; booking type wins over category.
        return Padding(before: item.kind == .transit ? 10 : 0, after: 0, source: item.kind.rawValue)
    }
    switch booking.type {
    case .flight where booking.startDate == booking.endDate:
        // One block from departure to landing: airport time before, clearing the airport after.
        return Padding(before: fb, after: fa, source: "flight")
    case .flight:
        let arrival = item.day != nil && item.day == booking.endDate && item.day != booking.startDate
        return arrival ? Padding(before: 0, after: fa, source: "flight arrival") : Padding(before: fb, after: 0, source: "flight departure")
    case .train:
        return Padding(before: padSetting(settings, "trainBefore", 15), after: padSetting(settings, "trainAfter", 10), source: "train")
    case .restaurant:
        return Padding(before: padSetting(settings, "restaurantBefore", 10), after: 0, source: "restaurant")
    case .ticket:
        return Padding(before: padSetting(settings, "ticketBefore", 15), after: 0, source: "ticket")
    case .car:
        return Padding(before: padSetting(settings, "carBefore", 15), after: padSetting(settings, "carAfter", 15), source: "car")
    case .hotel:
        // Check-in and check-out need no arrive-early time of their own.
        return Padding(before: 0, after: 0, source: "hotel")
    }
}

public func paddingFor(_ state: TripState, _ item: Item) -> Padding {
    let d = defaultPadding(item, booking: bookingOf(state, item), settings: state.trip.settings)
    return Padding(before: item.padBefore ?? d.before, after: item.padAfter ?? d.after, source: d.source)
}

/// Who a plan applies to: a booking's travelers, otherwise everyone.
public func travelersOf(_ state: TripState, _ item: Item) -> [String] {
    if let b = bookingOf(state, item), !b.travelers.isEmpty { return b.travelers }
    return state.members.map(\.id)
}

public func isEveryone(_ state: TripState, _ ids: [String]) -> Bool {
    state.members.allSatisfy { ids.contains($0.id) }
}

/// Booking codes are private to the people on the booking. The server enforces this; the UI mirrors it.
public func canSeeCode(_ b: Booking, me: String) -> Bool { b.travelers.isEmpty || b.travelers.contains(me) }

public func distanceKm(_ a: (lat: Double, lng: Double), _ b: (lat: Double, lng: Double)) -> Double {
    func rad(_ d: Double) -> Double { d * Double.pi / 180 }
    let dLat = rad(b.lat - a.lat)
    let dLng = rad(b.lng - a.lng)
    let s1 = sin(dLat / 2), s2 = sin(dLng / 2)
    let h = s1 * s1 + cos(rad(a.lat)) * cos(rad(b.lat)) * s2 * s2
    return 2 * 6371 * asin(h.squareRoot())
}

/// Rough estimate until real routing lands (v1). nil when a place isn't geocoded or they're next door.
public func estimateTravel(_ a: Place, _ b: Place) -> Travel? {
    guard let alat = a.lat, let alng = a.lng, let blat = b.lat, let blng = b.lng else { return nil }
    let km = distanceKm((alat, alng), (blat, blng))
    if km < 0.25 { return nil }
    if km <= 1.5 { return Travel(minutes: Swift.max(5, Int(jsRound(km * 1.3 / 4.8 * 60))), mode: .walk, km: km, source: .estimate) }
    if km <= 25 { return Travel(minutes: Int(jsRound(8 + km * 1.25 / 28 * 60)), mode: .transit, km: km, source: .estimate) }
    return Travel(minutes: Int(jsRound(15 + km * 1.1)), mode: .train, km: km, source: .estimate)
}

/// The day's scheduled plans by start time, longer first on a tie.
public func scheduledOn(_ state: TripState, day: String) -> [Item] {
    state.items.values
        .filter { $0.day == day && $0.startMin != nil }
        .sorted { a, b in
            let sa = a.startMin ?? 0, sb = b.startMin ?? 0
            if sa != sb { return sa < sb }
            if a.durationMin != b.durationMin { return a.durationMin > b.durationMin }
            return a.id < b.id
        }
}

/// Travel between two plans: a stored leg (Google, AI, by hand) wins over the estimate.
public func travelBetween(_ state: TripState, _ a: Item, _ b: Item) -> Travel? {
    // A plan that is itself the getting-there ("Heathrow to the hotel") needs no travel before it:
    // it starts where the last plan ended, and its place is where it ends up.
    if b.kind == .transit && nonEmpty(b.bookingId) == nil { return nil }
    var est: Travel?
    if let pa = placeOf(state, a), let pb = placeOf(state, b) { est = estimateTravel(pa, pb) }
    guard let leg = state.legs[legKey(a.id, b.id)] else { return est }
    return Travel(minutes: leg.minutes, mode: leg.mode, km: est?.km ?? 0, source: TravelSource(leg.source),
                  note: leg.note, simulated: leg.simulated)
}

/// When someone can leave a plan that started at `start`. Arrival padding runs from touchdown.
public func freeAtOf(_ state: TripState, _ a: Item, start: Int) -> Int {
    let pad = paddingFor(state, a).after
    let aEnd = start + a.durationMin
    return isArrival(state, a) ? Swift.max(aEnd, start + pad) : aEnd + pad
}

/// Getting somewhere: flights, trains and car hire. Nobody checks in just before one of these.
private func isTransport(_ state: TripState, _ i: Item) -> Bool {
    if let b = bookingOf(state, i) { return b.type == .flight || b.type == .train || b.type == .car }
    return i.kind == .transit
}

/// The order one person does their day: the order you planned it, with two exceptions for
/// what's physically impossible. A window (hotel check-in) placed before a flight or train that
/// gets them there moves after it (you can't check in before you arrive), and a window that
/// overlaps the next fixed plan moves after that plan (you check in later).
public func sequence(_ state: TripState, _ mine: [Item]) -> [Item] {
    sequenceOrder(state, mine, mine.map { timingOf(state, $0) }).map { mine[$0] }
}

/// `sequence` as indices into `mine`, with each plan's timing worked out once.
private func sequenceOrder(_ state: TripState, _ mine: [Item], _ timing: [Timing]) -> [Int] {
    var seq = Array(mine.indices)
    for w in mine.indices {
        guard case .window(let cutoff) = timing[w], var at = seq.firstIndex(of: w) else { continue }
        seq.remove(at: at)
        // After any arrival (flight, train, car) that lands before the cutoff.
        var lastArrival = -1
        for k in seq.indices where k >= at {
            let f = mine[seq[k]]
            if isTransport(state, f) && (f.startMin ?? 0) < cutoff { lastArrival = k }
        }
        if lastArrival >= 0 { at = lastArrival + 1 }
        // Past fixed plans it would overlap.
        let wStart = mine[w].startMin ?? 0
        while at < seq.count, timing[seq[at]] == .fixed {
            let prevEnd = at > 0 ? (mine[seq[at - 1]].startMin ?? 0) + mine[seq[at - 1]].durationMin : 0
            guard Swift.max(wStart, prevEnd) + mine[w].durationMin > (mine[seq[at]].startMin ?? 0) else { break }
            at += 1
        }
        seq.insert(w, at: at)
    }
    return seq
}

public func dayModel(_ state: TripState, day: String, hide: Set<String> = []) -> DayModel {
    let items = scheduledOn(state, day: day)
    // Cards folded into another (one landing card for people on the same flight) take no lane.
    let shown = hide.isEmpty ? items : items.filter { !hide.contains($0.id) }

    // Calendar-style lanes: overlapping blocks sit side by side.
    var placed: [Placed] = []
    placed.reserveCapacity(shown.count)
    var clusterStart = 0
    var laneEnds: [Int] = []
    var clusterEnd = -1
    func flush() {
        for k in clusterStart..<placed.count { placed[k].lanes = laneEnds.count }
        clusterStart = placed.count
        laneEnds = []
    }
    for item in shown {
        let start = item.startMin ?? 0
        let end = start + item.durationMin
        if start >= clusterEnd { flush() }
        let lane: Int
        if let k = laneEnds.firstIndex(where: { $0 <= start }) {
            lane = k
            laneEnds[k] = end
        } else {
            lane = laneEnds.count
            laneEnds.append(end)
        }
        placed.append(Placed(item: item, lane: lane, lanes: 1))
        clusterEnd = Swift.max(clusterEnd, end)
    }
    flush()

    // Checks run per person: Leo's flight can't conflict with Maya's.
    let timings = items.map { timingOf(state, $0) }
    let travelers = items.map { travelersOf(state, $0) }
    var gaps: [String: Gap] = [:]
    var order: [String] = []
    var conflicts = Set<String>()
    for m in state.members {
        let idx = items.indices.filter { travelers[$0].contains(m.id) && timings[$0] != .none }
        let mine = idx.map { items[$0] }
        let mineTiming = idx.map { timings[$0] }
        let seqIdx = sequenceOrder(state, mine, mineTiming)
        // When each plan really starts for this person: reaching a window late pushes it back,
        // and whatever comes next is checked from there.
        var actual: [String: Int] = [:]
        for k in seqIdx.indices.dropFirst() {
            let a = mine[seqIdx[k - 1]], b = mine[seqIdx[k]]
            let ta = mineTiming[seqIdx[k - 1]], tb = mineTiming[seqIdx[k]]
            let aStart = actual[a.id] ?? (a.startMin ?? 0)
            let aEnd = aStart + a.durationMin
            let bStart = b.startMin ?? 0
            // Two fixed plans that overlap can't both happen. A window can always move.
            if bStart < aEnd && ta == .fixed && tb == .fixed {
                conflicts.insert(a.id)
                conflicts.insert(b.id)
                continue
            }
            let travel = travelBetween(state, a, b)
            let padAfter = paddingFor(state, a).after
            let padBefore = tb.isWindow ? 0 : paddingFor(state, b).before
            let travelMin = travel?.minutes ?? 0
            let freeAt = freeAtOf(state, a, start: aStart)
            let arriveAt = freeAt + travelMin
            let readyBy: Int
            if case .window(let cutoff) = tb { readyBy = cutoff } else { readyBy = bStart - padBefore }
            let buffer = bufferFor(state, travelMin)
            let short = Swift.max(0, arriveAt + buffer - readyBy)
            let late = tb.isWindow ? Swift.max(0, arriveAt - bStart) : 0
            if tb.isWindow { actual[b.id] = Swift.max(bStart, arriveAt) }

            let key = legKey(a.id, b.id)
            if gaps[key] != nil {
                gaps[key]?.who.append(m.id)
                continue
            }
            let need = freeAt - aEnd + travelMin + buffer + padBefore
            if need <= 0 && late == 0 && short == 0 { continue }
            let drawnEnd = (a.startMin ?? 0) + a.durationMin
            gaps[key] = Gap(
                fromId: a.id, toId: b.id, startMin: drawnEnd, gapMin: bStart - drawnEnd, travel: travel,
                padAfter: padAfter, padBefore: padBefore, need: need, buffer: buffer, freeAt: freeAt,
                arriveAt: arriveAt, readyBy: readyBy, window: tb.isWindow, late: late, warn: short > 0,
                short: short, leaveBy: readyBy - travelMin - buffer, who: [m.id]
            )
            order.append(key)
        }
    }
    let out = order.compactMap { gaps[$0] }
        .filter { !hide.contains($0.fromId) && !hide.contains($0.toId) }
        .map { g -> Gap in
            guard isEveryone(state, g.who) else { return g }
            var all = g
            all.who = []
            return all
        }
    return DayModel(placed: placed, gaps: out, conflicts: conflicts)
}

public func hotels(_ state: TripState) -> [Booking] {
    bookingsByKey(state).filter { $0.type == .hotel }
}

/// City for a day: the hotel you sleep in that night, else the one you check out of.
public func cityFor(_ state: TripState, day: String) -> String {
    let hs = hotels(state)
    if let city = nonEmpty(hs.first(where: { $0.startDate <= day && day < $0.endDate })?.city) { return city }
    return hs.first(where: { $0.endDate == day })?.city ?? ""
}

public func warningCount(_ state: TripState, days: [String]) -> Int {
    var n = 0
    for d in days {
        let m = dayModel(state, day: d)
        n += m.gaps.filter(\.warn).count + (m.conflicts.isEmpty ? 0 : 1)
    }
    return n
}

public func lastNight(_ h: Booking) -> String { addDays(h.endDate, -1) }

public func whoLabel(_ state: TripState, _ who: [String]) -> String {
    who.map { id in state.members.first { $0.id == id }?.name ?? "?" }.joined(separator: ", ")
}

/// Short label for a connection that doesn't fit. When leaving earlier is still possible it says
/// when to leave ("Maya · short 20m · leave by 14:10"); when it isn't, it says when they'd get there
/// ("Leo · 1h late · gets there 19:00").
public func gapLabel(_ state: TripState, _ g: Gap, twelveHour: Bool = true) -> String {
    let who = g.who.isEmpty ? "" : "\(whoLabel(state, g.who)) · "
    // Cutting the earlier plan short only helps if it's something you can leave (not a flight or train).
    var leavable = false
    if let from = state.items[g.fromId] {
        let fb = bookingOf(state, from)
        let ride = fb.map { $0.type == .flight || $0.type == .train || $0.type == .car } ?? false
        leavable = !ride && g.leaveBy >= (from.startMin ?? 0)
    }
    if leavable && !g.window {
        return "\(who)short \(fmtDur(g.short)) · leave by \(fmtTime(Swift.max(0, g.leaveBy), twelveHour: twelveHour))"
    }
    return "\(who)\(fmtDur(g.short)) late · gets there \(fmtTime(g.arriveAt, twelveHour: twelveHour))"
}

/// Quiet note for arriving after a window opens, e.g. "Leo · checks in ~19:00".
public func lateLabel(_ state: TripState, _ g: Gap, twelveHour: Bool = true) -> String {
    let who = g.who.isEmpty ? "" : "\(whoLabel(state, g.who)) · "
    let verb = state.items[g.toId]?.kind == .stay ? "checks in" : "gets there"
    return "\(who)\(verb) ~\(fmtTime(g.arriveAt, twelveHour: twelveHour))"
}

/// Breakdown for tooltips: "1h after landing + 42 min transit + 2h before departure".
public func gapBreakdown(_ state: TripState, _ g: Gap, twelveHour: Bool = true) -> String {
    func time(_ m: Int) -> String { fmtTime(m, twelveHour: twelveHour) }
    var parts: [String] = []
    if g.padAfter != 0 {
        let counted = g.freeAt - g.startMin < g.padAfter ? " (counted from landing)" : ""
        parts.append("\(fmtDur(g.padAfter)) after \(state.items[g.fromId]?.title ?? "the previous plan")\(counted)")
    }
    if let t = g.travel {
        let note = nonEmpty(t.note).map { ": \($0)" } ?? ""
        parts.append("\(t.minutes) min \(t.mode.label) (\(t.source.label)\(note))")
    }
    if g.buffer != 0 { parts.append("\(g.buffer) min buffer") }
    if g.padBefore != 0 { parts.append("\(fmtDur(g.padBefore)) before \(state.items[g.toId]?.title ?? "the next plan")") }
    let to = state.items[g.toId]?.title ?? "the next plan"
    if g.window {
        let head = "Free at \(time(g.freeAt)), gets to \(to) at \(time(g.arriveAt))"
        let why = parts.isEmpty ? "" : " (\(parts.joined(separator: " + ")))"
        if g.warn { return "\(head)\(why): after the \(time(g.readyBy)) cutoff." }
        let tail = g.late != 0
            ? "It opens at \(time(state.items[g.toId]?.startMin ?? 0)), so arriving later is fine (until \(time(g.readyBy)))."
            : "In time."
        return "\(head)\(why). \(tail)"
    }
    return "Needs \(fmtDur(g.need)): \(parts.joined(separator: " + ")). \(fmtDur(g.gapMin)) free."
}

/// Plans that have a date outside the trip (after the trip dates changed). Shown in "Not in trip".
public func outsideTrip(_ state: TripState) -> [Item] {
    state.items.values
        .filter { i in i.day.map { !inTrip(state.trip, $0) } ?? false }
        .sorted { a, b in
            let da = a.day ?? "", db = b.day ?? ""
            if da != db { return da < db }
            let sa = a.startMin ?? 0, sb = b.startMin ?? 0
            if sa != sb { return sa < sb }
            return a.id < b.id
        }
}

// MARK: - Lookups shared by the Logic files

/// The plan's booking (`item.bookingId ? state.bookings[item.bookingId] : undefined`).
@inline(__always) func bookingOf(_ state: TripState, _ item: Item) -> Booking? {
    guard let id = nonEmpty(item.bookingId) else { return nil }
    return state.bookings[id]
}

@inline(__always) func placeOf(_ state: TripState, _ item: Item) -> Place? {
    guard let id = nonEmpty(item.placeId) else { return nil }
    return state.places[id]
}

/// Bookings in key order (the order the server sends them in).
func bookingsByKey(_ state: TripState) -> [Booking] {
    state.bookings.sorted { $0.key < $1.key }.map(\.value)
}

/// A trip setting that is a number (`typeof v === 'number'`).
private func settingNumber(_ settings: JSONObject?, _ key: String) -> Double? {
    if case .number(let n)? = settings?[key] { return n }
    return nil
}
