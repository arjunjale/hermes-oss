import Foundation
import HermesCore

// The same trip can end up here twice: on this phone, and on the server you connect to (it was
// exported from one and added to the other, or kept when you signed out). The app shows one. This
// works out whether two trips are copies of each other, what they disagree on, and the edits that
// make the server's copy say what the phone's says.
//
// A copy can simply lack things the other has: exports leave out booking codes and files, and the
// server hides other people's codes. Lacking something isn't disagreeing about it, so it doesn't
// count as a difference and never takes anything off the server.

public struct CopyComparison: Sendable {
    /// Something the two copies don't agree on.
    public struct Difference: Sendable, Hashable, Identifiable {
        public enum Side: Sendable, Hashable { case phoneOnly, serverOnly, both }

        public var id: String
        public var title: String
        public var side: Side
        /// The plan in each copy, when it's a plan.
        public var phone: Item?
        public var server: Item?
        /// What differs when both have it, besides a plan's day and time: "place", "notes".
        public var fields: [String] = []
        /// The phone has codes for a booking you aren't on, which the server shows only to the
        /// people who are. Its codes may well be the same; there's no telling.
        public var hiddenCodes = false

        /// Whether a plan is on another day, at another time, or takes longer.
        public var moved: Bool {
            guard let phone, let server else { return false }
            return phone.day != server.day || phone.startMin != server.startMin || phone.durationMin != server.durationMin
        }

        /// Nothing else differs but codes the server won't show or take from you.
        public var onlyCodes: Bool { hiddenCodes && side == .both && !moved && fields.isEmpty }
    }

    public private(set) var differences: [Difference] = []
    /// People on the phone's copy who aren't on the server's; they join by invitation.
    public private(set) var peopleOnlyHere: [String] = []
    /// The server's trip, changed to say what the phone's says, as far as you may change it.
    public private(set) var target: TripState
    /// Differences that stay, because you may not change that on the server.
    public private(set) var blocked: [Difference] = []
    /// Files on the phone's plans that the server doesn't have, by the plan's id in `target`.
    public private(set) var files: [String: [Attachment]] = [:]

    /// Nothing would be lost by keeping only the server's.
    public var same: Bool { differences.isEmpty && peopleOnlyHere.isEmpty }

    /// Whether choosing the phone's would change anything on the server.
    public var canSend: Bool { differences.count > blocked.count }

    // MARK: - Is it the same trip?

    /// Whether two trips are copies of one: they share plans (a copy keeps their ids), or have the
    /// same name around the same dates.
    public static func related(_ a: TripState, _ b: TripState) -> Bool {
        let name = fold(a.trip.name) == fold(b.trip.name) && !fold(a.trip.name).isEmpty
        let dates = a.trip.startDate <= b.trip.endDate && b.trip.startDate <= a.trip.endDate
        if name && dates { return true }
        let shared = a.items.values.count { x in b.items[x.id].map { fold($0.title) == fold(x.title) } ?? false }
        return shared > 0 && shared * 2 >= min(a.items.count, b.items.count) && (name || dates)
    }

    // MARK: - What's different?

