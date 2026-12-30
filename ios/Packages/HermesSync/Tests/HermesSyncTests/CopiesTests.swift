import Foundation
import Testing
import HermesCore
@testable import HermesSync

private let me = "m1"

private func trip() -> TripState {
    TripState(
        trip: Trip(id: "srv1", name: "Lisbon", startDate: "2027-05-01", endDate: "2027-05-04", tz: "Europe/Lisbon"),
        members: [Member(id: "m1", name: "Ana", color: "#3b6cf6"), Member(id: "m2", name: "Ben", color: "#d9622b")],
        places: ["p1": Place(id: "p1", name: "Time Out Market", lat: 38.7, lng: -9.1, city: "Lisbon")],
        bookings: [
            "b1": Booking(id: "b1", type: .hotel, title: "Memmo", confirmation: "ABC", startDate: "2027-05-01", startTz: "Europe/Lisbon",
                          endDate: "2027-05-04", endTz: "Europe/Lisbon", travelers: [], details: ["Door": "1234"]),
            "b2": Booking(id: "b2", type: .flight, title: "Ben's flight", startDate: "2027-05-01", startTz: "Europe/Lisbon",
                          endDate: "2027-05-01", endTz: "Europe/Lisbon", travelers: ["m2"], isPrivate: true)],
        items: [
            "i1": Item(id: "i1", kind: .food, title: "Lunch", day: "2027-05-01", startMin: 780, durationMin: 90, orderKey: "1", placeId: "p1", status: .planned, votes: ["m2"], createdBy: "m2"),
            "i2": Item(id: "i2", kind: .sights, title: "Castle", day: "2027-05-02", startMin: 600, durationMin: 60, orderKey: "2", status: .planned, createdBy: "m1"),
            "i3": Item(id: "i3", kind: .food, title: "Pastries", durationMin: 60, orderKey: "3", createdBy: "m2")],
        legs: ["i1>i2": Leg(id: "i1>i2", mode: .walk, minutes: 20, source: .google)])
}

private func onServer(_ s: TripState, can: Caps = .local) -> TripSnapshot {
    TripSnapshot(state: s, me: TripMe(email: "ana@example.com", memberId: me, role: "member", can: can), seq: 1, slug: "lisbon-2027")
}

/// The phone's copy: the same plans under a trip id of its own.
private func onPhone(_ change: (inout TripState) -> Void = { _ in }) -> TripState {
    var s = trip()
    s.trip.id = "tlocal"
    change(&s)
    return s
}

private func compare(_ phone: TripState, _ server: TripState = trip(), can: Caps = .local) -> CopyComparison {
    CopyComparison(phone: phone, phoneMe: me, server: onServer(server, can: can))
}

private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "hermes-tests-\(UUID().uuidString)") }

@Suite struct CopiesTests {
    @Test func knowsACopyWhenItSeesOne() {
        #expect(CopyComparison.related(onPhone(), trip()))
        // Renamed, or typed in twice.
        #expect(CopyComparison.related(onPhone { $0.trip.name = "Portugal" }, trip()))
        #expect(CopyComparison.related(onPhone { $0.items = [:] }, trip()))
        #expect(CopyComparison.related(onPhone { $0.trip.startDate = "2027-06-01"; $0.trip.endDate = "2027-06-04" }, trip()))
        // Another trip: another name, or next year's with other plans.
        #expect(!CopyComparison.related(onPhone { $0.trip.name = "Porto"; $0.items = [:] }, trip()))
        #expect(!CopyComparison.related(onPhone { $0.trip.startDate = "2028-05-01"; $0.trip.endDate = "2028-05-04"; $0.items = [:] }, trip()))
    }

    @Test func aPlainCopyIsTheSame() throws {
        #expect(compare(onPhone()).same)
        #expect(compare(onPhone()).target == trip())
        // Through a file: codes and files stay out of it, and that isn't a difference.
        let file = try TripFile.read(TripFile.write(trip(), includePrivate: false)).state
        var server = trip()
        server.items["i1"]?.attachments = [Attachment(id: "sha", name: "menu.pdf", mime: "application/pdf", size: 1, addedBy: "m2", addedAt: "")]
        server.legs["i1>i2"]?.minutes = 25 // the server's own travel times come and go
        let c = compare(file, server)
        #expect(c.differences == [] && c.same)
        #expect(c.target == server)
    }

