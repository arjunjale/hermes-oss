import Foundation
import Synchronization

// Mirrors design/src/zones.ts: wall-clock time in a zone <-> an instant. Plans sit on the board
// in their day's zone; flights and trains keep their own local times (depart in Los Angeles,
// arrive in London) and are converted for the board. Instants are Int milliseconds since the
// epoch, like the TS numbers. Offsets come from Foundation's TimeZone (the same tz database Intl
// uses), DST included.
//
// The TS throws on an unknown zone (Intl rejects it); here an unknown zone counts as UTC, and
// `zonedToMs` returns nil for a date it can't read (the TS gives NaN).

/// A wall-clock date and minutes after midnight in some zone.
public struct ZonedTime: Hashable, Sendable {
    public var date: String
    public var min: Int

    public init(date: String, min: Int) {
        self.date = date; self.min = min
    }
}

/// Minutes the zone is ahead of UTC at that instant.
public func offsetMin(_ ms: Int, _ tz: String) -> Int { offsetMin(ms, zoneOrUTC(tz)) }

/// The instant of a wall-clock date and time (minutes after midnight) in a zone.
public func zonedToMs(_ date: String, _ min: Int, _ tz: String) -> Int? {
    let p = date.split(separator: "-", omittingEmptySubsequences: false)
    guard p.count >= 3, let y = jsInt(p[0]), let m = jsInt(p[1]), let d = jsInt(p[2]),
          abs(min) < 1_000_000_000 else { return nil }
    let wall = makeDay(y, m - 1, d) * 86_400_000 + min * 60_000
    guard abs(wall) <= 8_640_000_000_000_000 else { return nil }
    let zone = zoneOrUTC(tz)
    var ms = wall - offsetMin(wall, zone) * 60_000
    ms = wall - offsetMin(ms, zone) * 60_000 // second pass settles DST edges
    return ms
}

/// The wall-clock date and minutes after midnight of an instant in a zone.
public func msToZoned(_ ms: Int, _ tz: String) -> ZonedTime {
    let local = ms + offsetSeconds(ms, zoneOrUTC(tz)) * 1000
    let day = floorDiv(local, 86_400_000)
    return ZonedTime(date: isoDate(day), min: floorDiv(local - day * 86_400_000, 60_000))
}

/// Move a wall-clock time from one zone to another.
public func convert(_ date: String, _ min: Int, from: String, to: String) -> ZonedTime {
    if from == to { return ZonedTime(date: date, min: min) }
    guard let ms = zonedToMs(date, min, from) else { return ZonedTime(date: date, min: min) }
    return msToZoned(ms, to)
}

/// "PST", "GMT", "CET", "JST": the zone's letter name on that date (else "GMT+9").
public func zoneAbbr(_ tz: String, date: String? = nil, now: Date = Date()) -> String {
    // Intl calls UTC "UTC"; Foundation says "GMT".
    if tz == "UTC" || tz == "Etc/UTC" { return "UTC" }
    guard let zone = timeZone(tz) else { return tz }
    let at = date.flatMap { zonedToMs($0, 12 * 60, tz) }.map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? now
    var fallback = ""
    for loc in abbrLocales {
        let style = Date.FormatStyle(timeZone: zone).timeZone(.specificName(.short)).locale(loc)
        let n = at.formatted(style)
        if isLetterAbbr(n) { return n == "UTC" ? "GMT" : n }
        if fallback.isEmpty { fallback = n }
    }
    if let a = abbr[tz] { return a }
    let f = fallback.isEmpty ? tz : fallback
    return f == "GMT+0" ? "GMT" : f
}

/// "Los Angeles" from "America/Los_Angeles".
public func zoneCity(_ tz: String) -> String {
    let last = tz.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? tz
    return last.replacingOccurrences(of: "_", with: " ")
}

public func validZone(_ tz: String) -> Bool { timeZone(tz) != nil }

/// Every zone the system knows (ALL_ZONES; trips.ts allZones()).
public func allZones() -> [String] { TimeZone.knownTimeZoneIdentifiers }

/// This device's zone, e.g. America/Los_Angeles (HOME_ZONE; trips.ts localZone()).
public func localZone() -> String { TimeZone.current.identifier }

// MARK: - Zone lookup

private let zoneCache = Mutex<[String: TimeZone?]>([:])
private let knownZonesByLowercase: [String: String] = {
    var out: [String: String] = [:]
    for id in TimeZone.knownTimeZoneIdentifiers where out[id.lowercased()] == nil { out[id.lowercased()] = id }
    return out
}()

/// The Foundation zone for an IANA name (any case, as Intl accepts), nil when unknown.
func timeZone(_ tz: String) -> TimeZone? {
    if let hit = zoneCache.withLock({ $0[tz] }) { return hit }
    var zone = TimeZone(identifier: tz)
    if zone == nil, !tz.isEmpty, let id = knownZonesByLowercase[tz.lowercased()] { zone = TimeZone(identifier: id) }
    zoneCache.withLock { $0[tz] = zone }
    return zone
}

@inline(__always) func zoneOrUTC(_ tz: String) -> TimeZone { timeZone(tz) ?? .gmt }

@inline(__always) private func offsetSeconds(_ ms: Int, _ zone: TimeZone) -> Int {
    zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ms) / 1000))
}

private func offsetMin(_ ms: Int, _ zone: TimeZone) -> Int {
    floorDiv(ms + offsetSeconds(ms, zone) * 1000, 60_000) - floorDiv(ms, 60_000)
}

private func isLetterAbbr(_ s: String) -> Bool {
    (2...5).contains(s.utf8.count) && s.utf8.allSatisfy { $0 >= 65 && $0 <= 90 }
}

/// Letter abbreviations for zones no built-in locale names (the system only offers "GMT+9").
private let abbr: [String: String] = [
    "Asia/Tokyo": "JST", "Asia/Seoul": "KST", "Asia/Shanghai": "CST", "Asia/Hong_Kong": "HKT", "Asia/Taipei": "CST",
    "Asia/Singapore": "SGT", "Asia/Bangkok": "ICT", "Asia/Ho_Chi_Minh": "ICT", "Asia/Jakarta": "WIB", "Asia/Manila": "PHT",
    "Asia/Kuala_Lumpur": "MYT", "Asia/Dubai": "GST", "Asia/Qatar": "AST", "Asia/Riyadh": "AST", "Europe/Istanbul": "TRT",
    "Europe/Moscow": "MSK", "Asia/Kathmandu": "NPT", "Asia/Karachi": "PKT", "Asia/Dhaka": "BST", "Pacific/Auckland": "NZST",
    "America/Mexico_City": "CST", "America/Sao_Paulo": "BRT", "America/Argentina/Buenos_Aires": "ART", "America/Bogota": "COT",
    "America/Lima": "PET", "Africa/Johannesburg": "SAST", "Africa/Cairo": "EET", "Africa/Nairobi": "EAT", "Atlantic/Reykjavik": "GMT",
]

private let abbrLocales: [Locale] = ["en_US", "en_GB", "en_AU", "en_IN", "en_NZ", "en_ZA"].map { Locale(identifier: $0) }
