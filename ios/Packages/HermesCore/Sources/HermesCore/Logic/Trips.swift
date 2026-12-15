import Foundation

// Mirrors design/src/trips.ts: trip summaries as the trip list shows them. The summary type
// itself is `TripSummary` (Model/Session.swift), whose decoder already fills in what an older
// server may not send (the TS normalizeTrip). allZones() and localZone() live in Zones.swift.

/// Today's date (YYYY-MM-DD) where the trip is (the device's zone when it has none or an unknown one).
public func todayIn(_ tz: String?, now: Date = Date()) -> String {
    today(now: now, timeZone: nonEmpty(tz).flatMap(timeZone) ?? .current)
}

/// Whole days from a to b ("YYYY-MM-DD"); 0 when either isn't a date (the TS gives NaN).
public func daysBetween(_ a: String, _ b: String) -> Int {
    guard let x = epochDay(a), let y = epochDay(b) else { return 0 }
    return y - x
}

public enum Phase: Hashable, Sendable {
    case upcoming(days: Int)
    case now(day: Int, of: Int)
    case past(ago: Int)
}

public func phaseOf(startDate: String, endDate: String, tz: String?, now: Date = Date()) -> Phase {
    let today = todayIn(tz, now: now)
    let of = daysBetween(startDate, endDate) + 1
    if today < startDate { return .upcoming(days: daysBetween(today, startDate)) }
    if today > endDate { return .past(ago: daysBetween(endDate, today)) }
    return .now(day: daysBetween(startDate, today) + 1, of: of)
}

public func phaseOf(_ t: TripSummary, now: Date = Date()) -> Phase {
    phaseOf(startDate: t.startDate, endDate: t.endDate, tz: t.tz, now: now)
}

public func phaseLabel(_ p: Phase) -> String {
    switch p {
    case .upcoming(let days): days == 0 ? "Starts today" : days == 1 ? "Tomorrow" : "In \(days) days"
    case .now(let day, let of): "Day \(day) of \(of)"
    case .past(let ago): ago < 2 ? "Just ended" : ago < 60 ? "\(ago) days ago" : "\(Int(jsRound(Double(ago) / 30))) months ago"
    }
}

/// "Sat 20 Mar – Sun 4 Apr 2027" (the first year too when they differ).
public func fmtRange(_ start: String, _ end: String) -> String {
    let a = fmtDay(start)
    let b = fmtDay(end)
    let y1 = String(start.prefix(4))
    let y2 = String(end.prefix(4))
    return "\(a.weekday) \(a.date)\(y1 != y2 ? " \(y1)" : "") – \(b.weekday) \(b.date) \(y2)"
}

public func tripLength(startDate: String, endDate: String) -> Int { daysBetween(startDate, endDate) + 1 }

public func tripLength(_ t: TripSummary) -> Int { tripLength(startDate: t.startDate, endDate: t.endDate) }

/// The trip's dates, at most 120.
public func datesOf(startDate: String, endDate: String) -> [String] {
    var out: [String] = []
    var d = startDate
    while d <= endDate && out.count < 120 {
        out.append(d)
        let next = addDays(d, 1)
        if next <= d { break }
        d = next
    }
    return out
}

public func datesOf(_ t: TripSummary) -> [String] { datesOf(startDate: t.startDate, endDate: t.endDate) }

/// "Asia/Tokyo" -> "Tokyo".
public func tzCity(_ tz: String?) -> String {
    guard let tz, !tz.isEmpty else { return "" }
    guard tz.contains("/") else { return tz }
    return zoneCity(tz)
}

/// The time now in a zone (the device's when none), on the person's clock; "" for an unknown zone.
public func timeIn(_ tz: String?, twelveHour: Bool = true, now: Date = Date()) -> String {
    let id = nonEmpty(tz) ?? TimeZone.current.identifier
    guard validZone(id) else { return "" }
    let ms = Int((now.timeIntervalSince1970 * 1000).rounded(.down))
    return fmtTime(msToZoned(ms, id).min, twelveHour: twelveHour)
}

public struct SortedTrips: Hashable, Sendable {
    public var now: [TripSummary]
    public var next: [TripSummary]
    public var past: [TripSummary]

    public init(now: [TripSummary], next: [TripSummary], past: [TripSummary]) {
        self.now = now; self.next = next; self.past = past
    }
}

/// Order trips for a list: happening now, then upcoming (soonest first), then past (latest first).
public func sortTrips(_ list: [TripSummary], now: Date = Date()) -> SortedTrips {
    var current: [TripSummary] = []
    var next: [(Int, TripSummary)] = []
    var past: [(Int, TripSummary)] = []
    for (k, t) in list.enumerated() {
        switch phaseOf(t, now: now) {
        case .now: current.append(t)
        case .upcoming: next.append((k, t))
        case .past: past.append((k, t))
        }
    }
    // Stable sorts, like Array.prototype.sort.
    next.sort { $0.1.startDate != $1.1.startDate ? $0.1.startDate < $1.1.startDate : $0.0 < $1.0 }
    past.sort { $0.1.endDate != $1.1.endDate ? $0.1.endDate > $1.1.endDate : $0.0 < $1.0 }
    return SortedTrips(now: current, next: next.map(\.1), past: past.map(\.1))
}

/// The order categories stack in a day bar: experiences first, logistics last.
public let kindOrder: [Kind] = [.sights, .culture, .nature, .food, .nightlife, .shopping, .stay, .transit, .note]

public struct ZoneChoice: Hashable, Sendable {
    public var label: String
    public var tz: String

    public init(label: String, tz: String) {
        self.label = label; self.tz = tz
    }
}

public let popularZones: [ZoneChoice] = [
    ZoneChoice(label: "Tokyo", tz: "Asia/Tokyo"),
    ZoneChoice(label: "Seoul", tz: "Asia/Seoul"),
    ZoneChoice(label: "Shanghai", tz: "Asia/Shanghai"),
    ZoneChoice(label: "Bangkok", tz: "Asia/Bangkok"),
    ZoneChoice(label: "Bali", tz: "Asia/Makassar"),
    ZoneChoice(label: "Delhi", tz: "Asia/Kolkata"),
    ZoneChoice(label: "Dubai", tz: "Asia/Dubai"),
    ZoneChoice(label: "London", tz: "Europe/London"),
    ZoneChoice(label: "Paris", tz: "Europe/Paris"),
    ZoneChoice(label: "Rome", tz: "Europe/Rome"),
    ZoneChoice(label: "Mexico City", tz: "America/Mexico_City"),
    ZoneChoice(label: "New York", tz: "America/New_York"),
    ZoneChoice(label: "Los Angeles", tz: "America/Los_Angeles"),
    ZoneChoice(label: "Honolulu", tz: "Pacific/Honolulu"),
]