    /// `phoneMe` is who you are on the phone's copy. `hasFile` tells whether a file is really here.
    public init(phone: TripState, phoneMe: String, server snap: TripSnapshot, hasFile: (Attachment) -> Bool = { _ in true }) {
        let server = snap.state, can = snap.me.can, me = snap.me.memberId
        var want = server // what the server's copy would be if you could change everything

        // Who and what is who and what: ids match in a copy, names when both were typed in.
        var people = Self.pair(phone.members.map { ($0.id, $0) }, server.members.map { ($0.id, $0) },
                               by: [{ "\($0.id) \(fold($0.name))" }, { fold($0.name) }, { firstName($0.name) }])
        if !phoneMe.isEmpty, !me.isEmpty, people[phoneMe] == nil, !people.values.contains(me) { people[phoneMe] = me }
        for m in phone.members where people[m.id] == nil && server.member(m.id) != nil && !people.values.contains(m.id) { people[m.id] = m.id }
        peopleOnlyHere = phone.members.filter { people[$0.id] == nil }.map(\.name)

        let usedPlaces = Set(phone.items.values.compactMap(\.placeId) + phone.bookings.values.compactMap(\.placeId))
        let phonePlaces = phone.places.filter { usedPlaces.contains($0.key) }
        var places = Self.pair(phonePlaces.map { ($0.key, $0.value) }, server.places.map { ($0.key, $0.value) },
                               by: [{ "\($0.id) \(fold($0.name))" }, { $0.gid }, { "\(fold($0.name)) \(fold($0.city))" }, { $0.id }])
        var bookings = Self.pair(phone.bookings.map { ($0.key, $0.value) }, server.bookings.map { ($0.key, $0.value) },
                                 by: [{ "\($0.id) \(fold($0.title))" }, { "\($0.type.rawValue) \(fold($0.title)) \($0.startDate)" },
                                      { "\($0.type.rawValue) \(fold($0.title))" }, { $0.id }])
        var items = Self.pair(phone.items.map { ($0.key, $0.value) }, server.items.map { ($0.key, $0.value) },
                              by: [{ "\($0.id) \(fold($0.title))" }, { "\(fold($0.title)) \($0.day ?? "") \($0.startMin ?? -1)" },
                                   { "\(fold($0.title)) \($0.day ?? "")" }, { fold($0.title) }, { $0.id }])
        // What only the phone has keeps its id, unless something else there has it.
        for id in phonePlaces.keys where places[id] == nil { places[id] = server.places[id] == nil ? id : newID("p") }
        for id in phone.bookings.keys where bookings[id] == nil { bookings[id] = server.bookings[id] == nil ? id : newID("b") }
        for id in phone.items.keys where items[id] == nil { items[id] = server.items[id] == nil ? id : newID("n") }

        // The trip itself.
        want.trip.name = phone.trip.name
        want.trip.startDate = phone.trip.startDate
        want.trip.endDate = phone.trip.endDate
        want.trip.tz = phone.trip.tz
        if (phone.trip.dayZones ?? [:]) != (server.trip.dayZones ?? [:]) { want.trip.dayZones = phone.trip.dayZones }
        for (key, value) in phone.trip.settings ?? [:] where server.trip.settings?[key] != value {
            want.trip.settings = (want.trip.settings ?? [:]).merging([key: value]) { $1 }
        }

        // Places. The server looks up hours and coordinates itself, so only what a person would call
        // another place counts.
        for (id, p) in phonePlaces {
            guard let to = places[id] else { continue }
            if let s = server.places[to], !Self.differ(p, s) { continue }
            var p = p
            p.id = to
            want.places[to] = p
        }

        // Bookings.
        var bookingSecrets: Set<String> = []
        want.bookings = [:]
        for (id, b) in phone.bookings {
            guard let to = bookings[id] else { continue }
            let was = server.bookings[to]
            var b = b
            b.id = to
            b.placeId = b.placeId.flatMap { places[$0] }
            b.isPrivate = was?.isPrivate
            // No travelers means everyone, so a booking for people who aren't there becomes yours.
            let who = b.travelers.compactMap { people[$0] }
            b.travelers = who.isEmpty && !b.travelers.isEmpty ? was?.travelers ?? (me.isEmpty ? [] : [me]) : who
            if let was {
                if !Self.mine(was, me) {
                    if !b.confirmation.isEmpty || !(b.details ?? [:]).isEmpty { bookingSecrets.insert(to) }
                    b.confirmation = was.confirmation
                    b.details = was.details
                    b.segments = was.segments
                }
                if Set(b.travelers) == Set(was.travelers) { b.travelers = was.travelers }
                if b.confirmation.isEmpty { b.confirmation = was.confirmation }
                if (b.details ?? [:]).isEmpty { b.details = was.details }
                if (b.segments ?? []).isEmpty { b.segments = was.segments }
                if !can.seeCosts { b.costCents = was.costCents }
                if b.costCents == was.costCents { b.currency = was.currency }
                for f in [\Booking.startTime, \.endTime, \.city, \.placeId, \.cancelBy] where blank(b[keyPath: f]) && blank(was[keyPath: f]) {
                    b[keyPath: f] = was[keyPath: f]
                }
            }
            want.bookings[to] = b
        }

        // Plans.
        want.items = [:]
        var wantFiles: [String: [Attachment]] = [:]
        for (id, i) in phone.items {
            guard let to = items[id] else { continue }
            let was = server.items[to]
            var i = i
            i.id = to
            i.placeId = i.placeId.flatMap { places[$0] }
            i.bookingId = i.bookingId.flatMap { bookings[$0] }
            i.votes = i.votes.compactMap { people[$0] }
            let extra = (i.attachments ?? []).filter { a in !(was?.attachments ?? []).contains { $0.id == a.id } && hasFile(a) }
            if !extra.isEmpty { wantFiles[to] = extra }
            i.attachments = extra.isEmpty ? was?.attachments : (was?.attachments ?? []) + extra
            if let was {
                i.createdBy = was.createdBy
                i.orderKey = was.orderKey
                // A vote is its voter's: only yours can differ.
                i.votes = was.votes.filter { $0 != me || i.votes.contains(me) } + (i.votes.contains(me) && !was.votes.contains(me) ? [me] : [])
                if !can.seeCosts { i.costCents = was.costCents }
                if i.costCents == was.costCents { i.currency = was.currency }
                for f in [\Item.notes, \.link, \.city, \.placeId, \.bookingId] where blank(i[keyPath: f]) && blank(was[keyPath: f]) {
                    i[keyPath: f] = was[keyPath: f]
                }
            } else {
                i.createdBy = me
            }
            want.items[to] = i
        }

        // Travel times set by hand, between plans that are still there. The rest the server works out.
        for (id, l) in phone.legs where l.source == .manual {
            let ends = id.split(separator: ">").compactMap { items[String($0)] }
            guard ends.count == 2 else { continue }
            let key = legKey(ends[0], ends[1])
            if let s = server.legs[key], s.source == .manual, s.mode == l.mode, s.minutes == l.minutes, blank(s.note) && blank(l.note) || s.note == l.note { continue }
            var l = l
            l.id = key
            l.simulated = nil
            want.legs[key] = l
        }
        // Your own rows on a plan.
        for f in phone.facts.values where people[f.member] == me && !me.isEmpty && !f.rows.isEmpty {
            guard let item = items[f.item] else { continue }
            let nf = Fact(item: item, member: me, rows: f.rows)
            if server.facts[nf.id]?.rows != nf.rows { want.facts[nf.id] = nf }
        }

        differences = Self.list(want, server, secrets: bookingSecrets)

        // Then what you aren't allowed to change goes back to how it is.
        target = want
        if !can.manageTrip { target.trip = server.trip }
        for (id, b) in server.bookings where want.bookings[id] == nil && !(can.editBookings && Self.mine(b, me)) { target.bookings[id] = b }
        if !can.editBookings {
            for id in want.bookings.keys { target.bookings[id] = server.bookings[id] }
        }
        if !can.deleteOthers {
            for (id, i) in server.items where want.items[id] == nil && i.createdBy != me { target.items[id] = i }
        }
        if !can.edit { // only looking, and voting if the trip lets you
            target = server
            if can.vote { for id in server.items.keys { if let i = want.items[id] { target.items[id]?.votes = i.votes } } }
            wantFiles = [:]
        }
        files = wantFiles.filter { target.items[$0.key] != nil }
        let allowed = Set(Self.list(target, server, secrets: []).map(\.key))
        blocked = differences.filter { !allowed.contains($0.key) }
    }

