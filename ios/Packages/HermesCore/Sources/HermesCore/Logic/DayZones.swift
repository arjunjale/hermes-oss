import Foundation

// Mirrors design/src/dayzones.ts (D30). Every day of a trip has a time zone: where you are that
// day. Plans keep local wall-clock times (dinner at 20:00 in Paris is 20:00), and only things that
// cross zones (flights, trains) convert.
//
// A day's zone is, in order: one set by hand for that day; the zone a flight or train lands in
// that day (the last landing, if several); the zone of that night's hotel; the zone a flight or
// train leaves from that day (the first, so a day you fly out from runs on the airport's clock);
// the zone of the day before (so everything after a landing, a checkout day, or a night with no
// hotel stays where you are); else the trip's home zone.
//
// Whose trip this is (the TS's setViewer) is the `viewer` parameter: zones follow your own
// flights, trains and hotels (other people's landings don't move your clock), and only your own
// journeys are drawn. nil, everything counts.
//
// The TS caches its derived zones per state object. Here `TripZones` holds them: build one per
// state (and viewer) and ask it about every day; the free functions build one per call.

/// A booking that's yours: you're on it, or it names no one (or there's no viewer).
public func isMine(_ b: Booking, viewer: String?) -> Bool {
    guard let viewer = nonEmpty(viewer) else { return true }
    return b.travelers.isEmpty || b.travelers.contains(viewer)
}

/// A day split by a ride that changes zone (London 10:00 to Istanbul 16:00 local): before it leaves
/// the day is in the zone it leaves from, after it lands in the zone it lands in. Times are the
/// local clock wherever you are, so the ride shows from its local departure to its local arrival.
public struct Split: Hashable, Sendable {
    public enum Mode: String, Hashable, Sendable {
        /// Before depMin the board shows the old zone's clock, from arrMin the new one's.
        case clock
        /// The ride lands at or before it leaves on the clock (a short hop west), so the whole day
        /// runs on the new zone; depMin is the departure in the new zone, and plans before it
        /// happened on the old zone's clock (the board labels them).
        case shifted
    }

    public var mode: Mode
    public var depMin: Int
    public var arrMin: Int
    public var from: String
    public var to: String

    public init(mode: Mode, depMin: Int, arrMin: Int, from: String, to: String) {
        self.mode = mode; self.depMin = depMin; self.arrMin = arrMin; self.from = from; self.to = to
    }
}

/// Where an instant falls on the board: a trip day and a minute on its clock.
public struct BoardTime: Hashable, Sendable {
    public var day: String
    public var min: Int

    public init(day: String, min: Int) {
        self.day = day; self.min = min
    }
}

public struct ZoneMark: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case `switch`, before
    }

    /// Board minute.
    public var min: Int
    public var kind: Kind
    public var label: String
    public var jump: String
    /// At the very top of the day: the label sits below the line, clear of the header.
    public var top: Bool

    public init(min: Int, kind: Kind, label: String, jump: String, top: Bool = false) {
        self.min = min; self.kind = kind; self.label = label; self.jump = jump; self.top = top
    }
}

/// For a plan whose own clock differs from the board's (before a 'shifted' ride): "09:00 Paris".
public struct LocalNote: Hashable, Sendable {
    public var min: Int
    public var city: String

    public init(min: Int, city: String) {
        self.min = min; self.city = city
    }
}

/// The instants a trip day shows (ms), the instant its board midnight stands for, and its zone.
public struct DayWindow: Hashable, Sendable {
    public var from: Int
    public var to: Int
    public var midnight: Int
    public var zone: String

    public init(from: Int, to: Int, midnight: Int, zone: String) {
        self.from = from; self.to = to; self.midnight = midnight; self.zone = zone
    }
}

