import Foundation
import HermesCore

// Entities, diffs and ops: the same wire format as design/src/sync.ts.
// An edit is diffed into per-entity changes; each change becomes an op carrying only the
// fields that changed (`null` removes a field), so fields this app doesn't know about are
// never touched on the server.

public enum EntityKind: String, Codable, CaseIterable, Sendable {
    case trip, member, place, item, booking, leg, fact
}

/// One entity before and after an edit (nil = didn't exist / deleted). Also an undo step.
public struct Change: Sendable, Equatable {
    public var kind: EntityKind
    public var id: String
    public var before: JSONObject?
    public var after: JSONObject?
}

/// What POST /api/t/{slug}/ops takes. `id` is client-made, so a retried POST is harmless.
public struct Op: Codable, Sendable, Equatable {
    public var id: String
    public var kind: EntityKind
    public var entity: String
    public var patch: JSONObject?
    public var delete: Bool?
}

// MARK: - Typed access by kind

private func typed<T: Encodable & Equatable>(_ a: [String: T], _ b: [String: T], kind: EntityKind, into out: inout [Change]) {
    if a == b { return }
    for id in Set(a.keys).union(b.keys) {
        let ea = a[id], eb = b[id]
        if ea == eb { continue }
        out.append(Change(kind: kind, id: id, before: ea.map { JSONCoding.object($0) }, after: eb.map { JSONCoding.object($0) }))
    }
}

public func diff(_ prev: TripState, _ next: TripState) -> [Change] {
    var out: [Change] = []
    if prev.trip != next.trip {
        out.append(Change(kind: .trip, id: next.trip.id, before: JSONCoding.object(prev.trip), after: JSONCoding.object(next.trip)))
    }
    typed(Dictionary(prev.members.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }),
          Dictionary(next.members.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), kind: .member, into: &out)
    typed(prev.places, next.places, kind: .place, into: &out)
    typed(prev.items, next.items, kind: .item, into: &out)
    typed(prev.bookings, next.bookings, kind: .booking, into: &out)
    typed(prev.legs, next.legs, kind: .leg, into: &out)
    typed(prev.facts, next.facts, kind: .fact, into: &out)
    return out
}

/// The current JSON of one entity.
public func entityJSON(_ s: TripState, _ kind: EntityKind, _ id: String) -> JSONObject? {
    switch kind {
    case .trip: s.trip.id == id ? JSONCoding.object(s.trip) : nil
    case .member: s.members.first { $0.id == id }.map(JSONCoding.object)
    case .place: s.places[id].map(JSONCoding.object)
    case .item: s.items[id].map(JSONCoding.object)
    case .booking: s.bookings[id].map(JSONCoding.object)
    case .leg: s.legs[id].map(JSONCoding.object)
    case .fact: s.facts[id].map(JSONCoding.object)
    }
}

/// Put (or with nil, remove) one entity from JSON: server events and undo both land here.
public func setEntity(_ s: TripState, _ kind: EntityKind, _ id: String, _ data: JSONObject?) -> TripState {
    var s = s
    var data = data
    if data != nil, data?["id"] == nil { data?["id"] = .string(id) }
    func decode<T: Decodable>(_: T.Type) -> T? { data.flatMap { try? JSONCoding.decode(T.self, from: $0) } }
    switch kind {
    case .trip:
        if let t = decode(Trip.self) { s.trip = t }
    case .member:
        let i = s.members.firstIndex { $0.id == id }
        if let m = decode(Member.self) {
            if let i { s.members[i] = m } else { s.members.append(m) }
        } else if data == nil, let i {
            s.members.remove(at: i)
        }
    case .place: s.places[id] = decode(Place.self)
    case .item: s.items[id] = decode(Item.self)
    case .booking: s.bookings[id] = decode(Booking.self)
    case .leg: s.legs[id] = decode(Leg.self)
    case .fact: s.facts[id] = decode(Fact.self)
    }
    return s
}

/// A change as an op: only the fields that changed; a field that went away is sent as null.
public func toOp(_ c: Change) -> Op? {
    let id = "o" + String(UInt64.random(in: 0..<UInt64(1) << 41), radix: 36)
    guard let after = c.after else { return Op(id: id, kind: c.kind, entity: c.id, patch: nil, delete: true) }
    var patch: JSONObject = [:]
    for k in Set((c.before ?? [:]).keys).union(after.keys) where k != "id" {
        let was = c.before?[k], now = after[k]
        if was != now { patch[k] = now ?? .null }
    }
    // The server keeps a field we don't model; never send "private" (it's the server's marker).
    patch["private"] = nil
    if patch.isEmpty && c.before != nil { return nil }
    return Op(id: id, kind: c.kind, entity: c.id, patch: patch, delete: nil)
}
