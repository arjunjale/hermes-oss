import Foundation
import HermesCore

// The edits the UI makes, applied to a TripState. Mirrors `Action` and `applyAction` in
// design/src/sync.ts; each one becomes per-entity field patches (Diff.swift) for the server.

public enum Action: Sendable {
    case move(id: String, day: String, startMin: Int)
    case unschedule(id: String)
    case resize(id: String, startMin: Int, durationMin: Int)
    /// Change fields of a plan. `coalesce` merges a burst of typing into one undo step.
    case update(id: String, coalesce: String? = nil, change: @Sendable (inout Item) -> Void)
    case add(item: Item, place: Place? = nil, booking: Booking? = nil, fact: Fact? = nil, more: [Item] = [])
    case setFact(item: String, member: String, rows: [String: String], coalesce: String? = nil)
    case attach(id: String, attachments: [Attachment])
    case detach(id: String, attachmentId: String)
    case delete(id: String)
    case vote(id: String, memberId: String)
    case setTripDates(startDate: String, endDate: String, tz: String? = nil)
    /// nil removes a leg.
    case setLegs([String: Leg?])
    case addBooking(itemId: String, booking: Booking)
    case updateBooking(id: String, coalesce: String? = nil, change: @Sendable (inout Booking) -> Void)
    /// A booking with no plan of its own: a hotel, which the calendar shows above its nights.
    case addStay(Booking, place: Place? = nil)
    /// Plans that were for this booking stay, unlocked, except the ones named (a flight's own cards).
    case deleteBooking(id: String, cards: Set<String> = [])
    /// Flights and trains, new or changed: each one's booking, its card and its airport, as one edit.
    case saveJourneys([Journey])
    case addPlace(Place)
    case updateTrip(coalesce: String? = nil, change: @Sendable (inout Trip) -> Void)
    case updateMember(id: String, coalesce: String? = nil, change: @Sendable (inout Member) -> Void)
    /// Adding and removing people: local trips only (on a server, people join by invitation).
    case addMember(Member)
    /// Also takes them off votes, bookings and their own notes.
    case removeMember(id: String)

    var coalesceKey: String? {
        switch self {
        case .update(_, let k, _), .updateBooking(_, let k, _), .updateTrip(let k, _), .updateMember(_, let k, _),
             .setFact(_, _, _, let k):
            k
        default:
            nil
        }
    }
}

/// A new shelf order key: later ideas sort after earlier ones (base-36 milliseconds, as the web does).
public func newOrderKey(now: Date = Date()) -> String {
    String(Int(now.timeIntervalSince1970 * 1000), radix: 36)
}

/// A new entity id with a prefix ("i" for plans, "b" for bookings, "p" for places).
public func newID(_ prefix: String) -> String {
    prefix + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
        + String(Int.random(in: 0..<(1 << 20)), radix: 36)
}

public func applyAction(_ s: TripState, _ a: Action) -> TripState {
    var s = s
    switch a {
    case .move(let id, let day, let start):
        guard let it = s.items[id], !it.locked else { return s }
        if it.day == day && it.startMin == start { return s }
        s.items[id]?.day = day
        s.items[id]?.startMin = start
        if it.status == .idea { s.items[id]?.status = .planned }
    case .unschedule(let id):
        guard let it = s.items[id], !it.locked, it.day != nil else { return s }
        s.items[id]?.day = nil
        s.items[id]?.startMin = nil
        s.items[id]?.status = .idea
        s.items[id]?.orderKey = newOrderKey()
    case .resize(let id, let start, let dur):
        guard let it = s.items[id], !it.locked else { return s }
        s.items[id]?.startMin = start
        s.items[id]?.durationMin = dur
    case .update(let id, _, let change):
        guard var it = s.items[id] else { return s }
        change(&it)
        s.items[id] = it
    case .add(let item, let place, let booking, let fact, let more):
        s.items[item.id] = item
        for x in more { s.items[x.id] = x }
        if let place { s.places[place.id] = place }
        if let booking { s.bookings[booking.id] = booking }
        if let fact { s.facts[fact.id] = fact }
    case .setFact(let item, let member, let rows, _):
        // Your own public rows on a plan; none left removes the record.
        let key = "\(item)~\(member)"
        if rows.isEmpty { s.facts[key] = nil } else { s.facts[key] = Fact(item: item, member: member, rows: rows) }
    case .attach(let id, let atts):
        guard let it = s.items[id] else { return s }
        s.items[id]?.attachments = (it.attachments ?? []) + atts
    case .detach(let id, let attId):
        guard let it = s.items[id] else { return s }
        s.items[id]?.attachments = (it.attachments ?? []).filter { $0.id != attId }
    case .delete(let id):
        guard let it = s.items[id], !it.locked else { return s }
        s.items[id] = nil
    case .setLegs(let legs):
        for (k, v) in legs {
            if var v { v.id = k; s.legs[k] = v } else { s.legs[k] = nil }
        }
    case .setTripDates(let start, let end, let tz):
        guard !start.isEmpty, !end.isEmpty, start <= end else { return s }
        if start == s.trip.startDate && end == s.trip.endDate && (tz ?? s.trip.tz) == s.trip.tz { return s }
        s.trip.startDate = start
        s.trip.endDate = end
        s.trip.tz = tz ?? s.trip.tz
    case .addBooking(let itemId, let booking):
        guard s.items[itemId] != nil else { return s }
        s.bookings[booking.id] = booking
        s.items[itemId]?.bookingId = booking.id
        s.items[itemId]?.status = .booked
    case .updateBooking(let id, _, let change):
        guard var b = s.bookings[id] else { return s }
        change(&b)
        s.bookings[id] = b
    case .addStay(let booking, let place):
        s.bookings[booking.id] = booking
        if let place { s.places[place.id] = place }
    case .saveJourneys(let journeys):
        for j in journeys {
            s.bookings[j.booking.id] = j.booking
            s.items[j.item.id] = j.item
            if let place = j.place { s.places[place.id] = place }
            for id in j.removed { s.items[id] = nil }
        }
    case .deleteBooking(let id, let cards):
        guard s.bookings[id] != nil else { return s }
        s.bookings[id] = nil
        for k in cards where s.items[k]?.bookingId == id { s.items[k] = nil }
        for (k, it) in s.items where it.bookingId == id {
            s.items[k]?.bookingId = nil
            s.items[k]?.locked = false
            if it.status == .booked { s.items[k]?.status = it.isScheduled ? .planned : .idea }
        }
    case .addPlace(let place):
        s.places[place.id] = place
    case .updateTrip(_, let change):
        change(&s.trip)
    case .updateMember(let id, _, let change):
        guard let i = s.members.firstIndex(where: { $0.id == id }) else { return s }
        change(&s.members[i])
    case .addMember(let m):
        guard !m.id.isEmpty, s.member(m.id) == nil else { return s }
        s.members.append(m)
    case .removeMember(let id):
        guard s.member(id) != nil else { return s }
        s.members.removeAll { $0.id == id }
        for (k, it) in s.items where it.votes.contains(id) { s.items[k]?.votes = it.votes.filter { $0 != id } }
        for (k, b) in s.bookings where b.travelers.contains(id) { s.bookings[k]?.travelers = b.travelers.filter { $0 != id } }
        for (k, f) in s.facts where f.member == id { s.facts[k] = nil }
    case .vote(let id, let memberId):
        guard let it = s.items[id] else { return s }
        s.items[id]?.votes = it.votes.contains(memberId) ? it.votes.filter { $0 != memberId } : it.votes + [memberId]
    }
    return s
}