/// A leg in the air (or on the rails), or a layover between two, as drawn on one day.
public struct Piece: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case leg, layover
    }

    public var kind: Kind
    public var bookingId: String
    public var itemId: String?
    /// Board minutes on this day (on its clock).
    public var start: Int
    public var end: Int
    /// It began on an earlier day.
    public var before: Bool
    /// It carries on into the next day.
    public var after: Bool
    public var number: String
    public var from: String
    public var to: String
    public var depMs: Int
    public var arrMs: Int
    public var fromTz: String
    public var toTz: String

    public init(kind: Kind, bookingId: String, itemId: String?, start: Int, end: Int, before: Bool, after: Bool,
                number: String, from: String, to: String, depMs: Int, arrMs: Int, fromTz: String, toTz: String) {
        self.kind = kind; self.bookingId = bookingId; self.itemId = itemId; self.start = start; self.end = end
        self.before = before; self.after = after; self.number = number; self.from = from; self.to = to
        self.depMs = depMs; self.arrMs = arrMs; self.fromTz = fromTz; self.toTz = toTz
    }
}

/// A trip's day zones, splits and day windows for one viewer, worked out once.
public struct TripZones: Sendable {
    public let state: TripState
    public let viewer: String?
    /// The trip's days.
    public let days: [String]
    /// The zone of each trip day (dayZones).
    public let zones: [String: String]
    /// Days split by a short ride that changes zone, by date.
    public let splits: [String: Split]
    /// The instants each trip day shows (dayWindows).
    public let windows: [String: DayWindow]
    private let home: String
    /// Your own flights and trains, in key order.
    private let rides: [Booking]
    /// The first non-"departs" card of each booking (by item key), for journey pieces.
    private let cardOf: [String: Item]

    public init(_ state: TripState, viewer: String? = nil) {
        self.state = state
        self.viewer = viewer
        let days = tripDays(state.trip)
        self.days = days
        let home = nonEmpty(state.trip.tz) ?? "UTC"
        self.home = home
        let mine = bookingsByKey(state).filter { isMine($0, viewer: viewer) }
        let rides = mine.filter { $0.type == .flight || $0.type == .train }
        self.rides = rides

        let splits = Self.splits(rides)
        self.splits = splits
        let zones = Self.zones(state, mine: mine, rides: rides, days: days, home: home)
        self.zones = zones

        // Each moment belongs to one day only, the earlier one, so nothing is drawn twice.
        var windows: [String: DayWindow] = [:]
        var prevEnd = Int.min
        for d in days {
            let zone = nonEmpty(zones[d]) ?? home
            let sp = splits[d]
            // A split day starts on the clock it leaves from.
            let midnight = zonedToMs(d, 0, sp?.mode == .clock ? sp?.from ?? zone : zone) ?? 0
            let end = zonedToMs(d, 24 * 60, zone) ?? midnight
            let from = Swift.max(midnight, prevEnd)
            windows[d] = DayWindow(from: from, to: Swift.max(end, from), midnight: midnight, zone: zone)
            prevEnd = Swift.max(end, from)
        }
        self.windows = windows

        var cardOf: [String: (key: String, item: Item)] = [:]
        for (key, i) in state.items {
            guard let b = i.bookingId, i.role != .departs else { continue }
            if let have = cardOf[b], have.key < key { continue }
            cardOf[b] = (key, i)
        }
        self.cardOf = cardOf.mapValues(\.item)
    }

    private static func splits(_ rides: [Booking]) -> [String: Split] {
        var out: [String: Split] = [:]
        for b in rides {
            guard let st = nonEmpty(b.startTime), let et = nonEmpty(b.endTime), !b.startTz.isEmpty, !b.endTz.isEmpty,
                  b.startDate == b.endDate, b.startTz != b.endTz, out[b.startDate] == nil,
                  let depMin = parseTime(st), let arrMin = parseTime(et),
                  let dep = zonedToMs(b.startDate, depMin, b.startTz),
                  let arr = zonedToMs(b.endDate, arrMin, b.endTz) else { continue }
            // Only short rides split a day. A long flight that lands on the date it left (east over
            // the date line) leaves the day where you spent it; the new zone starts the next day.
            if arr - dep > 4 * 3_600_000 { continue }
            if arrMin > depMin {
                out[b.startDate] = Split(mode: .clock, depMin: depMin, arrMin: arrMin, from: b.startTz, to: b.endTz)
            } else {
                let at = msToZoned(dep, b.endTz)
                out[b.startDate] = Split(mode: .shifted, depMin: at.date == b.startDate ? at.min : 0, arrMin: arrMin,
                                         from: b.startTz, to: b.endTz)
            }
        }
        return out
    }