    @Test func aTripTypedInTwiceIsTheSame() {
        // Other ids throughout, as when each side imported it.
        let phone = onPhone { s in
            s.members = [Member(id: "x1", name: "ana", color: "#000000"), Member(id: "x2", name: "Ben Lopes", color: "#000000")]
            s.places = ["q": { var p = s.places["p1"]!; p.id = "q"; p.lat = nil; p.lng = nil; return p }()]
            s.bookings = ["c1": { var b = s.bookings["b1"]!; b.id = "c1"; return b }(), "c2": { var b = s.bookings["b2"]!; b.id = "c2"; b.travelers = ["x2"]; return b }()]
            s.items = Dictionary(uniqueKeysWithValues: s.items.values.map { i in
                var i = i
                i.id = "z" + i.id
                if i.placeId != nil { i.placeId = "q" }
                i.votes = i.votes.map { $0 == "m2" ? "x2" : "x1" }
                return (i.id, i)
            })
            s.legs = [:]
        }
        let c = CopyComparison(phone: phone, phoneMe: "x1", server: onServer(trip()))
        #expect(c.differences == [] && c.peopleOnlyHere == [])
        #expect(c.target == trip())
    }

    @Test func listsWhatDiffers() throws {
        let c = compare(onPhone { s in
            s.items["i1"]?.day = "2027-05-02"
            s.items["i1"]?.notes = "Go early"
            s.items["i2"] = nil
            s.items["i9"] = Item(id: "i9", kind: .nightlife, title: "Fado", day: "2027-05-03", startMin: 1260, durationMin: 90, orderKey: "9", status: .planned, votes: ["m1"], createdBy: "m1")
            s.trip.endDate = "2027-05-05"
        })
        #expect(c.differences.map(\.title) == ["The trip", "Castle", "Lunch", "Fado"])
        #expect(c.differences.map(\.side) == [.both, .serverOnly, .both, .phoneOnly])
        #expect(c.differences[0].fields == ["dates"])
        #expect(c.differences[2].moved && c.differences[2].fields == ["notes"])
        #expect(!c.same && c.blocked.isEmpty)
        // The phone's version, in the server's trip.
        #expect(c.target.trip.id == "srv1" && c.target.trip.endDate == "2027-05-05")
        #expect(c.target.items["i2"] == nil && c.target.items["i9"]?.createdBy == me)
        #expect(c.target.items["i1"]?.createdBy == "m2" && c.target.items["i1"]?.votes == ["m2"])
        #expect(c.target.bookings == trip().bookings && c.target.legs == trip().legs)
    }

    @Test func neverSendsWhatIsntYours() {
        let c = compare(onPhone { s in
            s.items["i1"]?.votes = ["m1"] // Ben's vote is Ben's
            s.bookings["b2"]?.confirmation = "BEN1" // and so is his code
            s.bookings["b1"]?.confirmation = ""
            s.bookings["b1"]?.details = nil
            s.facts = ["i1~m2": Fact(item: "i1", member: "m2", rows: ["Seat": "4A"])]
        })
        #expect(c.differences.map(\.title) == ["Lunch", "Ben's flight"])
        #expect(c.differences[0].fields == ["your vote"])
        #expect(c.target.items["i1"]?.votes == ["m2", "m1"])
        #expect(c.target.bookings == trip().bookings && c.target.facts.isEmpty)
        #expect(c.differences[1].onlyCodes)
        #expect(c.blocked.map(\.title) == ["Ben's flight"] && c.canSend)
    }

