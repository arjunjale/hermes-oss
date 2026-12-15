import Foundation
import Synchronization

// Mirrors design/src/journey.ts (D29). Flights and trains, possibly with connections: each leg has
// its own ends (place, local date, time and time zone). The whole journey shows on the board once,
// in trip time. Functions that place a journey on the board take the `viewer` whose day zones
// count (see DayZones.swift).

/// A place picked from Google's suggestions, as the server returns it.
public struct Picked: Codable, Hashable, Sendable {
    public var gid: String
    public var name: String
    public var address: String
    public var lat: Double
    public var lng: Double
    public var city: String
    public var area: String
    public var kind: Kind
    public var durationMin: Int
    public var link: String
    public var hours: WeekHours?
    public var tz: String?

    public init(gid: String, name: String, address: String = "", lat: Double, lng: Double, city: String = "",
                area: String = "", kind: Kind = .sights, durationMin: Int = 60, link: String = "",
                hours: WeekHours? = nil, tz: String? = nil) {
        self.gid = gid; self.name = name; self.address = address; self.lat = lat; self.lng = lng; self.city = city
        self.area = area; self.kind = kind; self.durationMin = durationMin; self.link = link; self.hours = hours
        self.tz = tz
    }
}

extension Picked {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gid = c.value(.gid, "")
        name = c.value(.name, "")
        address = c.value(.address, "")
        lat = c.value(.lat, 0)
        lng = c.value(.lng, 0)
        city = c.value(.city, "")
        area = c.value(.area, "")
        kind = c.value(.kind, .sights)
        durationMin = c.value(.durationMin, 60)
        link = c.value(.link, "")
        hours = c.optional(.hours)
        tz = c.optional(.tz)
    }
}

/// One end of a leg: where, its time zone, and the local date and time there.
public struct End: Hashable, Sendable {
    public var name: String
    public var tz: String
    public var place: Picked?
    public var date: String
    public var min: Int?

    public init(name: String, tz: String, place: Picked? = nil, date: String, min: Int?) {
        self.name = name; self.tz = tz; self.place = place; self.date = date; self.min = min
    }
}

/// One flight or train.
public struct Seg: Hashable, Sendable, Identifiable {
    public var id: Int
    public var number: String
    public var from: End
    public var to: End

    public init(id: Int, number: String, from: End, to: End) {
        self.id = id; self.number = number; self.from = from; self.to = to
    }
}

public func emptyEnd(_ tz: String) -> End { End(name: "", tz: tz, place: nil, date: "", min: nil) }

private let segCounter = Atomic<Int>(1)

/// A new leg id, unique in this process.
public func nextSegID() -> Int { segCounter.wrappingAdd(1, ordering: .relaxed).oldValue }

public func newSeg(_ tz: String, from: End? = nil) -> Seg {
    // A connection leaves from where the last leg landed.
    var start = from ?? emptyEnd(tz)
    if from != nil { start.min = nil }
    return Seg(id: nextSegID(), number: "", from: start, to: emptyEnd(tz))
}

/// The instant an end happens, if it has a date and time.
public func endMs(_ e: End) -> Int? {
    guard !e.date.isEmpty, let min = e.min else { return nil }
    return zonedToMs(e.date, min, e.tz)
}

/// "SFO" from "San Francisco (SFO)", "Heathrow" from "Heathrow Airport".
public func shortName(_ name: String) -> String {
    if let m = name.firstMatch(of: /\(([A-Z]{3})\)/) { return String(m.1) }
    let suffix = /\s*(International|Intl\.?)?\s*(Airport|Station|Railway Station|Terminal)\b.*$/.ignoresCase()
    let short = name.replacing(suffix, with: "", maxReplacements: 1).trimmingCharacters(in: .whitespacesAndNewlines)
    return short.isEmpty ? name : short
}