    private static func zones(_ state: TripState, mine: [Booking], rides: [Booking], days: [String],
                              home: String) -> [String: String] {
        let set = state.trip.dayZones ?? [:]
        let hotels = mine.filter { $0.type == .hotel }
        func hotelZone(_ d: String) -> String? {
            guard let h = hotels.first(where: { $0.startDate <= d && d < $0.endDate }) else { return nil }
            return nonEmpty(nonEmpty(h.placeId).flatMap { state.places[$0]?.tz }) ?? nonEmpty(h.startTz)
        }
        func instant(_ date: String, _ time: String?, _ tz: String) -> Int? {
            nonEmpty(time).flatMap(parseTime).flatMap { zonedToMs(date, $0, tz) }
        }
        // Landings by local arrival date: the latest one that day wins. A long journey that lands on
        // the same date it left (over the date line) instead switches the zone from the next day.
        var landed: [String: (tz: String, at: Int)] = [:]
        var after: [String: String] = [:]
        for b in rides where !b.endDate.isEmpty && !b.endTz.isEmpty {
            let at = instant(b.endDate, b.endTime, b.endTz) ?? 0
            let left = nonEmpty(b.startTz) == nil ? at : instant(b.startDate, b.startTime, b.startTz) ?? at
            if b.startDate == b.endDate && b.startTz != b.endTz && at - left > 4 * 3_600_000 {
                after[b.endDate] = b.endTz
                continue
            }
            if let l = landed[b.endDate], !(at > l.at) { continue }
            landed[b.endDate] = (b.endTz, at)
        }
        // Departures by local departure date: the earliest one that day.
        var left: [String: (tz: String, at: Int)] = [:]
        for b in rides where !b.startDate.isEmpty && !b.startTz.isEmpty {
            let at = instant(b.startDate, b.startTime, b.startTz) ?? Int.max
            if let l = left[b.startDate], !(at < l.at) { continue }
            left[b.startDate] = (b.startTz, at)
        }
        var out: [String: String] = [:]
        var prev = home
        for d in days {
            let z = nonEmpty(set[d]) ?? landed[d]?.tz ?? hotelZone(d) ?? left[d]?.tz ?? prev
            out[d] = z
            prev = after[d] ?? z
        }
        return out
    }

    /// The zone of one day (the home zone for days outside the trip).
    public func zoneOf(_ day: String?) -> String {
        if let d = nonEmpty(day), let z = nonEmpty(zones[d]) { return z }
        return home
    }

    /// True when the trip's days aren't all in one zone (then the board labels each day's zone).
    public var manyZones: Bool { Set(zones.values).count > 1 }

    /// The zone the board's clock shows at a time of day (the old zone before a 'clock' split).
    public func zoneAt(_ day: String?, min: Int?) -> String {
        if let d = nonEmpty(day), let sp = splits[d], sp.mode == .clock, let min, min < sp.depMin { return sp.from }
        return zoneOf(day)
    }

    /// The zone you're actually in at a time of day (differs from the board's clock only before a 'shifted' ride).
    public func localZoneAt(_ day: String?, min: Int?) -> String {
        if let d = nonEmpty(day), let sp = splits[d], let min, min < sp.depMin { return sp.from }
        return zoneOf(day)
    }

