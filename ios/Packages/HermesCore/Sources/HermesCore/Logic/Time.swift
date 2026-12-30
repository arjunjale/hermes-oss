import Foundation

// Mirrors design/src/time.ts. Dates are "YYYY-MM-DD" strings and times are minutes after
// midnight, as in the web app. The TS module keeps the board hours (setDayHours), the clock
// (setClock) and the week start (setWeekStart) in module-level variables; here each is an
// explicit parameter with a default instead.
//
// Calendar dates use the proleptic Gregorian calendar with plain integer arithmetic, the same
// calendar JavaScript's Date uses (Foundation's .gregorian calendar switches to Julian before
// 1582, which would differ for absurd dates).

/// Drag and resize snap, in minutes (SNAP).
public let snapStep = 15
/// Hour height options in rem, index = zoom level (ZOOMS).
public let zooms: [Double] = [2.25, 3.25, 3.9]
/// Month view shows this many weeks per page (WEEKS_PER_PAGE).
public let weeksPerPage = 4
/// The board's default first minute (DAY_START before any trip settings apply).
public let defaultDayStart = 6 * 60
/// The board's default last minute (DAY_END).
public let defaultDayEnd = 24 * 60

/// The board's hours (START_HOUR/END_HOUR, DAY_START/DAY_END): pass it where the TS reads the
/// module-level values. See `boardHours(_:)` for the hours a trip's board shows.
public struct DayHours: Hashable, Sendable {
    public var startHour: Int
    public var endHour: Int
    /// First minute on the board (DAY_START).
    public var start: Int { startHour * 60 }
    /// Last minute on the board (DAY_END).
    public var end: Int { endHour * 60 }

    public static let standard = DayHours(startHour: 6, endHour: 24)

    /// Like setDayHours: hours that don't end after they start are ignored (standard hours).
    public init(startHour: Int, endHour: Int) {
        if endHour > startHour {
            self.startHour = startHour
            self.endHour = endHour
        } else {
            self.startHour = 6
            self.endHour = 24
        }
    }
}

public func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { Swift.min(hi, Swift.max(lo, v)) }

public func snap(_ min: Int) -> Int { Int(jsRound(Double(min) / Double(snapStep))) * snapStep }

public func addDays(_ d: String, _ n: Int) -> String {
    guard let day = epochDay(d) else { return d } // TS throws on an invalid date
    return isoDate(day + n)
}

public func tripDays(_ trip: Trip) -> [String] {
    guard epochDay(trip.startDate) != nil, epochDay(trip.endDate) != nil else { return [] }
    var out: [String] = []
    var d = trip.startDate
    while d <= trip.endDate {
        out.append(d)
        let next = addDays(d, 1)
        if next <= d { break }
        d = next
    }
    return out
}

/// A date for people to read (en-GB style): "Sat", "20 Mar", "Saturday 20 March".
public struct DayLabel: Hashable, Sendable {
    public var weekday: String
    public var date: String
    public var long: String

    public init(weekday: String, date: String, long: String) {
        self.weekday = weekday; self.date = date; self.long = long
    }
}

public func fmtDay(_ d: String) -> DayLabel {
    guard let day = epochDay(d) else { return DayLabel(weekday: "", date: d, long: d) }
    let c = civilFromDays(day)
    let wd = weekdayOf(day)
    return DayLabel(
        weekday: weekdayShort[wd],
        date: "\(c.d) \(monthShort[c.m - 1])",
        long: "\(weekdayLong[wd]) \(c.d) \(monthLong[c.m - 1])"
    )
}

/// A time for people to read, in their preferred clock (12-hour unless told otherwise).
public func fmtTime(_ min: Int, twelveHour: Bool = true) -> String {
    if !twelveHour { return hhmm(min) }
    let h = floorDiv(min, 60) % 24
    let m = min % 60
    let h12 = h % 12 == 0 ? 12 : h % 12
    return "\(h12):\(pad2(m)) \(h < 12 ? "am" : "pm")"
}

/// A time as stored (bookings, inputs): always 24-hour HH:MM.
public func hhmm(_ min: Int) -> String {
    "\(pad2(floorDiv(min, 60) % 24)):\(pad2(min % 60))"
}

public func fmtDur(_ min: Int) -> String {
    let h = floorDiv(min, 60)
    let m = min % 60
    if h == 0 { return "\(m)m" }
    return m != 0 ? "\(h)h \(m)m" : "\(h)h"
}

/// Minutes after midnight of "HH:MM"; nil when it isn't one (the TS gives NaN).
public func parseTime(_ t: String) -> Int? {
    let parts = t.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count >= 2, let h = jsNumber(parts[0]), let m = jsNumber(parts[1]) else { return nil }
    let v = h * 60 + m
    guard v.isFinite, abs(v) < 1e12 else { return nil }
    return Int(v)
}

/// First day of the week containing d. Weeks start Sunday (0) unless told Monday (1).
public func weekStart(_ d: String, startsOn: Int = 0) -> String {
    guard let day = epochDay(d) else { return d }
    let dow = ((weekdayOf(day) - startsOn) % 7 + 7) % 7
    return isoDate(day - dow)
}

/// First days of every week that contains at least one trip day. Weeks with no trip days never appear.
public func tripWeeks(_ trip: Trip, startsOn: Int = 0) -> [String] {
    guard epochDay(trip.startDate) != nil, epochDay(trip.endDate) != nil else { return [] }
    var out: [String] = []
    var w = weekStart(trip.startDate, startsOn: startsOn)
    while w <= trip.endDate {
        out.append(w)
        let next = addDays(w, 7)
        if next <= w { break }
        w = next
    }
    return out
}

