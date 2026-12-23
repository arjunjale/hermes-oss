import Foundation
import HermesCore

/// Puts a trip from this phone on a Hermes server, so the people on it see it and every
/// edit live. Uses only what any trip creator may do: create the trip (you become its
/// admin), invite people by email, and send the plans as ordinary edits.
///
/// People join a server trip by invitation, so someone without an email can't come along:
/// they're left off, with their votes and their place on bookings. Travel times from Google
/// or AI aren't sent either; the server works those out again itself.
public enum Publish {
    public struct Result: Sendable {
        public var slug: String
        /// What didn't come along, in sentences ("Couldn't invite Maya: ...").
        public var notes: [String]
        /// Some plans or files didn't make it (people without an email don't count).
        public var incomplete = false
    }

    /// `me` is your member id on the local trip; `emails` maps other member ids to the
    /// address to invite them at. `files` gives the data of a local attachment, if it's here.
    @MainActor
    public static func trip(_ s: TripState, me: String, emails: [String: String], api: APIClient,
                            files: (Attachment) -> Data?, progress: @escaping (String) -> Void = { _ in }) async throws -> Result {
        var notes: [String] = []
        var incomplete = false
        let myName = s.member(me)?.name.trimmingCharacters(in: .whitespaces)
        progress("Creating the trip…")
        let slug = try await api.createTrip(name: s.trip.name, startDate: s.trip.startDate, endDate: s.trip.endDate,
                                            tz: s.trip.tz, myName: myName?.isEmpty == false ? myName : nil)
        let snap = try await api.tripState(slug)
        let myServerId = snap.me.memberId

        // People: you are the creator; others come along when they have an email.
        var ids: [String: String] = [:]
        if !me.isEmpty && !myServerId.isEmpty { ids[me] = myServerId }
        for m in s.members where m.id != me {
            let email = (emails[m.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !email.isEmpty else { continue }
            progress("Inviting \(m.name)…")
            do {
                try await api.invite(slug: slug, email: email, name: m.name, memberId: m.id)
                ids[m.id] = m.id
            } catch {
                notes.append("Couldn't invite \(m.name): \(error.localizedDescription)")
            }
        }
        let left = s.members.filter { ids[$0.id] == nil }.map(\.name)
        if !left.isEmpty {
            notes.append("Not on the live trip (no email): \(ListFormatter.localizedString(byJoining: left)). Invite them from Hermes on the web to add them.")
        }
        var mapped = remap(s, ids: ids)
        // No travelers means everyone: a booking whose people were all left off becomes yours, so
        // its codes don't go to the whole trip.
        for (k, b) in s.bookings where !b.travelers.isEmpty && mapped.bookings[k]?.travelers.isEmpty == true && !myServerId.isEmpty {
            mapped.bookings[k]?.travelers = [myServerId]
        }

        // Files on plans go up first, so the plans can point at them.
        var items = mapped.items
        let withFiles = items.values.filter { !($0.attachments ?? []).isEmpty }
        for it in withFiles {
            var kept: [Attachment] = []
            for a in it.attachments ?? [] {
                guard let data = files(a) else { continue } // it isn't on this phone either
                progress("Uploading \(a.name)…")
                do {
                    kept.append(try await api.upload(slug: slug, data: data, filename: a.name, mime: a.mime))
                } catch {
                    notes.append("Couldn't upload \(a.name): \(error.localizedDescription)")
                    incomplete = true
                }
            }
            items[it.id]?.attachments = kept.isEmpty ? nil : kept
        }

        // Everything else, as edits.
        var ops: [Op] = []
        func put<T: Encodable>(_ kind: EntityKind, _ id: String, _ value: T, drop: [String] = []) {
            var patch = JSONCoding.object(value)
            for k in ["id", "private"] + drop { patch[k] = nil }
            ops.append(Op(id: "o" + String(UInt64.random(in: 0..<UInt64(1) << 41), radix: 36), kind: kind, entity: id, patch: patch, delete: nil))
        }
        var tripPatch: JSONObject = [:]
        if let z = s.trip.dayZones, !z.isEmpty { tripPatch["dayZones"] = .object(JSONCoding.object(z)) }
        if let set = s.trip.settings, !set.isEmpty { tripPatch["settings"] = .object(set) }
        if !tripPatch.isEmpty, !snap.state.trip.id.isEmpty {
            ops.append(Op(id: "o" + String(UInt64.random(in: 0..<UInt64(1) << 41), radix: 36), kind: .trip, entity: snap.state.trip.id, patch: tripPatch, delete: nil))
        }
        if let mine = mapped.members.first(where: { $0.id == myServerId }) {
            // Only you can set your colour, and the server gave the people you invited theirs:
            // keep yours unless one of them already has it.
            var taken: Set<String> = []
            if ids.count > 1, let now = try? await api.tripState(slug) {
                taken = Set(now.state.members.filter { $0.id != myServerId }.map { $0.color.lowercased() })
            }
            put(.member, myServerId, mine, drop: taken.contains(mine.color.lowercased()) ? ["color"] : [])
        }
        for p in mapped.places.values { put(.place, p.id, p) }
        for b in mapped.bookings.values { put(.booking, b.id, b) }
        for it in items.values { put(.item, it.id, it, drop: ["createdBy"]) }
        let handSet = mapped.legs.values.filter { $0.source == .manual }
        for l in handSet { put(.leg, l.id, l, drop: ["simulated"]) }
        for f in mapped.facts.values where f.member == myServerId { put(.fact, f.id, f) }

        progress("Sending \(items.count) plans…")
        var refused: [String] = []
        for start in stride(from: 0, to: ops.count, by: 100) {
            let batch = Array(ops[start..<min(start + 100, ops.count)])
            let results = try await api.sendOps(slug, client: "publish", ops: batch)
            refused += results.compactMap(\.error)
        }
        if !refused.isEmpty {
            incomplete = true
            notes.append("\(refused.count) changes were refused by the server, e.g. “\(refused[0])”.")
        }
        return Result(slug: slug, notes: notes, incomplete: incomplete)
    }

    /// The trip with member ids moved to the server's: people not in `ids` are taken off
    /// votes, bookings and notes.
    static func remap(_ s: TripState, ids: [String: String]) -> TripState {
        var t = s
        t.members = s.members.compactMap { m in ids[m.id].map { Member(id: $0, name: m.name, color: m.color) } }
        for (k, it) in s.items {
            t.items[k]?.votes = it.votes.compactMap { ids[$0] }
            t.items[k]?.createdBy = ids[it.createdBy] ?? ""
        }
        for (k, b) in s.bookings { t.bookings[k]?.travelers = b.travelers.compactMap { ids[$0] } }
        t.facts = [:]
        for f in s.facts.values {
            guard let m = ids[f.member] else { continue }
            let nf = Fact(item: f.item, member: m, rows: f.rows)
            t.facts[nf.id] = nf
        }
        return t
    }
}
