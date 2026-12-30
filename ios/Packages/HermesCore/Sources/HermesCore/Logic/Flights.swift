import Foundation

// Adding and changing a flight (or train): from its legs to what a trip keeps, which is a booking
// and a card on the calendar. Saves the way the web app does (Composer.tsx and DetailPanel.tsx).

/// A flight as a trip keeps it.
public struct Journey: Hashable, Sendable {
    public var booking: Booking
    /// Its card on the calendar.
    public var item: Item
    /// The airport the card is at, when the trip doesn't have it yet.
    public var place: Place?
    /// Cards it no longer needs.
    public var removed: [String]

    public init(booking: Booking, item: Item, place: Place? = nil, removed: [String] = []) {
        self.booking = booking; self.item = item; self.place = place; self.removed = removed
    }
}

/// The date a leg lands: the first time its arrival time comes round after it leaves. No flight
/// takes a day, so the date never has to be asked for (it can be the day before, over the date line).
public func arrivalDate(_ s: Seg) -> String {
    guard let left = endMs(s.from), let min = s.to.min else { return s.from.date }
    return (-1...2).lazy.map { addDays(s.from.date, $0) }
        .first { zonedToMs($0, min, s.to.tz).map { $0 > left } ?? false } ?? s.from.date
}

/// Legs after a change to one of them: each lands on the date it must, and a connection leaves once
/// the one before it has landed.
public func settled(_ segs: [Seg]) -> [Seg] {
    var out = segs
    for i in out.indices {
        if i > 0 {
            let before = out[i - 1].to
            if out[i].from.date < before.date { out[i].from.date = before.date }
            if let landed = endMs(before), let min = out[i].from.min {
                while let leaves = zonedToMs(out[i].from.date, min, out[i].from.tz), leaves < landed { out[i].from.date = addDays(out[i].from.date, 1) }
            }
        }
        out[i].to.date = arrivalDate(out[i])
    }
    return out
}

/// Legs with the first one leaving on another day; the rest keep their distance from it.
public func moved(_ segs: [Seg], to day: String) -> [Seg] {
    guard let old = segs.first.flatMap({ epochDay($0.from.date) }), let new = epochDay(day) else { return segs }
    return settled(segs.map { s in
        var s = s
        s.from.date = addDays(s.from.date, new - old)
        return s
    })
}

/// Your flights and trains that leave on a day and that no card there shows already: the plane you're
/// on is drawn as well as where it lands.
public func legsToShow(_ zones: TripZones, day: String) -> [Piece] {
    let cards = zones.state.items.values.filter { $0.day == day && $0.bookingId != nil }
    return zones.journeyPieces(day: day).filter { p in
        // By the clock where it leaves: 11:05 AM Friday in San Francisco is 3:05 AM Saturday in Tokyo.
        p.kind == .leg && !p.before && msToZoned(p.depMs, p.fromTz).date == day
            && !cards.contains { $0.bookingId == p.bookingId && $0.startMin == p.start }
    }
}

/// Minutes from leaving to landing, connections included.
public func journeyMinutes(_ segs: [Seg]) -> Int? {
    guard let a = segs.first.flatMap({ endMs($0.from) }), let b = segs.last.flatMap({ endMs($0.to) }) else { return nil }
    return roundDiv(b - a, 60_000)
}

/// A booking's legs, ready to edit. Older bookings keep the route only in the title ("NH 7 · SFO to HND").
public func journeyLegs(_ b: Booking) -> [Seg] {
    var legs = segsFromBooking(b)
    if b.segments?.isEmpty ?? true, let m = b.title.wholeMatch(of: /(.+?) · (.+?) to (.+)/) {
        let number = tidyFlightNumber(String(m.1))
        if number.contains(where: \.isNumber) { legs[0].number = number }
        legs[0].from.name = airport(named: String(m.2))?.label ?? String(m.2)
        legs[0].to.name = airport(named: String(m.3))?.label ?? String(m.3)
    }
    return legs
}

/// Where the next flight probably goes. The first one is on the first day; once you've flown out,
/// it's the way back on the last day. With both in, there's nothing to guess but the day on screen.
public func nextFlight(_ state: TripState, day: String? = nil, viewer: String? = nil) -> Seg {
    let mine = bookingsByKey(state)
        .filter { $0.type == .flight && isMine($0, viewer: viewer) }
        .sorted { ($0.startDate, $0.startTime ?? "") < ($1.startDate, $1.startTime ?? "") }
    let home = nonEmpty(state.trip.tz) ?? "UTC"
    var s = newSeg(home)
    if let out = mine.first.map(journeyLegs)?.first?.from, let here = mine.last.map(journeyLegs)?.last?.to,
       !here.name.isEmpty, shortName(out.name) != shortName(here.name) {
        s.from = End(name: here.name, tz: nonEmpty(here.tz) ?? home, date: state.trip.endDate, min: nil)
        s.to = End(name: out.name, tz: nonEmpty(out.tz) ?? home, date: state.trip.endDate, min: nil)
    } else {
        s.from.date = (mine.isEmpty ? nil : nonEmpty(day)) ?? state.trip.startDate
        s.to.date = s.from.date
    }
    return s
}