/// Minutes on the ground between each leg and the next (nil where a time is missing).
public func layovers(_ segs: [Seg]) -> [Int?] {
    guard segs.count > 1 else { return [] }
    return (1..<segs.count).map { i in
        guard let a = endMs(segs[i - 1].to), let b = endMs(segs[i].from) else { return nil }
        return roundDiv(b - a, 60_000)
    }
}

/// Where a journey's card goes on the board: a day, a start and a length, and which card it is.
public struct Slot: Hashable, Sendable {
    public var day: String
    public var start: Int
    public var dur: Int
    public var how: ItemRole

    public init(day: String, start: Int, dur: Int, how: ItemRole) {
        self.day = day; self.start = start; self.dur = dur; self.how = how
    }
}

/// Where the journey goes on the board, in the local time of the day it lands on: the whole thing
/// if it's short (up to 4 hours) and on one trip day, else its final landing (into the trip) or its
/// first departure (going home).
public func placeJourney(_ segs: [Seg], _ state: TripState, days: [String], viewer: String? = nil) -> Slot? {
    placeJourney(segs, TripZones(state, viewer: viewer), days: days)
}

private func placeJourney(_ segs: [Seg], _ zones: TripZones, days: [String]) -> Slot? {
    guard let first = segs.first?.from, let last = segs.last?.to else { return nil }
    let a = endMs(first)
    let b = endMs(last)
    // A short ride that leaves and lands on the same local date is one block from its local
    // departure to its local arrival; if it changes zone, it splits the day (see DayZones.swift).
    if let a, let b, let fm = first.min, let lm = last.min, first.date == last.date, days.contains(first.date),
       lm > fm, b - a <= 4 * 3_600_000 {
        return Slot(day: first.date, start: fm, dur: lm - fm, how: .ride)
    }
    if let b, let arr = zones.onBoard(b, days: days) { return Slot(day: arr.day, start: arr.min, dur: 45, how: .lands) }
    if let a, let dep = zones.onBoard(a, days: days) { return Slot(day: dep.day, start: dep.min, dur: 60, how: .departs) }
    return nil
}

/// Every card a journey puts on the board: the main one (above), plus a "departs" card when a long
/// journey leaves on one trip day and lands on another (fly out Friday, land Saturday).
public func journeySlots(_ segs: [Seg], _ state: TripState, days: [String], viewer: String? = nil) -> [Slot] {
    let zones = TripZones(state, viewer: viewer)
    guard let main = placeJourney(segs, zones, days: days) else { return [] }
    if main.how != .lands { return [main] }
    if let first = segs.first, let a = endMs(first.from), let dep = zones.onBoard(a, days: days), dep.day != main.day {
        return [Slot(day: dep.day, start: dep.min, dur: 45, how: .departs), main]
    }
    return [main]
}

/// "HH:MM" of minutes (hours not wrapped), "" for none.
private func hm(_ m: Int?) -> String {
    guard let m else { return "" }
    return "\(pad2(floorDiv(m, 60))):\(pad2(m % 60))"
}

/// The booking's legs as stored: its segments, or one leg from its start and end.
private func storedSegments(_ b: Booking) -> [Segment] {
    if let s = b.segments, !s.isEmpty { return s }
    return [Segment(number: "", from: "", to: "", depDate: b.startDate, depTime: b.startTime ?? "", fromTz: b.startTz,
                    arrDate: b.endDate, arrTime: b.endTime ?? "", toTz: b.endTz)]
}

/// A saved booking as editable legs: its segments, or one leg from its start and end.
public func segsFromBooking(_ b: Booking) -> [Seg] {
    storedSegments(b).map { g in
        Seg(id: nextSegID(), number: g.number,
            from: End(name: g.from, tz: g.fromTz, place: nil, date: g.depDate, min: nonEmpty(g.depTime).flatMap(parseTime)),
            to: End(name: g.to, tz: g.toTz, place: nil, date: g.arrDate, min: nonEmpty(g.arrTime).flatMap(parseTime)))
    }
}