    /// Where an instant falls on the board: the day (of `days`, the trip's by default) whose own
    /// zone puts it on that day.
    public func onBoard(_ ms: Int, days: [String]? = nil) -> BoardTime? {
        for d in days ?? self.days {
            if let split = splits[d], split.mode == .clock {
                // Before (or during) the ride: the clock where it left from.
                let a = msToZoned(ms, split.from)
                let b = msToZoned(ms, zoneOf(d))
                if b.date == d && b.min >= split.arrMin { return BoardTime(day: d, min: b.min) }
                if a.date == d && a.min < split.arrMin { return BoardTime(day: d, min: a.min) }
                continue
            }
            let at = msToZoned(ms, zoneOf(d))
            if at.date == d { return BoardTime(day: d, min: at.min) }
        }
        return nil
    }

    /// Lines to draw in a day's column where the time zone changes.
    public func zoneMarks(day: String, dayStart: Int = defaultDayStart) -> [ZoneMark] {
        if let sp = splits[day] {
            var out: [ZoneMark] = []
            if sp.mode == .shifted {
                out.append(ZoneMark(min: sp.depMin, kind: .before, label: "\(zoneCity(sp.from)) time above", jump: ""))
            }
            out.append(ZoneMark(min: sp.arrMin, kind: .switch, label: "\(zoneCity(sp.to)) time",
                                jump: jump(from: sp.from, to: sp.to, day: day)))
            return out
        }
        guard let i = days.firstIndex(of: day), i > 0 else { return [] }
        let prev = splits[days[i - 1]]?.to ?? zoneOf(days[i - 1])
        let now = zoneOf(day)
        guard prev != now else { return [] }
        // At the landing that changed it (you switch clocks when you arrive), else at the top.
        let land = journeyPieces(day: day).last { $0.kind == .leg && !$0.after && $0.toTz == now }
        return [ZoneMark(min: land?.end ?? dayStart, kind: .switch, label: "\(zoneCity(now)) time",
                         jump: jump(from: prev, to: now, day: day), top: land == nil)]
    }

    /// For a plan whose own clock differs from the board's (before a 'shifted' ride): "09:00 Paris".
    public func localNote(day: String, min: Int) -> LocalNote? {
        let board = zoneAt(day, min: min)
        let local = localZoneAt(day, min: min)
        guard board != local, let ms = zonedToMs(day, min, board) else { return nil }
        return LocalNote(min: msToZoned(ms, local).min, city: zoneCity(local))
    }

    /// Every flight and train leg and layover that falls on a day, from the bookings themselves:
    /// a journey is drawn whole (SFO to JFK, the layover, JFK to LHR across midnight), not just
    /// where its card sits. Short rides that are one block on the board are left to that block.
    public func journeyPieces(day: String) -> [Piece] {
        guard let w = windows[day] else { return [] }
        var out: [Piece] = []
        for b in rides {
            // Only your own journeys are drawn whole; for everyone else you see their landing card.
            let item = cardOf[b.id]
            if item?.role == .ride { continue }
            let segs: [Segment]
            if let s = b.segments, !s.isEmpty {
                segs = s
            } else {
                segs = [Segment(number: "", from: "", to: "", depDate: b.startDate, depTime: b.startTime ?? "",
                                fromTz: b.startTz, arrDate: b.endDate, arrTime: b.endTime ?? "", toTz: b.endTz)]
            }
            func at(_ date: String, _ time: String, _ tz: String) -> Int? {
                guard !date.isEmpty, !time.isEmpty, !tz.isEmpty, let m = parseTime(time) else { return nil }
                return zonedToMs(date, m, tz)
            }
            let legs = segs.map { (g: $0, a: at($0.depDate, $0.depTime, $0.fromTz), z: at($0.arrDate, $0.arrTime, $0.toTz)) }
            func add(_ kind: Piece.Kind, _ a: Int, _ z: Int, _ g: Segment, _ next: Segment? = nil) {
                let lo = Swift.max(a, w.from)
                let hi = Swift.min(z, w.to)
                if hi <= lo { return }
                let leg = kind == .leg
                out.append(Piece(
                    kind: kind, bookingId: b.id, itemId: item?.id,
                    start: roundDiv(lo - w.midnight, 60_000), end: roundDiv(hi - w.midnight, 60_000),
                    before: a < w.from, after: z > w.to,
                    number: leg ? nonEmpty(g.number) ?? b.title : "",
                    from: leg ? g.from : g.to, to: leg ? g.to : next?.from ?? g.to,
                    depMs: a, arrMs: z,
                    fromTz: leg ? g.fromTz : g.toTz, toTz: leg ? g.toTz : next?.fromTz ?? g.toTz
                ))
            }
            for (i, l) in legs.enumerated() {
                if let a = l.a, let z = l.z, z > a { add(.leg, a, z, l.g) }
                if i + 1 < legs.count, let z = l.z, let na = legs[i + 1].a, na > z { add(.layover, z, na, l.g, legs[i + 1].g) }
            }
        }
        // Stable by start, like Array.prototype.sort.
        return out.enumerated()
            .sorted { $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset }
            .map(\.element)
    }
}

