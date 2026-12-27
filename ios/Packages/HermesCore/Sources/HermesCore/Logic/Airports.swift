import Foundation

// Airports, with where each is and the time zone it keeps, so a flight can be typed in and drawn
// with no connection. Anything else comes from a map search, or is typed with its zone.

public struct Airport: Codable, Hashable, Sendable, Identifiable {
    /// "HND"
    public var code: String
    /// "Tokyo"
    public var city: String
    /// "Haneda"; empty when the city has the one airport people mean.
    public var name: String
    public var tz: String
    /// "JP" (ISO 3166)
    public var country: String
    public var lat: Double
    public var lon: Double
    public var id: String { code }

    public init(code: String, city: String, name: String = "", tz: String, country: String, lat: Double, lon: Double) {
        self.code = code; self.city = city; self.name = name; self.tz = tz; self.country = country; self.lat = lat; self.lon = lon
    }

    /// "Tokyo Haneda", or "Kauai" when the city's name is enough.
    public var fullName: String { name.isEmpty ? city : "\(city) \(name)" }

    /// "Tokyo Haneda (HND)". `shortName` reads the code back out of it.
    public var label: String { "\(fullName) (\(code))" }
}

private func read(_ table: String) -> [Airport] {
    var out: [Airport] = []
    var tz = "", country = ""
    for line in table.split(separator: "\n") {
        if line.hasPrefix("# ") {
            let head = line.dropFirst(2).split(separator: " ")
            tz = String(head[0]); country = String(head[1])
            continue
        }
        for entry in line.split(separator: ";") {
            let f = entry.split(separator: " ", maxSplits: 3)
            let names = f[3].split(separator: "|").map(String.init)
            out.append(Airport(code: String(f[0]), city: names[0], name: names.count > 1 ? names[1] : "", tz: tz,
                               country: country, lat: Double(f[1]) ?? 0, lon: Double(f[2]) ?? 0))
        }
    }
    return out
}

/// The airports people mean when they say a city's name.
let bigAirports: [Airport] = read(mainAirports)

/// Every airport the app knows, the ones people fly to most first.
public let airports: [Airport] = bigAirports + read(moreAirports)

private let byCode = Dictionary(airports.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })

public func airport(code: String) -> Airport? { byCode[code.uppercased()] }

private func fold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        .replacingOccurrences(of: "’", with: "'")
}

/// Names as they're compared, worked out once: there are nearly two thousand.
private struct Known: Sendable {
    var airport: Airport
    var city: String
    var name: String
    var words: [String]
}

private let known: [Known] = airports.map { a in
    let city = fold(a.city), name = fold(a.name)
    return Known(airport: a, city: city, name: name, words: "\(city) \(name) \(fold(a.code))".split(whereSeparator: { " ,|".contains($0) }).map(String.init))
}

private let byName: [String: [Airport]] = {
    var out: [String: [Airport]] = [:]
    for k in known {
        for n in k.name.isEmpty ? [k.city] : [k.name, "\(k.city) \(k.name)"] { out[n, default: []].append(k.airport) }
    }
    return out
}()

private let byCity: [String: [Airport]] = Dictionary(grouping: known, by: \.city).mapValues { $0.map(\.airport) }

/// Airports for what's been typed so far: a code, a city or an airport's own name. Best first.
public func findAirports(_ text: String, limit: Int = 5) -> [Airport] {
    let q = fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
    guard q.count >= 2 else { return [] }
    let typed = q.split(whereSeparator: { " ,()".contains($0) }).filter { $0 != "airport" && $0 != "international" }
    func rank(_ k: Known) -> Int? {
        if k.words.last == q { return 0 }
        if k.city.hasPrefix(q) || !k.name.isEmpty && k.name.hasPrefix(q) { return 1 }
        // "new york jfk", "london heathrow", "paris cdg"
        guard !typed.isEmpty, typed.allSatisfy({ t in k.words.contains { $0.hasPrefix(t) } }) else { return nil }
        return 2
    }
    return known.enumerated()
        .compactMap { i, k in rank(k).map { (rank: $0, i: i, a: k.airport) } }
        .sorted { ($0.rank, $0.i) < ($1.rank, $1.i) }
        .prefix(limit).map(\.a)
}

/// The airport a name means, if it can only mean one: "Tokyo Haneda (HND)", "HND", "Haneda Airport".
public func airport(named text: String) -> Airport? {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let m = s.firstMatch(of: /\(([A-Z]{3})\)/) { return byCode[String(m.1)] }
    if s.count == 3, let a = byCode[s.uppercased()] { return a }
    let q = fold(shortName(s))
    guard !q.isEmpty, let hits = byName[q], hits.count == 1 else { return nil }
    return hits[0]
}

/// A city's airports, the main one first: "Tokyo" is Haneda, then Narita.
public func airports(city: String) -> [Airport] { byCity[fold(city.trimmingCharacters(in: .whitespacesAndNewlines))] ?? [] }

/// The town to show for a map's address: "Tokyo" for a hotel in Minato, "London" for one in Hackney.
/// `city` is the map's own ("Hackney, London"), `region` the state or prefecture.
public func town(city: String, region: String) -> String {
    // These regions are one city, and the map gives its wards.
    let cities = ["Tokyo": "Tokyo", "Bangkok": "Bangkok", "Ha Noi": "Hanoi", "Hanoi": "Hanoi", "Ho Chi Minh": "Ho Chi Minh City",
                  "Ho Chi Minh City": "Ho Chi Minh City", "Shanghai": "Shanghai", "Beijing": "Beijing", "Seoul": "Seoul", "Busan": "Busan",
                  "Delhi": "Delhi", "Dubai": "Dubai", "Singapore": "Singapore", "Kuala Lumpur": "Kuala Lumpur", "Jakarta": "Jakarta"]
    if let whole = cities[region] { return whole }
    if city.hasPrefix("Kabupaten") { return region }
    let parts = city.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return parts.first { $0 == region } ?? parts.first { !airports(city: $0).isEmpty } ?? parts.first ?? region
}