/// Today in a time zone (the device's by default), YYYY-MM-DD.
public func today(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    let ms = Int((now.timeIntervalSince1970 * 1000).rounded(.down))
    let local = ms + timeZone.secondsFromGMT(for: now) * 1000
    return isoDate(floorDiv(local, 86_400_000))
}

public func monthOf(_ d: String) -> String { String(d.prefix(7)) }

public func addMonths(_ month: String, _ n: Int) -> String {
    let parts = month.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count >= 2, let y = jsInt(parts[0]), let m = jsInt(parts[1]) else { return month }
    let t = y * 12 + (m - 1) + n
    return "\(floorDiv(t, 12))-\(pad2(t % 12 + 1))"
}

/// First days of the weeks that cover a month (YYYY-MM).
public func monthWeeks(_ month: String, startsOn: Int = 0) -> [String] {
    guard epochDay("\(month)-01") != nil else { return [] }
    var out: [String] = []
    let next = "\(addMonths(month, 1))-01"
    var w = weekStart("\(month)-01", startsOn: startsOn)
    while w < next {
        out.append(w)
        let n = addDays(w, 7)
        if n <= w { break }
        w = n
    }
    return out
}

public enum MonthStyle: Sendable {
    case long, short
}

/// "March 2027" (or "Mar 2027"), en-GB style.
public func fmtMonth(_ month: String, style: MonthStyle = .long) -> String {
    guard let day = epochDay("\(month)-01") else { return month }
    let c = civilFromDays(day)
    let name = style == .long ? monthLong[c.m - 1] : monthShort[c.m - 1]
    return "\(name) \(c.y)"
}

public func inTrip(_ trip: Trip, _ d: String) -> Bool { d >= trip.startDate && d <= trip.endDate }

// MARK: - Names (en-GB, as the web app's Intl calls print them)

private let weekdayShort = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
private let weekdayLong = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
private let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sept", "Oct", "Nov", "Dec"]
private let monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                         "October", "November", "December"]

// MARK: - JavaScript semantics shared by the Logic files

/// Math.floor(a / b) for integers.
@inline(__always) func floorDiv(_ a: Int, _ b: Int) -> Int {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
}

/// Math.round(a / b) for integers (halves round up).
@inline(__always) func roundDiv(_ a: Int, _ b: Int) -> Int { floorDiv(a + b / 2, b) }

/// Math.round: halves round toward +infinity.
func jsRound(_ x: Double) -> Double {
    let f = x.rounded(.down)
    return x - f >= 0.5 ? f + 1 : f
}

/// String(n).padStart(2, '0').
func pad2(_ n: Int) -> String {
    let s = String(n)
    return s.count < 2 ? "0" + s : s
}

/// A JS-falsy string (nil or empty) as nil.
@inline(__always) func nonEmpty(_ s: String?) -> String? {
    guard let s, !s.isEmpty else { return nil }
    return s
}

/// Number(s) for the strings dates and times are made of: trimmed, "" is 0, nil for NaN.
func jsNumber(_ s: Substring) -> Double? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return 0 }
    guard let v = Double(t), v.isFinite else { return nil }
    return v
}

/// jsNumber truncated to an integer (Date.UTC's ToIntegerOrInfinity), within a sane range.
func jsInt(_ s: Substring) -> Int? {
    guard let v = jsNumber(s), abs(v) < 1e9 else { return nil }
    return Int(v)
}

// MARK: - Civil dates (proleptic Gregorian, like JS Date)

/// Days since 1970-01-01 of a year, month (1-12) and day (1-31).
func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int {
    let y = month <= 2 ? year - 1 : year
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let mp = (month + 9) % 12
    let doy = (153 * mp + 2) / 5 + day - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146_097 + doe - 719_468
}

func civilFromDays(_ days: Int) -> (y: Int, m: Int, d: Int) {
    let z = days + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let doe = z - era * 146_097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp < 10 ? mp + 3 : mp - 9
    return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
}

/// MakeDay(y, m0, d) as Date.UTC computes it: month (0-based) and day may overflow.
func makeDay(_ y: Int, _ m0: Int, _ d: Int) -> Int {
    let ym = y + floorDiv(m0, 12)
    let mn = m0 - floorDiv(m0, 12) * 12
    return daysFromCivil(ym, mn + 1, 1) + d - 1
}

/// Days since the epoch of a "YYYY-MM-DD" date, read the way `new Date(d + "T00:00:00Z")`
/// reads it (strict format; a day past the month's end rolls over, as V8 does). nil if invalid.
func epochDay(_ d: String) -> Int? {
    let u = Array(d.utf8)
    guard u.count == 10, u[4] == 45, u[7] == 45 else { return nil }
    func num(_ r: Range<Int>) -> Int? {
        var v = 0
        for i in r {
            let c = u[i]
            guard c >= 48, c <= 57 else { return nil }
            v = v * 10 + Int(c - 48)
        }
        return v
    }
    guard let y = num(0..<4), let m = num(5..<7), let day = num(8..<10),
          (1...12).contains(m), (1...31).contains(day) else { return nil }
    return makeDay(y, m - 1, day)
}

/// "YYYY-MM-DD" of a day since the epoch.
func isoDate(_ days: Int) -> String {
    let c = civilFromDays(days)
    let y = String(c.y)
    let year = c.y >= 0 && y.count < 4 ? String(repeating: "0", count: 4 - y.count) + y : y
    return "\(year)-\(pad2(c.m))-\(pad2(c.d))"
}

/// 0 = Sunday for a day since the epoch (1970-01-01 was a Thursday).
@inline(__always) func weekdayOf(_ days: Int) -> Int { ((days + 4) % 7 + 7) % 7 }
