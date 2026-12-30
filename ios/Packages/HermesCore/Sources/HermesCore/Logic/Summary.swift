import Foundation

// Port of tripSummary in server/admin.go: what a trip list shows for a trip (its people, how many
// plans, the cities in order, plans per day by kind), made from the trip itself, for trips that
// live on this device. It's yours, so it's never archived and you're its admin.

/// The trip list's summary of a trip, as the server's /api/me would give it.
public func summarize(_ s: TripState, slug: String) -> TripSummary {
    var plans = 0
    var unplanned = 0
    var kinds: [String: Int] = [:]
    var days: [String: [String: Int]] = [:] // date -> kind -> plans that day
    struct Stop {
        var day: String
        var start: Int
        var place: String
        var city: String
    }
    var stops: [Stop] = []
    // By id, so a tie in the route's order below always breaks the same way.
    for item in s.items.values.sorted(by: { $0.id < $1.id }) {
        plans += 1
        let k = item.kind.rawValue
        kinds[k, default: 0] += 1
        // As on the server, a plan with a date counts on that day (read() never leaves a day without a start).
        guard let day = nonEmpty(item.day) else {
            unplanned += 1
            continue
        }
        days[day, default: [:]][k, default: 0] += 1
        if item.kind != .transit && item.kind != .note {
            stops.append(Stop(day: day, start: item.startMin ?? 0, place: item.placeId ?? "", city: item.city ?? ""))
        }
    }

    // The route: cities in the order you visit them (a city needs two plans to count).
    let ordered = stops.enumerated().sorted { a, b in
        if a.element.day != b.element.day { return a.element.day < b.element.day }
        if a.element.start != b.element.start { return a.element.start < b.element.start }
        return a.offset < b.offset
    }.map(\.element)
    func cityOf(_ st: Stop) -> String { st.city.isEmpty ? s.places[st.place]?.city ?? "" : st.city }
    var seen: [String: Int] = [:]
    for st in ordered { seen[cityOf(st), default: 0] += 1 }
    var route: [String] = []
    for st in ordered {
        let c = cityOf(st)
        if c.isEmpty || seen[c, default: 0] < 2 || route.last == c { continue }
        route.append(c)
    }

    return TripSummary(
        slug: slug, name: s.trip.name, startDate: s.trip.startDate, endDate: s.trip.endDate, tz: s.trip.tz,
        archived: false, role: "admin", plans: plans, unplanned: unplanned, route: route,
        people: s.members.map { TripSummary.Person(name: $0.name, color: $0.color) },
        days: days, kinds: kinds
    )
}
