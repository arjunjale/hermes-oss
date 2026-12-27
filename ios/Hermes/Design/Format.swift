import Foundation
import HermesCore

/// Display formatting in the person's own locale. Trip dates are "YYYY-MM-DD" strings and
/// times are minutes after local midnight; they are shown as they are, never shifted to the
/// phone's time zone (a plan at 9:00 in Kyoto says 9:00 wherever you read it).
enum Fmt {
    private static let utc = TimeZone(identifier: "UTC")!

    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A trip date as a Date at UTC midnight (for formatting only).
    static func date(_ day: String) -> Date? { parser.date(from: day) }

    static func dayString(_ date: Date) -> String { parser.string(from: date) }

    /// A day picked in the phone's own calendar (a DatePicker showing local dates) as a trip date.
    static func localDayString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.timeZone = utc
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    private static let weekdayShort = formatter("EEE")
    private static let weekdayLong = formatter("EEEE")
    private static let dayMonth = formatter("d MMM")
    private static let dayMonthLong = formatter("EEEE d MMMM")
    private static let dayMonthShort = formatter("EEE d MMM")
    private static let monthYearLong = formatter("MMMM yyyy")
    private static let dayMonthYear = formatter("d MMM yyyy")
    private static let weekdayDayMonthYear = formatter("EEE d MMM yyyy")

    /// "Sat 20 Mar"
    static func day(_ d: String) -> String { date(d).map(dayMonthShort.string(from:)) ?? d }
    /// "Saturday 20 March"
    static func dayLong(_ d: String) -> String { date(d).map(dayMonthLong.string(from:)) ?? d }
    /// "20 Mar"
    static func shortDate(_ d: String) -> String { date(d).map(dayMonth.string(from:)) ?? d }
    /// "20 Mar 2027"
    static func shortDateYear(_ d: String) -> String { date(d).map(dayMonthYear.string(from:)) ?? d }
    /// "20 MAR 2027", as stamped in a passport.
    static func stampDate(_ d: String) -> String {
        guard let n = Int(d.dropFirst(5).prefix(2)), (1...12).contains(n) else { return d }
        return "\(d.suffix(2)) \(["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"][n - 1]) \(d.prefix(4))"
    }
    /// "Sat 20 Mar 2027"
    static func dayLongYear(_ d: String) -> String { date(d).map(weekdayDayMonthYear.string(from:)) ?? d }
    /// "March 2027"
    static func monthYear(_ d: String) -> String { date(d).map(monthYearLong.string(from:)) ?? d }
    /// "Sat"
    static func weekday(_ d: String) -> String { date(d).map(weekdayShort.string(from:)) ?? "" }
    static func weekdayLong(_ d: String) -> String { date(d).map(weekdayLong.string(from:)) ?? "" }
    /// "20"
    static func dayNumber(_ d: String) -> String { d.count >= 10 ? String(Int(d.suffix(2)) ?? 0) : d }

    /// "20 Mar – 4 Apr 2027"
    static func range(_ start: String, _ end: String) -> String {
        guard let a = date(start), let b = date(end) else { return "\(start) – \(end)" }
        let f = DateIntervalFormatter()
        f.timeZone = utc
        f.dateTemplate = "d MMM yyyy"
        return f.string(from: a, to: b)
    }

    /// Minutes after midnight as a clock time: "13:05" or "1:05 PM".
    static func time(_ min: Int, twelveHour: Bool) -> String {
        let m = ((min % 1440) + 1440) % 1440
        let h = m / 60, mm = m % 60
        if !twelveHour { return String(format: "%02d:%02d", h, mm) }
        let h12 = h % 12 == 0 ? 12 : h % 12
        let suffix = h < 12 ? "AM" : "PM"
        return mm == 0 ? "\(h12) \(suffix)" : String(format: "%d:%02d %@", h12, mm, suffix)
    }

    /// "1h 30m", "45m", "2h"
    static func duration(_ min: Int) -> String {
        if min < 60 { return "\(min)m" }
        let h = min / 60, m = min % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// The trip's days, first to last.
    static func days(from start: String, to end: String) -> [String] {
        guard var d = date(start), let last = date(end), d <= last else { return [] }
        var out: [String] = []
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        while d <= last && out.count < 400 {
            out.append(dayString(d))
            d = cal.date(byAdding: .day, value: 1, to: d)!
        }
        return out
    }

    static func addDays(_ day: String, _ n: Int) -> String {
        guard let d = date(day) else { return day }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        return dayString(cal.date(byAdding: .day, value: n, to: d)!)
    }

    static func daysBetween(_ a: String, _ b: String) -> Int {
        guard let x = date(a), let y = date(b) else { return 0 }
        return Int((y.timeIntervalSince(x) / 86_400).rounded())
    }

    /// Today's date and the minutes since midnight in a time zone.
    static func now(in tz: String, at now: Date = Date()) -> (day: String, min: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz) ?? .current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        return (String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!), c.hour! * 60 + c.minute!)
    }

    /// "Tokyo" from "Asia/Tokyo".
    static func zoneCity(_ tz: String) -> String {
        (tz.split(separator: "/").last.map(String.init) ?? tz).replacingOccurrences(of: "_", with: " ")
    }
}

/// Where a trip stands today.
enum TripPhase: Equatable {
    case upcoming(days: Int)
    case now(day: Int, of: Int)
    case past(ago: Int)

    init(start: String, end: String, tz: String, now: Date = Date()) {
        let today = Fmt.now(in: tz, at: now).day
        if today < start {
            self = .upcoming(days: Fmt.daysBetween(today, start))
        } else if today <= end {
            self = .now(day: Fmt.daysBetween(start, today) + 1, of: Fmt.daysBetween(start, end) + 1)
        } else {
            self = .past(ago: Fmt.daysBetween(end, today))
        }
    }

    var label: String {
        switch self {
        case .upcoming(let d): d == 1 ? "Tomorrow" : d < 60 ? "In \(d) days" : "In \(Int((Double(d) / 30.4).rounded())) months"
        case .now(let d, let n): "Day \(d) of \(n)"
        case .past(let a): a <= 1 ? "Ended yesterday" : a < 60 ? "\(a) days ago" : "\(Int((Double(a) / 30.4).rounded())) months ago"
        }
    }
}