/// The booking fields a journey sets: every segment, and the whole journey's start and end.
public struct JourneyFields: Hashable, Sendable {
    public var segments: [Segment]
    public var startDate: String
    public var startTime: String?
    public var startTz: String
    public var endDate: String
    public var endTime: String?
    public var endTz: String

    public init(segments: [Segment], startDate: String, startTime: String?, startTz: String, endDate: String,
                endTime: String?, endTz: String) {
        self.segments = segments; self.startDate = startDate; self.startTime = startTime; self.startTz = startTz
        self.endDate = endDate; self.endTime = endTime; self.endTz = endTz
    }
}

extension Booking {
    /// Sets the fields a journey owns (missing times are cleared, as the TS spread does).
    public mutating func apply(_ f: JourneyFields) {
        segments = f.segments
        startDate = f.startDate
        startTime = f.startTime
        startTz = f.startTz
        endDate = f.endDate
        endTime = f.endTime
        endTz = f.endTz
    }
}

/// Legs back into a booking: every segment, and the whole journey's start and end.
/// No legs gives empty fields (the TS would throw).
public func bookingFromSegs(_ segs: [Seg]) -> JourneyFields {
    guard let first = segs.first?.from, let last = segs.last?.to else {
        return JourneyFields(segments: [], startDate: "", startTime: nil, startTz: "", endDate: "", endTime: nil, endTz: "")
    }
    func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    return JourneyFields(
        segments: segs.map { g in
            Segment(number: trim(g.number), from: trim(g.from.name), to: trim(g.to.name), depDate: g.from.date,
                    depTime: hm(g.from.min), fromTz: g.from.tz, arrDate: g.to.date, arrTime: hm(g.to.min), toTz: g.to.tz)
        },
        startDate: first.date,
        startTime: first.min.map { hm($0) },
        startTz: first.tz,
        endDate: last.date.isEmpty ? first.date : last.date,
        endTime: last.min.map { hm($0) },
        endTz: last.tz
    )
}

/// The trip as it will be once this journey is saved, so its own landing sets its day's zone.
public func withJourney(_ state: TripState, id: String, type: BookingType, segs: [Seg]) -> TripState {
    var b = state.bookings[id]
        ?? Booking(id: id, type: type, title: "", provider: "", confirmation: "", startDate: "", startTz: "",
                   endDate: "", endTz: "", travelers: [])
    b.type = type
    b.apply(bookingFromSegs(segs))
    var out = state
    out.bookings[id] = b
    return out
}

public struct Landing: Hashable, Sendable {
    public var who: String
    public var verb: String
    public var `where`: String
    public var train: Bool

    public init(who: String, verb: String, where: String, train: Bool) {
        self.who = who; self.verb = verb; self.where = `where`; self.train = train
    }
}

/// "Sam", "Sam & Maya", "Sam, Maya & Leo", "Everyone".
private func namesOf(_ state: TripState, _ ids: [String]) -> (who: String, one: Bool) {
    let names = state.members.filter { ids.contains($0.id) }
        .map { $0.name.split(separator: " ", omittingEmptySubsequences: false).first.map(String.init) ?? "" }
    let everyone = names.count > 1 && names.count == state.members.count
    let who: String
    if everyone {
        who = "Everyone"
    } else if names.count <= 1 {
        who = names.first ?? "Someone"
    } else if names.count == 2 {
        who = "\(names[0]) & \(names[1])"
    } else {
        who = "\(names.dropLast().joined(separator: ", ")) & \(names[names.count - 1])"
    }
    return (who, !everyone && names.count <= 1)
}

private func verbFor(_ train: Bool, _ one: Bool) -> String {
    train ? (one ? "arrives at" : "arrive at") : (one ? "lands at" : "land at")
}

/// What follows " lands at " in an older card's title (`/ lands at (.+)$/`).
private func landsAtTitle(_ title: String) -> String? {
    var rest = title[...]
    while let r = rest.range(of: " lands at ") {
        let tail = rest[r.upperBound...]
        if !tail.isEmpty && !tail.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\u{2028}" || $0 == "\u{2029}" || $0 == "\r\n" }) {
            return String(tail)
        }
        rest = rest[rest.index(after: r.lowerBound)...]
    }
    return nil
}