    // MARK: - Pieces

    private static func list(_ want: TripState, _ server: TripState, secrets: Set<String>) -> [Difference] {
        var out: [Difference] = []
        var trip: [String] = []
        if want.trip.name != server.trip.name { trip.append("name") }
        if want.trip.startDate != server.trip.startDate || want.trip.endDate != server.trip.endDate { trip.append("dates") }
        if want.trip.tz != server.trip.tz || (want.trip.dayZones ?? [:]) != (server.trip.dayZones ?? [:]) { trip.append("time zones") }
        if (want.trip.settings ?? [:]) != (server.trip.settings ?? [:]) { trip.append("settings") }
        if !trip.isEmpty { out.append(Difference(id: "trip", title: "The trip", side: .both, fields: trip)) }

        let movedPlaces = Set(want.places.keys.filter { id in server.places[id].map { differ(want.places[id]!, $0) } ?? false })
        var plans: [Difference] = []
        var told: Set<String> = [] // bookings a plan already speaks for
        for id in Set(want.items.keys).union(server.items.keys) {
            let a = want.items[id], b = server.items[id]
            let bookingId = (a ?? b)?.bookingId ?? ""
            guard let a, let b else {
                plans.append(Difference(id: "item:\(id)", title: (a ?? b)!.title, side: a == nil ? .serverOnly : .phoneOnly, phone: a, server: b))
                told.insert(bookingId)
                continue
            }
            var fields: [String] = []
            if a.title != b.title { fields.append("name") }
            if a.placeId != b.placeId || movedPlaces.contains(a.placeId ?? "") { fields.append("place") }
            if a.notes != b.notes { fields.append("notes") }
            if a.link != b.link { fields.append("link") }
            if a.costCents != b.costCents || a.currency != b.currency { fields.append("cost") }
            if a.kind != b.kind { fields.append("category") }
            if (a.attachments ?? []).map(\.id) != (b.attachments ?? []).map(\.id) { fields.append("files") }
            if a.votes != b.votes { fields.append("your vote") }
            if a.city != b.city { fields.append("city") }
            if a.locked != b.locked || a.status != b.status || a.role != b.role || a.padBefore != b.padBefore || a.padAfter != b.padAfter { fields.append("settings") }
            if want.facts.contains(where: { $0.value.item == id && server.facts[$0.key]?.rows != $0.value.rows }) { fields.append("your details") }
            if a.bookingId != b.bookingId || (!bookingId.isEmpty && want.bookings[bookingId] != server.bookings[bookingId]) {
                fields.append("booking")
                told.insert(bookingId)
            }
            let codes = secrets.contains(bookingId)
            if codes { told.insert(bookingId) }
            let d = Difference(id: "item:\(id)", title: a.title, side: .both, phone: a, server: b, fields: fields, hiddenCodes: codes)
            if d.moved || !fields.isEmpty || codes { plans.append(d) }
        }
        out += plans.sorted { x, y in
            let a = x.phone ?? x.server!, b = y.phone ?? y.server!
            return (a.day ?? "~", a.startMin ?? 0, a.title, a.id) < (b.day ?? "~", b.startMin ?? 0, b.title, b.id)
        }

        var stays: [Difference] = []
        for id in Set(want.bookings.keys).union(server.bookings.keys) where !told.contains(id) {
            let a = want.bookings[id], b = server.bookings[id]
            if a == b && !secrets.contains(id) { continue }
            var fields: [String] = []
            if let a, let b {
                if a.title != b.title { fields.append("name") }
                if (a.startDate, a.startTime, a.endDate, a.endTime) != (b.startDate, b.startTime, b.endDate, b.endTime) { fields.append("dates") }
                if a.travelers != b.travelers { fields.append("people") }
                if fields.isEmpty, a != b { fields.append("details") }
            }
            stays.append(Difference(id: "booking:\(id)", title: (a ?? b)!.title, side: a == nil ? .serverOnly : b == nil ? .phoneOnly : .both,
                                    fields: fields, hiddenCodes: secrets.contains(id)))
        }
        out += stays.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
        if want.legs != server.legs { out.append(Difference(id: "legs", title: "Travel times", side: .both, fields: ["set by hand"])) }
        return out
    }