    @Test func codesTheServerHidesAreToldApartFromChanges() {
        func flight(_ s: inout TripState) { s.items["f"] = Item(id: "f", kind: .transit, title: "Ben lands", day: "2027-05-01", startMin: 540, durationMin: 30, orderKey: "0", bookingId: "b2", createdBy: "m2") }
        var server = trip()
        flight(&server)
        // Only the code: nothing to send.
        var c = compare(onPhone { flight(&$0); $0.bookings["b2"]?.confirmation = "BEN1" }, server)
        #expect(c.differences.map(\.title) == ["Ben lands"] && c.differences[0].onlyCodes && !c.canSend && !c.same)
        // The plan was moved too: that part can be sent.
        c = compare(onPhone { flight(&$0); $0.bookings["b2"]?.confirmation = "BEN1"; $0.items["f"]?.startMin = 600 }, server)
        #expect(c.differences.count == 1 && c.differences[0].hiddenCodes && !c.differences[0].onlyCodes)
        #expect(c.blocked.isEmpty && c.target.items["f"]?.startMin == 600 && c.target.bookings == server.bookings)
    }

    @Test func keepsWhatYouMayNotChange() {
        var can = Caps.local
        can.deleteOthers = false; can.manageTrip = false; can.editBookings = false
        let c = compare(onPhone { s in
            s.trip.name = "Lisboa"
            s.items["i1"] = nil // Ben added it
            s.items["i2"] = nil // you did
            s.bookings["b1"]?.title = "Memmo Alfama"
        }, can: can)
        #expect(c.differences.count == 4)
        #expect(Set(c.blocked.map(\.title)) == ["The trip", "Lunch", "Memmo Alfama"])
        #expect(c.target.trip == trip().trip && c.target.bookings == trip().bookings)
        #expect(Set(c.target.items.keys) == ["i1", "i3"])
    }

    @Test func onlyLookingMeansNothingToSend() {
        var can = Caps()
        can.vote = true
        let phone = onPhone { s in
            s.trip.name = "Lisboa"
            s.items["i1"]?.startMin = 800
            s.items["i2"]?.votes = ["m1"]
            s.items["i3"]?.attachments = [Attachment(id: "f", name: "a.pdf", mime: "application/pdf", size: 1, addedBy: "m1", addedAt: "")]
            s.items["i9"] = Item(id: "i9", kind: .food, title: "Extra", durationMin: 60, orderKey: "9", createdBy: "m1")
        }
        // Voting alone is allowed when the trip says so.
        var c = compare(phone, can: can)
        #expect(c.canSend && c.files.isEmpty)
        #expect(diff(trip(), c.target).map(\.id) == ["i2"])
        can.vote = false
        c = compare(phone, can: can)
        #expect(!c.canSend && c.target == trip() && c.differences.count == 5)
    }

    @Test func aBookingForPeopleWhoArentThereDoesntBecomeEveryones() {
        let c = compare(onPhone { s in
            s.members.append(Member(id: "m3", name: "Cy", color: "#111111"))
            s.bookings["b3"] = Booking(id: "b3", type: .flight, title: "Cy's flight", confirmation: "CY", startDate: "2027-05-01", startTz: "UTC",
                                       endDate: "2027-05-01", endTz: "UTC", travelers: ["m3"])
        })
        #expect(c.peopleOnlyHere == ["Cy"] && !c.same)
        #expect(c.target.bookings["b3"]?.travelers == [me])
    }

    @Test func sameIdOtherPlan() {
        // Both files numbered their plans, differently.
        let c = compare(onPhone { s in
            let lunch = s.items["i1"]!, castle = s.items["i2"]!
            s.items["i1"] = { var i = castle; i.id = "i1"; return i }()
            s.items["i2"] = { var i = lunch; i.id = "i2"; return i }()
        })
        #expect(c.differences == [])
    }

    @Test func savingWithoutAChangeKeepsTheDate() throws {
        let local = LocalTrips(root: folder())
        let then = Date(timeIntervalSince1970: 1_000_000)
        local.save(.init(state: onPhone(), me: me, modified: then))
        local.save(.init(state: onPhone(), me: me))
        #expect(local.load("tlocal")?.modified == then)
        local.save(.init(state: onPhone { $0.trip.name = "Lisboa" }, me: me))
        #expect(try #require(local.load("tlocal")?.modified) > then)
    }
}

