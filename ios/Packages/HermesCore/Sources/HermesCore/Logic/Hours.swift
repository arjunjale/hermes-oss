import Foundation

// Mirrors design/src/hours.ts. Opening hours from Google, stored on a place:
// hours[weekday] = [[openMin, closeMin], …], Sunday = 0, closeMin may pass 1440 (open past
// midnight). Missing = unknown. Same shape as `Place.hours`.

public typealias WeekHours = [[[Int]]]

private let dayNames = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]

private func weekday(_ day: String) -> Int? { epochDay(day).map(weekdayOf) }

/// The open intervals that touch a date, in that date's minutes (yesterday's late hours included).
private func intervalsOn(_ hours: WeekHours, _ wd: Int) -> [(open: Int, close: Int)] {
    var out: [(open: Int, close: Int)] = []
    for iv in hours[(wd + 6) % 7] where iv.count >= 2 && iv[1] > 1440 { out.append((0, iv[1] - 1440)) }
    for iv in hours[wd] where iv.count >= 2 { out.append((iv[0], iv[1])) }
    return out
}

/// Is the place open for the whole of [start, start + duration) on that date? nil = unknown hours.
public func openFor(_ hours: WeekHours?, day: String, start: Int, duration: Int) -> Bool? {
    guard let hours, hours.count == 7 else { return nil }
    guard let wd = weekday(day) else { return false }
    let end = start + duration
    return intervalsOn(hours, wd).contains { $0.open <= start && end <= $0.close }
}

/// "Open 10:00–02:00" or "Closed on Sundays" for a date ("" when the hours are unknown).
public func hoursLabel(_ hours: WeekHours?, day: String, twelveHour: Bool = true) -> String {
    guard let hours, hours.count == 7, let wd = weekday(day) else { return "" }
    let today = hours[wd]
    if today.isEmpty { return "Closed on \(dayNames[wd])" }
    if today.contains(where: { $0.count >= 2 && $0[0] == 0 && $0[1] >= 1440 }) { return "Open 24 hours" }
    let spans = today.compactMap { iv -> String? in
        guard iv.count >= 2 else { return nil }
        return "\(fmtTime(iv[0], twelveHour: twelveHour))–\(fmtTime(iv[1] % 1440, twelveHour: twelveHour))"
    }
    return "Open \(spans.joined(separator: ", "))"
}