    /// The people on a booking may see its codes and change it; on one with no names, that's everyone.
    private static func mine(_ b: Booking, _ me: String) -> Bool {
        b.isPrivate != true && (b.travelers.isEmpty || b.travelers.contains(me))
    }

    private static func differ(_ a: Place, _ b: Place) -> Bool {
        func disagree(_ x: String?, _ y: String?) -> Bool { !blank(x) && !blank(y) && fold(x!) != fold(y!) }
        if let g = a.gid, let h = b.gid, !g.isEmpty, !h.isEmpty { return g != h }
        return disagree(a.name, b.name) || disagree(a.address, b.address)
    }

    /// Pairs up entries, best evidence first: each rule gives an entry a key, and unpaired entries
    /// with equal keys belong together.
    private static func pair<T>(_ phone: [(String, T)], _ server: [(String, T)], by rules: [(T) -> String?]) -> [String: String] {
        var out: [String: String] = [:]
        var taken: Set<String> = []
        let phone = phone.sorted { $0.0 < $1.0 }, server = server.sorted { $0.0 < $1.0 }
        for rule in rules {
            var open: [String: [String]] = [:]
            for (id, x) in server.reversed() where !taken.contains(id) {
                if let k = rule(x), !k.isEmpty { open[k, default: []].append(id) }
            }
            for (id, x) in phone where out[id] == nil {
                guard let k = rule(x), let to = open[k]?.popLast() else { continue }
                out[id] = to
                taken.insert(to)
            }
        }
        return out
    }
}