/// Settling two copies with a real server (HERMES_TEST_SERVER, as in LiveServerTests).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] != nil)) @MainActor struct CopiesServerTests {
    private let api = APIClient(config: ServerConfig(baseURL: URL(string: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] ?? "http://localhost:1")!))

    /// A phone trip put on the server, the phone's copy still here, with a file.
    private func both() async throws -> (LocalTrips, LocalTrips.Saved, TripStore, TripCache) {
        let root = folder()
        let local = LocalTrips(root: root), cache = TripCache(server: api.config, root: root)
        var s = onPhone { $0.trip.name = "Copies \(UUID().uuidString.prefix(8))"; $0.bookings["b2"] = nil; $0.members.removeLast(); $0.items["i1"]?.votes = [] }
        s.trip.id = newID("t")
        let out = try await Publish.trip(s, me: me, emails: [:], api: api, files: { _ in nil })
        let a = try local.addFile(trip: s.trip.id, data: Data("map".utf8), name: "map.txt", mime: "text/plain", by: me)
        s.items["i2"]?.attachments = [a]
        let saved = LocalTrips.Saved(state: s, me: me)
        local.save(saved)
        #expect(try await cache.update(out.slug, from: api))
        return (local, saved, TripStore(api: api, slug: out.slug, cache: cache), cache)
    }

    @Test func thePhonesVersionReplacesTheServers() async throws {
        var (local, saved, store, cache) = try await both()
        #expect(CopyComparison(saved, server: try await store.fresh(), storage: local).differences.map(\.fields) == [["files"]])
        // Each side goes its own way.
        store.dispatch(.move(id: "i1", day: "2027-05-03", startMin: 600))
        store.dispatch(.add(item: Item(id: "n1", kind: .sights, title: "Only there", durationMin: 60, orderKey: "z")))
        saved.state.items["i1"]?.title = "Late lunch"
        for n in 0..<130 { saved.state.items["x\(n)"] = Item(id: "x\(n)", kind: .sights, title: "Stop \(n)", day: "2027-05-02", startMin: 600, durationMin: 30, orderKey: "x") }
        local.save(saved)
        let before = try await store.fresh()
        let seen = CopyComparison(saved, server: before, storage: local)
        #expect(seen.differences.count == 133)
        #expect(try await CopyComparison.update(store, to: saved, seen: seen, storage: local) == [])
        let there = try await api.tripState(store.slug).state
        #expect(there.items["i1"]?.title == "Late lunch" && there.items["i1"]?.day == "2027-05-01")
        #expect(there.items["n1"] == nil && there.items["x129"] != nil)
        let file = try #require(there.items["i2"]?.attachments?.first)
        #expect(try await api.file(slug: store.slug, sha: file.id) == Data("map".utf8))
        #expect(CopyComparison(saved, server: try #require(cache.load(slug: store.slug)), storage: local).same)
        // One Undo puts the server's version back.
        store.undo()
        #expect(try await store.fresh().state.items == before.state.items)
    }

    /// Sends overlap when you keep editing on a slow connection; none of the edits may get lost.
    @Test func editsMadeDuringASlowSendArrive() async throws {
        let slug = try await api.createTrip(name: "Slow \(UInt32.random(in: 0..<999_999))", startDate: "2027-05-01", endDate: "2027-05-03", tz: "UTC", myName: "Ana")
        let store = TripStore(api: api, slug: slug, cache: TripCache(server: api.config, root: folder()))
        _ = try await store.fresh()
        for (id, wait) in [("a", 100), ("b", 310), ("c", 800)] {
            store.dispatch(.add(item: Item(id: id, kind: .sights, title: id, durationMin: 60, orderKey: id)))
            try await Task.sleep(for: .milliseconds(wait))
        }
        _ = try await store.fresh()
        #expect(try await api.tripState(slug).state.items.keys.sorted() == ["a", "b", "c"])
    }

    @Test func nothingIsSentWhenTheServersCopyJustChanged() async throws {
        let (local, saved, store, _) = try await both()
        let seen = CopyComparison(saved, server: try await store.fresh(), storage: local)
        _ = try await api.sendOps(store.slug, client: "ben", ops: [Op(id: "o1", kind: .item, entity: "i1", patch: ["title": "Ben's lunch"], delete: nil)])
        await #expect(throws: CopiesChanged.self) { _ = try await CopyComparison.update(store, to: saved, seen: seen, storage: local) }
        #expect(try await api.tripState(store.slug).state.items["i1"]?.title == "Ben's lunch")
    }
}
