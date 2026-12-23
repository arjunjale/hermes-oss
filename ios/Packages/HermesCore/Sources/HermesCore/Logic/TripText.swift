import Foundation

// A trip as plain text, to send to a friend who just wants to see the plan: each day, then
// what happens when. It's for reading, so it leaves out everything else (ideas without a day,
// notes, costs, links, booking codes, travel times). TripFile writes the whole trip, as JSON.

//
// It has to read well as bare text, since that's all most messaging apps take: headings are in
// capitals, and every plan starts with a bullet, so one that wraps still looks like one plan.

public struct TripText: Hashable, Sendable {
    /// Some lines under a heading.
    public struct Part: Hashable, Sendable {
        public var heading: String
        public var lines: [String]
    }

    /// The trip and its dates, then each day.
    public var parts: [Part]

    /// All of it as bare text.
    public var plain: String {
        parts.map { ([$0.heading] + $0.lines).joined(separator: "\n") }.joined(separator: "\n\n") + "\n"
    }

    /// The itinerary, or nil when no day has anything on it yet. `range`, `day` and `time` write
    /// dates and clock times the way the reader's app shows them.
    public init?(_ state: TripState, range: (String, String) -> String,
                 day: (String) -> String, time: (Int) -> String) {
        let first = state.trip.startDate
        let days = tripDays(state.trip).compactMap { d -> Part? in
            let lines = Self.plans(state, d, time: time) + Self.stays(state, d, isFirst: d == first)
            guard !lines.isEmpty else { return nil }
            let city = Self.oneLine(cityFor(state, day: d))
            return Part(heading: (city.isEmpty ? day(d) : "\(day(d)) · \(city)").localizedUppercase, lines: lines.map { "• " + $0 })
        }
        guard !days.isEmpty else { return nil }
        parts = [Part(heading: Self.oneLine(state.trip.name).localizedUppercase, lines: [range(first, state.trip.endDate)])] + days
    }

    // MARK: - A day

    private static func plans(_ state: TripState, _ day: String, time: (Int) -> String) -> [String] {
        let items = scheduledOn(state, day: day)
        // People landing together on separate bookings are one line, as on the calendar.
        let landings = mergeLandings(state, items)
        return items.filter { !landings.hidden.contains($0.id) }.map { item in
            "\(time(ticketTime(state, item) ?? item.startMin ?? 0))  \(landings.labels[item.id].flatMap { landing(state, item, $0) } ?? plan(state, item))"
        }
    }

    /// When a flight or train leaves or lands on the clock there, as its ticket says. Its plan can
    /// sit at another time, on a day the calendar shows in the other end's time zone.
    private static func ticketTime(_ state: TripState, _ item: Item) -> Int? {
        guard let role = item.role, let b = item.bookingId.flatMap({ state.bookings[$0] }) else { return nil }
        let (day, clock) = role == .lands ? (b.endDate, b.endTime) : (b.startDate, b.startTime)
        return day == item.day ? clock.flatMap(parseTime) : nil
    }

    /// Hotels, on the night you arrive, unless a plan that day is the check-in.
    private static func stays(_ state: TripState, _ day: String, isFirst: Bool) -> [String] {
        hotelsFor(state, night: day)
            .filter { $0.startDate == day || isFirst }
            .filter { h in
                !state.items.values.contains {
                    $0.day == day && $0.kind == .stay
                        && ($0.bookingId == h.id || (h.placeId?.isEmpty == false && $0.placeId == h.placeId))
                }
            }
            .map { h in
                let nights = daysBetween(day, h.endDate)
                return who(state, h.travelers, besides: h.title)
                    + "Stay at \(oneLine(h.title)), \(nights) night\(nights == 1 ? "" : "s")"
            }
    }

    // MARK: - A line

    /// "Leo & Priya: Dinner (Dotonbori)"
    private static func plan(_ state: TripState, _ item: Item) -> String {
        let title = oneLine(item.title)
        let place = item.placeId.flatMap { state.places[$0] }.flatMap { news(in: $0, title: title) }
        return who(state, travelersOf(state, item), besides: title) + title + (place.map { " (\($0))" } ?? "")
    }

    /// "Priya lands at Haneda"; nil when it's everyone on one booking, whose title says it.
    private static func landing(_ state: TripState, _ item: Item, _ l: Landing) -> String? {
        let ids = travelersOf(state, item)
        guard !isEveryone(state, ids), state.members.contains(where: { ids.contains($0.id) }) else { return nil }
        if l.who == "Everyone" { return "\(l.train ? "Arrive" : "Land") at \(l.where)" }
        return "\(l.who) \(l.verb) \(l.where)"
    }

    /// "Leo & Priya: " when it's only some of the group, and the title doesn't name them.
    private static func who(_ state: TripState, _ ids: [String], besides title: String) -> String {
        let some = state.members.filter { ids.contains($0.id) }
        guard !some.isEmpty, some.count < state.members.count else { return "" }
        let said = words(title)
        if some.allSatisfy({ said.isSuperset(of: words(String($0.name.prefix { $0 != " " }))) }) { return "" }
        return namesOf(state, ids).who + ": "
    }

    /// The place's name, if it tells you more than the title: "Omoide Yokocho" for a yakitori
    /// crawl, nothing for the Ghibli Museum at the Ghibli Museum.
    private static func news(in place: Place, title: String) -> String? {
        // "Lisbon Airport (LIS)" reads better in brackets without its own.
        let name = oneLine(place.name.replacing(/\s*\([A-Z]{3}\)/, with: ""))
        guard !name.isEmpty else { return nil }
        if fold(title).contains(fold(name)) { return nil }
        let said = words(title), parts = words(name)
        let known = said.union(words(place.city)).union(words(place.area ?? "")).union(plain)
        return parts.isDisjoint(with: said) || !parts.isSubset(of: known) ? name : nil
    }

    /// Words in a place's name that don't tell a friend anything new.
    private static let plain: Set<String> = ["the", "of", "and", "at", "airport", "station", "hotel"]

    private static func words(_ s: String) -> Set<String> {
        Set(fold(s).split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
