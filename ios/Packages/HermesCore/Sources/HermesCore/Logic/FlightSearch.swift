import Foundation

// Finds flights by words: "from EWR last year in business", "via Oslo", "longest flight this year".
// Words it doesn't know have to appear in the flight somewhere.

public struct FlightQuery: Hashable, Sendable {
    public enum Pick: Hashable, Sendable { case longest, shortest, first, last }
    public var from: Set<String>?
    public var to: Set<String>?
    /// Either end.
    public var via: [Set<String>] = []
    public var after: String?
    public var before: String?
    public var month: Int?
    public var cabin: Cabin?
    public var reason: FlightReason?
    public var place: SeatPlace?
    public var international: Bool?
    public var overnight = false
    public var pick: Pick?
    public var words: [String] = []
}

private let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
private let small: Set<String> = ["flight", "flights", "the", "a", "an", "my", "in", "on", "with", "and", "of", "seat", "seats", "class", "all", "trip", "trips", "by", "at", "i", "took", "flown", "flew", "show", "me", "during", "was", "were", "for"]

/// Airports for a place someone names: a code, a city, or a country.
private func airports(called name: String) -> Set<String> {
    if name.count == 3, let a = airport(code: name) { return [a.code] }
    let city = airports(city: name)
    if !city.isEmpty { return Set(city.map(\.code)) }
    let other = ["usa": "US", "us": "US", "america": "US", "uk": "GB", "england": "GB", "britain": "GB", "korea": "KR", "uae": "AE", "turkey": "TR", "czech republic": "CZ", "holland": "NL"][name]
    if let code = other ?? countryCodes[name] { return Set(airports.filter { $0.country == code }.map(\.code)) }
    let named = findAirports(name, limit: 6).filter { "\($0.city) \($0.name)".lowercased().hasPrefix(name) || $0.name.lowercased().hasPrefix(name) }
    return name.count >= 4 ? Set(named.map(\.code)) : []
}

private let countryCodes: [String: String] = {
    let en = Locale(identifier: "en")
    return Dictionary(Set(airports.map(\.country)).compactMap { c in en.localizedString(forRegionCode: c).map { ($0.lowercased(), c) } }, uniquingKeysWith: { a, _ in a })
}()

public func readQuery(_ text: String, today: String) -> FlightQuery {
    var q = FlightQuery()
    var w = text.lowercased().split(whereSeparator: { $0.isWhitespace || ",→".contains($0) }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "?.!\"'")) }.filter { !$0.isEmpty }
    let year = Int(today.prefix(4)) ?? 2000
    func years(_ a: Int, _ b: Int) { q.after = "\(a)-01-01"; q.before = "\(b)-12-31" }
    /// The longest run of words from here that names somewhere.
    func place(at i: Int) -> (Set<String>, Int)? {
        for n in stride(from: min(3, w.count - i), to: 0, by: -1) {
            let hit = airports(called: w[i..<(i + n)].joined(separator: " "))
            if !hit.isEmpty { return (hit, n) }
        }
        return nil
    }
    while !w.isEmpty {
        let t = w[0], next = w.count > 1 ? w[1] : ""
        var used = 1
        if t == "this", next == "year" { years(year, year); used = 2 } else if t == "last", next == "year" { years(year - 1, year - 1); used = 2 } else if ["since", "after"].contains(t), let y = Int(next), (1950...2100).contains(y) {
            q.after = "\(t == "since" ? y : y + 1)-01-01"; used = 2
        } else if t == "before", let y = Int(next), (1950...2100).contains(y) { q.before = "\(y - 1)-12-31"; used = 2 } else if let y = Int(t), (1950...2100).contains(y) { years(y, y) } else if ["longest", "farthest", "furthest"].contains(t) { q.pick = .longest } else if t == "shortest" { q.pick = .shortest } else if t == "first", next != "class" { q.pick = .first } else if ["last", "latest"].contains(t) { q.pick = .last } else if t == "from", let (p, n) = place(at: 1) { q.from = p; used = n + 1 } else if t == "to", let (p, n) = place(at: 1) { q.to = p; used = n + 1 } else if ["via", "through"].contains(t), let (p, n) = place(at: 1) { q.via.append(p); used = n + 1 } else if t == "premium" { q.cabin = .premium; used = next == "economy" ? 2 : 1 } else if t == "business" { q.cabin = .business; used = next == "class" ? 2 : 1 } else if t == "first", next == "class" { q.cabin = .first; used = 2 } else if t == "economy" || t == "coach" { q.cabin = .economy } else if t == "work" { q.reason = .business } else if t == "leisure" { q.reason = .leisure } else if let p = SeatPlace(rawValue: t) { q.place = p } else if t == "international" { q.international = true } else if t == "domestic" { q.international = false } else if ["red-eye", "redeye", "overnight"].contains(t) { q.overnight = true } else if let m = monthNames.firstIndex(where: { $0 == t || t.count == 3 && $0.hasPrefix(t) }), t != "may" || !next.isEmpty || w.count == 1 { q.month = m + 1 } else if small.contains(t) {} else if let (p, n) = place(at: 0), !(n == 1 && t.count == 3 && airlineCode(t.uppercased()) != nil && airport(code: t) == nil) {
            q.via.append(p); used = n
        } else { q.words.append(t) }
        w.removeFirst(min(used, w.count))
    }
    return q
}

extension FlightLog {
    /// Newest first, or the one that was asked for.
    public func search(_ text: String, now: Date = Date()) -> [LoggedFlight] {
        let q = readQuery(text, today: today(now: now))
        var out = inOrder.filter { f in
            if let a = q.from, !a.contains(f.from) { return false }
            if let b = q.to, !b.contains(f.to) { return false }
            if q.via.contains(where: { !$0.contains(f.from) && !$0.contains(f.to) }) { return false }
            if let d = q.after, f.date < d { return false }
            if let d = q.before, f.date > d { return false }
            if let m = q.month, f.date.dropFirst(5).prefix(2) != pad2(m) { return false }
            if let c = q.cabin, f.cabin != c { return false }
            if let r = q.reason, f.reason != r { return false }
            if let p = q.place, seatPlace(f.seat) != p { return false }
            if let i = q.international, (airport(f.from)?.country != airport(f.to)?.country) != i { return false }
            if q.overnight, !(f.depMin.map { $0 >= 19 * 60 || $0 < 180 } ?? false) { return false }
            if q.words.isEmpty { return true }
            let all = [f.number, f.number.replacingOccurrences(of: " ", with: ""), f.airlineName, f.aircraft, f.tail, f.seat, f.code, f.note, f.from, f.to,
                       airport(f.from)?.fullName ?? "", airport(f.to)?.fullName ?? ""].joined(separator: " ").lowercased().folding(options: .diacriticInsensitive, locale: nil)
            return q.words.allSatisfy { all.contains($0.folding(options: .diacriticInsensitive, locale: nil)) }
        }
        switch q.pick {
        case .longest: out = Array(out.sorted { km($0) > km($1) }.prefix(1))
        case .shortest: out = Array(out.sorted { km($0) < km($1) }.prefix(1))
        case .first: out = Array(out.prefix(1))
        case .last: out = Array(out.filter { flown($0, now: now) }.suffix(1))
        case nil: out.reverse()
        }
        return out
    }
}