/// The same way back, on another day.
public func returning(_ segs: [Seg], on day: String) -> [Seg] {
    guard let first = segs.first?.from, let last = segs.last?.to else { return [] }
    func end(_ e: End) -> End { End(name: e.name, tz: e.tz, place: e.place, date: day, min: nil) }
    return [Seg(id: nextSegID(), number: "", from: end(last), to: end(first))]
}

// MARK: - Titles

private func numbers(_ segs: [Seg]) -> String {
    segs.map { $0.number.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: ", ")
}

/// What a flight goes by: a name you gave it, its number, its airline, or just "Flight".
private func called(_ b: Booking, _ segs: [Seg], _ name: String?) -> String {
    nonEmpty(name) ?? nonEmpty(numbers(segs)) ?? nonEmpty(b.provider) ?? (b.type == .train ? "Train" : "Flight")
}

private func route(_ segs: [Seg]) -> (from: String, to: String) {
    func short(_ e: End?) -> String { shortName((e?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
    return (short(segs.first?.from), short(segs.last?.to))
}

/// "NH 7 · SFO to HND"
private func bookingTitle(_ b: Booking, _ segs: [Seg], _ name: String?) -> String {
    let (from, to) = route(segs)
    let what = called(b, segs, name)
    return from.isEmpty || to.isEmpty ? what : "\(what) · \(from) to \(to)"
}

/// "NH 7 lands at HND", "NH 8 departs KIX", or the whole of a short one.
private func cardTitle(_ b: Booking, _ segs: [Seg], _ name: String?, _ how: ItemRole?) -> String {
    let (from, to) = route(segs)
    func leg(_ s: Seg?) -> String { called(b, s.map { [$0] } ?? [], name) }
    switch how {
    case .lands: return to.isEmpty ? leg(segs.last) : "\(leg(segs.last)) lands at \(to)"
    case .departs: return from.isEmpty ? leg(segs.first) : "\(leg(segs.first)) departs \(from)"
    case .ride, nil: return bookingTitle(b, segs, name)
    }
}

/// A title follows the flight unless someone wrote their own.
private func retitled(_ now: String, was: String, will: String) -> String {
    if was == will { return now }
    return now == was || now.contains(/\slands at .|\sdeparts .|\s· .+ to ./) ? will : now
}

// MARK: - Saving

/// Flight numbers and airports written out: "nh7" as "NH 7", "sfo" as "San Francisco (SFO)".
public func tidied(_ segs: [Seg]) -> [Seg] {
    func end(_ e: End) -> End {
        guard e.place == nil, let a = airport(named: e.name) else { return e }
        var e = e
        e.name = a.label
        return e
    }
    return segs.map { Seg(id: $0.id, number: tidyFlightNumber($0.number), from: end($0.from), to: end($0.to)) }
}

/// A flight ready to save. `booking` has everything but the legs and the title; if the trip has it
/// already, its card moves to match. `name` is what to call it instead of its number.
public func journey(_ booking: Booking, segs: [Seg], name: String? = nil, in state: TripState, me: String,
                    newID: (String) -> String, orderKey: String) -> Journey {
    let segs = booking.type == .flight ? tidied(segs) : segs
    let old = state.bookings[booking.id]
    let cards = state.items.values.filter { $0.bookingId == booking.id }.sorted { $0.id < $1.id }
    let card = cards.first { $0.role != .departs } ?? cards.first

    // A name given to it before stays, as long as there's no number to go by.
    let name = nonEmpty(name) ?? old.flatMap { o in
        guard numbers(segs).isEmpty, let i = o.title.range(of: " · ") else { return nil }
        return String(o.title[..<i.lowerBound])
    }

    var b = booking
    b.apply(bookingFromSegs(segs))
    let was = old.map(journeyLegs) ?? []
    b.title = old.map { retitled($0.title, was: bookingTitle($0, was, nil), will: bookingTitle(b, segs, name)) } ?? bookingTitle(b, segs, name)

    var item = card ?? Item(id: newID("i"), kind: .transit, title: "", day: nil, startMin: nil, durationMin: 60, orderKey: orderKey,
                            placeId: nil, bookingId: b.id, locked: false, status: .booked, votes: [], createdBy: me)
    // As if it were saved already: a landing sets the time zone of the day it lands on.
    var after = state
    after.bookings[b.id] = b
    after.items[item.id] = item
    let slot = localSlot(placeJourney(segs, after, days: tripDays(state.trip), viewer: me), segs, TripZones(after, viewer: me))

    let wasRole = card.map { $0.role ?? ($0.title.contains(" departs ") ? .departs : $0.title.contains(" lands at ") ? .lands : .ride) }
    item.title = card.map {
        retitled($0.title, was: cardTitle(old ?? b, was, nil, wasRole), will: cardTitle(b, segs, name, slot?.how))
    } ?? cardTitle(b, segs, name, slot?.how)
    if let slot {
        if !item.isScheduled { item.locked = true }
        item.day = slot.day
        item.startMin = slot.start
        item.durationMin = slot.dur
        item.role = slot.how
    } else {
        item.day = nil
        item.startMin = nil
        item.role = nil
        item.locked = false
    }

    // The card is where you are at that moment: the airport it leaves from, or the one it lands at.
    func end(_ s: [Seg], _ how: ItemRole?) -> End? { how == .departs ? s.first?.from : s.last?.to }
    let at = end(segs, slot?.how)
    var place: Place?
    if let at, !at.name.isEmpty, card?.placeId == nil || end(was, wasRole)?.name != at.name {
        if let known = known(at, in: state) {
            item.placeId = known.id
        } else {
            place = newPlace(at, id: newID("p"))
            item.placeId = place?.id
        }
    }
    b.placeId = item.placeId
    return Journey(booking: b, item: item, place: place,
                   removed: cards.filter { $0.id != item.id && $0.role == .departs }.map(\.id))
}

/// A long flight's landing (or departure) at its own local date and time, when that day of the trip is
/// on that clock. Flying west, 3:20 PM Saturday in Tokyo is still Friday night where Friday began, and
/// `placeJourney` gives a moment to the earlier day; people look for it on Saturday afternoon.
private func localSlot(_ slot: Slot?, _ segs: [Seg], _ zones: TripZones) -> Slot? {
    guard var slot, slot.how != .ride, let e = slot.how == .departs ? segs.first?.from : segs.last?.to,
          let min = e.min, zones.days.contains(e.date), zones.zoneOf(e.date) == e.tz else { return slot }
    slot.day = e.date
    slot.start = min
    return slot
}

/// The trip's own place for an airport, whatever it's called there ("Haneda Airport", "HND").
private func known(_ e: End, in state: TripState) -> Place? {
    let places = state.places.values.sorted { $0.id < $1.id }
    let name = e.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let same = places.first(where: { $0.name.lowercased() == name }) { return same }
    guard let code = airport(named: e.name)?.code else { return nil }
    return places.first { airport(named: $0.name)?.code == code }
}

private func newPlace(_ e: End, id: String) -> Place {
    let p = e.place
    return Place(id: id, name: e.name.trimmingCharacters(in: .whitespacesAndNewlines), lat: p?.lat, lng: p?.lng,
                 city: nonEmpty(p?.city) ?? airport(named: e.name)?.city ?? "Anywhere", area: nonEmpty(p?.area),
                 address: nonEmpty(p?.address), gid: nonEmpty(p?.gid), tz: nonEmpty(e.tz))
}

// MARK: - Hotels

/// Nights in a row with no hotel.
public struct FreeNights: Hashable, Sendable {
    public var from: String
    /// The day you'd check out.
    public var to: String
    public var count: Int
}

/// Whether you spend a night on a plane or a sleeper train.
public func isMoving(_ state: TripState, night d: String, viewer: String? = nil) -> Bool {
    state.bookings.values.contains { b in
        (b.type == .flight || b.type == .train) && isMine(b, viewer: viewer) && b.startDate <= d && d < (nonEmpty(b.endDate) ?? b.startDate)
    }
}

/// The stretches of the trip with nowhere to stay yet. The last day needs no night, and neither does
/// one spent on the way.
public func freeNights(_ state: TripState, viewer: String? = nil) -> [FreeNights] {
    var out: [FreeNights] = []
    for d in tripDays(state.trip) where d < state.trip.endDate && hotelsFor(state, night: d).isEmpty && !isMoving(state, night: d, viewer: viewer) {
        if let last = out.last, last.to == d {
            out[out.count - 1].to = addDays(d, 1)
            out[out.count - 1].count += 1
        } else {
            out.append(FreeNights(from: d, to: addDays(d, 1), count: 1))
        }
    }
    return out
}
