import Foundation
import HermesCore

/// Why an edit from a linked computer was refused, in a sentence for the person there.
struct LinkedEditError: Error, LocalizedError, Equatable {
    var message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// What an edit from a linked computer makes of the entity it's about (nil: deleted), or why it
/// can't be. The same checks as the server's checkOp (server/validate.go), for the one person
/// whose phone this is: the web app sends these, but anything with the link could.
func linkedEdit(_ op: Op, to s: TripState, me: String) throws -> JSONObject? {
    func matches(_ v: String, _ pattern: String) -> Bool { v.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
    func isDay(_ v: String?) -> Bool { v.map { matches($0, #"[12]\d{3}-\d{2}-\d{2}"#) && addDays($0, 1) != $0 && addDays(addDays($0, 1), -1) == $0 } ?? false }
    let id = "[A-Za-z0-9_-]{1,64}"
    let known = switch op.kind {
    case .leg: matches(op.entity, "\(id)>\(id)")
    case .fact: matches(op.entity, "\(id)~\(id)")
    default: matches(op.entity, id)
    }
    guard known else { throw LinkedEditError("That change has a bad id.") }

    let before = entityJSON(s, op.kind, op.entity)
    if op.delete == true {
        if op.kind == .trip || op.kind == .member { throw LinkedEditError("Do that on your phone.") }
        return nil
    }
    let patch = op.patch ?? [:]
    guard ((try? JSONCoding.encoder.encode(patch))?.count ?? .max) <= 64 << 10 else { throw LinkedEditError("That change is too large.") }
    var after = before ?? [:]
    for (k, v) in patch {
        if v.isNull { after.removeValue(forKey: k) } else { after[k] = v }
    }
    after["id"] = .string(op.entity)

    switch op.kind {
    case .trip:
        guard before != nil else { throw LinkedEditError("That's another trip.") }
        guard let start = after["startDate"]?.string, let end = after["endDate"]?.string, isDay(start), isDay(end), start <= end else {
            throw LinkedEditError("The trip has to end after it starts.")
        }
        guard end <= addDays(start, 730) else { throw LinkedEditError("A trip can be up to two years long.") }
        guard TimeZone(identifier: after["tz"]?.string ?? "") != nil else { throw LinkedEditError("That time zone isn't known.") }
        for zone in after["dayZones"]?.object?.values ?? [:].values where TimeZone(identifier: zone.string ?? "") == nil {
            throw LinkedEditError("That time zone isn't known.")
        }
    case .member:
        // People come and go in the phone's trip menu.
        guard before != nil else { throw LinkedEditError("Add people on your phone.") }
    case .item:
        // A few fields of a plan that's gone would bring back an empty shell of it.
        guard before != nil || (after["title"]?.string != nil && after["kind"]?.string != nil) else {
            throw LinkedEditError("That plan was deleted on your phone.")
        }
        after["createdBy"] = before == nil ? .string(me) : before?["createdBy"]
        if let day = after["day"], !isDay(day.string) { throw LinkedEditError("That day isn't a date.") }
        if let start = after["startMin"], !(0...2880).contains(start.int ?? -1) { throw LinkedEditError("That time isn't in the day.") }
        if let length = after["durationMin"], !(5...1440).contains(length.int ?? -1) {
            throw LinkedEditError("A plan is between 5 minutes and a day long.")
        }
        // Files are kept under their ids, so an id has to be one.
        for a in after["attachments"]?.array ?? [] where !matches(a.object?["id"]?.string ?? "", "[0-9a-f]{64}") {
            throw LinkedEditError("That file isn't on the phone.")
        }
    case .booking:
        guard before != nil || after["type"]?.string != nil else { throw LinkedEditError("That booking was deleted on your phone.") }
        guard isDay(after["startDate"]?.string), isDay(after["endDate"]?.string) else { throw LinkedEditError("A booking needs its dates.") }
    case .place:
        guard before != nil || after["name"]?.string != nil else { throw LinkedEditError("That place was deleted on your phone.") }
        if let tz = after["tz"], TimeZone(identifier: tz.string ?? "") == nil { throw LinkedEditError("That time zone isn't known.") }
    case .leg:
        guard (0...1440).contains(after["minutes"]?.int ?? -1) else { throw LinkedEditError("Travel takes between 0 minutes and a day.") }
    case .fact:
        let ends = op.entity.split(separator: "~").map(String.init)
        guard after["item"]?.string == ends[0], after["member"]?.string == ends[1] else { throw LinkedEditError("Those details don't say whose they are.") }
    }
    return after
}