// MARK: - The TS functions (each builds a TripZones; build one yourself to ask about many days)

public func splits(_ state: TripState, viewer: String? = nil) -> [String: Split] {
    TripZones(state, viewer: viewer).splits
}

public func dayZones(_ state: TripState, viewer: String? = nil) -> [String: String] {
    TripZones(state, viewer: viewer).zones
}

/// The zone of one day (the home zone for days outside the trip).
public func zoneOf(_ state: TripState, day: String?, viewer: String? = nil) -> String {
    guard nonEmpty(day) != nil else { return nonEmpty(state.trip.tz) ?? "UTC" }
    return TripZones(state, viewer: viewer).zoneOf(day)
}

public func zoneAt(_ state: TripState, day: String?, min: Int?, viewer: String? = nil) -> String {
    TripZones(state, viewer: viewer).zoneAt(day, min: min)
}

public func localZoneAt(_ state: TripState, day: String?, min: Int?, viewer: String? = nil) -> String {
    TripZones(state, viewer: viewer).localZoneAt(day, min: min)
}

public func manyZones(_ state: TripState, viewer: String? = nil) -> Bool {
    TripZones(state, viewer: viewer).manyZones
}

public func onBoard(_ ms: Int, _ state: TripState, days: [String]? = nil, viewer: String? = nil) -> BoardTime? {
    TripZones(state, viewer: viewer).onBoard(ms, days: days)
}

/// "+2h", "−1h", "+5h 30m": how far the clock jumps going from one zone to another on a day.
public func jump(from: String, to: String, day: String) -> String {
    guard let ms = zonedToMs(day, 12 * 60, to) else { return "" }
    let d = offsetMin(ms, to) - offsetMin(ms, from)
    if d == 0 { return "" }
    let a = abs(d), h = a / 60, m = a % 60
    return (d > 0 ? "+" : "\u{2212}") + (h != 0 ? "\(h)h" : "") + (h != 0 && m != 0 ? " " : "") + (m != 0 ? "\(m)m" : "")
}

public func zoneMarks(_ state: TripState, day: String, dayStart: Int = defaultDayStart, viewer: String? = nil) -> [ZoneMark] {
    TripZones(state, viewer: viewer).zoneMarks(day: day, dayStart: dayStart)
}

public func localNote(_ state: TripState, day: String, min: Int, viewer: String? = nil) -> LocalNote? {
    TripZones(state, viewer: viewer).localNote(day: day, min: min)
}

/// The instants each trip day shows. A day runs midnight to midnight on its own clock, but days
/// in different zones overlap (Friday on Pacific time runs until 08:00 Saturday in London) or
/// leave gaps; each moment belongs to one day only, the earlier one, so nothing is drawn twice.
public func dayWindows(_ state: TripState, viewer: String? = nil) -> [String: DayWindow] {
    TripZones(state, viewer: viewer).windows
}

public func journeyPieces(_ state: TripState, day: String, viewer: String? = nil) -> [Piece] {
    TripZones(state, viewer: viewer).journeyPieces(day: day)
}