/// A landing card ("Sam lands at LHR"): a flight or train plan that marks its arrival.
/// New ones carry role 'lands'; older ones are recognised by their "... lands at X" title.
public func landingOf(_ state: TripState, bookingId: String?, role: ItemRole? = nil, title: String,
                      placeId: String? = nil) -> Landing? {
    guard let id = nonEmpty(bookingId), let b = state.bookings[id], b.type == .flight || b.type == .train else { return nil }
    let byTitle = landsAtTitle(title)
    if role != .lands && byTitle == nil { return nil }
    let to = b.segments?.last?.to ?? ""
    let place = nonEmpty(placeId).flatMap { state.places[$0]?.name }
    let where_ = nonEmpty(shortName(nonEmpty(to) ?? nonEmpty(place) ?? byTitle ?? "")) ?? "arrival"
    let ids = b.travelers.isEmpty ? state.members.map(\.id) : b.travelers
    let (who, one) = namesOf(state, ids)
    let train = b.type == .train
    return Landing(who: who, verb: verbFor(train, one), where: where_, train: train)
}

public func landingOf(_ state: TripState, _ item: Item) -> Landing? {
    landingOf(state, bookingId: item.bookingId, role: item.role, title: item.title, placeId: item.placeId)
}

public struct MergedLandings: Hashable, Sendable {
    /// The label for each landing card that's shown, by item id.
    public var labels: [String: Landing]
    /// Cards folded into another.
    public var hidden: Set<String>

    public init(labels: [String: Landing], hidden: Set<String>) {
        self.labels = labels; self.hidden = hidden
    }
}

/// Landing cards for the same arrival (same minute, same zone: people on one flight, booked
/// separately) shown as one: "Sam & Noor land at LHR". Each person's flight details stay
/// private, so cards are matched by when they land, not by flight number. Returns the label for
/// each card that's shown and the ids of the cards folded into it.
public func mergeLandings(_ state: TripState, _ items: [Item]) -> MergedLandings {
    var labels: [String: Landing] = [:]
    var hidden = Set<String>()
    var groups: [String: [Item]] = [:]
    var groupOrder: [String] = []
    for it in items {
        guard let l = landingOf(state, it) else { continue }
        labels[it.id] = l
        guard let b = nonEmpty(it.bookingId).flatMap({ state.bookings[$0] }),
              !b.endDate.isEmpty, let endTime = nonEmpty(b.endTime), !b.endTz.isEmpty else { continue }
        let key = "\(it.day ?? "null")|\(b.endDate) \(endTime) \(b.endTz)|\(b.type.rawValue)"
        if groups[key] == nil { groupOrder.append(key) }
        groups[key, default: []].append(it)
    }
    for key in groupOrder {
        guard let group = groups[key], group.count >= 2, let first = group.first else { continue }
        var ids: [String] = []
        var seen = Set<String>()
        for it in group {
            guard let b = nonEmpty(it.bookingId).flatMap({ state.bookings[$0] }) else { continue }
            for id in b.travelers.isEmpty ? state.members.map(\.id) : b.travelers where seen.insert(id).inserted {
                ids.append(id)
            }
        }
        let wheres = group.compactMap { labels[$0.id]?.where }
        let where_ = wheres.first { $0.utf8.count == 3 && $0.utf8.allSatisfy { $0 >= 65 && $0 <= 90 } } ?? wheres.first ?? ""
        let (who, one) = namesOf(state, ids)
        let train = labels[first.id]?.train ?? false
        labels[first.id] = Landing(who: who, verb: verbFor(train, one), where: where_, train: train)
        for it in group.dropFirst() { hidden.insert(it.id) }
    }
    return MergedLandings(labels: labels, hidden: hidden)
}