extension CopyComparison.Difference {
    /// The same difference, found again.
    var key: String { "\(id)|\(side)|\(moved)|\(fields.joined(separator: ","))" }
}

private func blank(_ s: String?) -> Bool { s?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true }

private func fold(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private func firstName(_ s: String) -> String { fold(s).split(separator: " ").first.map(String.init) ?? "" }

/// Someone changed one of the copies while you were choosing.
public struct CopiesChanged: LocalizedError {
    public var errorDescription: String? { "The trip just changed on the server. Have another look, then choose." }
}

extension CopyComparison {
    public init(_ saved: LocalTrips.Saved, server: TripSnapshot, storage: LocalTrips) {
        self.init(phone: saved.state, phoneMe: saved.me, server: server) { a in
            FileManager.default.fileExists(atPath: storage.fileURL(trip: saved.id, attachment: a).path)
        }
    }

    /// Makes the server's copy say what the phone's says: `seen` is the comparison the person chose
    /// by, and nothing is sent if it isn't true any more. Returns what didn't make it, in sentences;
    /// when that's empty the phone's copy isn't needed any more.
    @MainActor
    public static func update(_ store: TripStore, to saved: LocalTrips.Saved, seen: CopyComparison, storage: LocalTrips) async throws -> [String] {
        let now = CopyComparison(saved, server: try await store.fresh(), storage: storage)
        guard now.differences == seen.differences else { throw CopiesChanged() }
        var target = now.target
        var problems: [String] = []
        for (id, files) in now.files {
            for a in files {
                do {
                    let data = try Data(contentsOf: storage.fileURL(trip: saved.id, attachment: a))
                    let there = try await store.upload(data, name: a.name, mime: a.mime)
                    let all = target.items[id]?.attachments
                    target.items[id]?.attachments = all?.map { $0.id == a.id ? there : $0 }
                } catch {
                    target.items[id]?.attachments?.removeAll { $0.id == a.id }
                    problems.append("Couldn't upload \(a.name): \(error.localizedDescription)")
                }
            }
        }
        let refused = try await store.replace(with: target)
        // The server has the last word on what it now says.
        let after = CopyComparison(saved, server: try await store.fresh(), storage: storage)
        let known = Set(now.blocked.map(\.id))
        let left = after.differences.filter { !known.contains($0.id) && !$0.onlyCodes }
        if problems.isEmpty, !left.isEmpty {
            problems.append("\(left.count) \(left.count == 1 ? "change wasn't" : "changes weren't") saved on the server"
                + (refused.first.map { " (\($0))" } ?? "") + ".")
        }
        return problems
    }
}
