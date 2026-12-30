import Foundation
import Testing
import HermesCore
@testable import HermesSync

private func sample() -> TripState {
    TripState(
        trip: Trip(id: "t1", name: "Test", startDate: "2027-03-20", endDate: "2027-03-22", tz: "Asia/Tokyo"),
        members: [Member(id: "m1", name: "Sam", color: "#3b6cf6")],
        items: [
            "i1": Item(id: "i1", kind: .food, title: "Ramen", day: "2027-03-20", startMin: 720, durationMin: 60,
                       orderKey: "a", status: .planned, createdBy: "m1"),
        ]
    )
}

@Suite struct DiffTests {
    @Test func moveSendsOnlyChangedFields() throws {
        let s = sample()
        let next = applyAction(s, .move(id: "i1", day: "2027-03-21", startMin: 780))
        let changes = diff(s, next)
        #expect(changes.count == 1)
        let op = try #require(toOp(changes[0]))
        #expect(op.kind == .item && op.entity == "i1")
        #expect(op.patch == ["day": "2027-03-21", "startMin": 780])
    }

    @Test func unscheduleRemovesDayAndTime() throws {
        let s = sample()
        let next = applyAction(s, .unschedule(id: "i1"))
        let op = try #require(toOp(diff(s, next)[0]))
        #expect(op.patch?["day"] == .null)
        #expect(op.patch?["startMin"] == .null)
        #expect(op.patch?["status"] == "idea")
    }

    @Test func lockedPlansDontMove() {
        var s = sample()
        s.items["i1"]?.locked = true
        #expect(applyAction(s, .move(id: "i1", day: "2027-03-21", startMin: 0)) == s)
        #expect(applyAction(s, .delete(id: "i1")) == s)
    }

    @Test func deleteIsAnOp() throws {
        let s = sample()
        let op = try #require(toOp(diff(s, applyAction(s, .delete(id: "i1")))[0]))
        #expect(op.delete == true)
    }

    @Test func addSendsWholeEntity() throws {
        let s = sample()
        let item = Item(id: "i2", kind: .sights, title: "Tower", orderKey: "b", createdBy: "m1")
        let place = Place(id: "p1", name: "Tokyo Tower", lat: 35.65, lng: 139.74, city: "Tokyo")
        let changes = diff(s, applyAction(s, .add(item: item, place: place)))
        #expect(Set(changes.map(\.kind)) == [.item, .place])
        let op = try #require(changes.first { $0.kind == .item }.flatMap(toOp))
        #expect(op.patch?["title"] == "Tower")
        #expect(op.patch?["day"] == nil) // an idea has no day; the key is left out
    }

    @Test func setEntityRoundTrips() {
        let s = sample()
        let obj = entityJSON(s, .item, "i1")
        var moved = obj!
        moved["title"] = "Soba"
        let next = setEntity(s, .item, "i1", moved)
        #expect(next.items["i1"]?.title == "Soba")
        #expect(setEntity(next, .item, "i1", nil).items["i1"] == nil)
    }

    @Test func queuedOpsReapply() throws {
        let s = sample()
        let next = applyAction(s, .move(id: "i1", day: "2027-03-22", startMin: 600))
        let ops = diff(s, next).compactMap(toOp)
        #expect(TripStore.applyQueued(ops, to: s) == next)
    }
}

@Suite struct SSETests {
    @Test func parsesEvents() {
        let text = ": hi\nevent: put\nid: 7\ndata: {\"a\":1}\n\nevent: ping\ndata: {}\n\n"
        var p = SSEParser()
        var out: [ServerEvent] = []
        for b in Array(text.utf8) { if let e = p.feed(b) { out.append(e) } }
        #expect(out == [ServerEvent(name: "put", id: 7, data: "{\"a\":1}"), ServerEvent(name: "ping", id: nil, data: "{}")])
    }
}

/// Against a running dev server: `HERMES_TEST_SERVER=http://localhost:8100 swift test`.
/// Needs the demo trip (`hermes import demo`) and HERMES_DEV_EMAIL set on the server.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] != nil))
@MainActor
struct LiveServerTests {
    let api = APIClient(config: ServerConfig(baseURL: URL(string: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] ?? "http://localhost:8100")!))

    @Test func editsReachOtherClients() async throws {
        let me = try await api.me()
        let slug = try #require((me.trips.first { $0.plans > 20 } ?? me.trips.first)?.slug) // the demo trip
        let a = TripStore(api: api, slug: slug)
        let b = TripStore(api: api, slug: slug)
        await a.start()
        await b.start()
        try await waitUntil { a.conn == .live && b.conn == .live }

        let item = try #require(a.state.items.values.first { $0.isScheduled && !$0.locked })
        let original = item.title
        let title = "Sync test \(Int.random(in: 0..<10_000))"
        a.dispatch(.update(id: item.id) { $0.title = title })
        try await waitUntil { b.state.items[item.id]?.title == title }

        a.undo()
        try await waitUntil { b.state.items[item.id]?.title == original }
        let fresh = try await api.tripState(slug)
        #expect(fresh.state.items[item.id]?.title == original)
        a.stop()
        b.stop()
    }

    @Test func aFlightReachesOtherClientsWhole() async throws {
        let me = try await api.me()
        let slug = try #require((me.trips.first { $0.plans > 20 } ?? me.trips.first)?.slug)
        let a = TripStore(api: api, slug: slug), b = TripStore(api: api, slug: slug)
        await a.start()
        await b.start()
        try await waitUntil { a.conn == .live && b.conn == .live }

        let day = a.state.trip.startDate
        var seg = Seg(id: 1, number: "BA 117", from: End(name: "London Heathrow (LHR)", tz: "Europe/London", date: day, min: 505),
                      to: End(name: "New York Kennedy (JFK)", tz: "America/New_York", date: day, min: 675))
        let made = journey(Booking(id: newID("b"), type: .flight, title: "", confirmation: "TEST12", startDate: "", startTz: "", endDate: "", endTz: "",
                                   travelers: [a.memberId], details: ["Seat": "12A"]),
                           segs: settled([seg]), in: a.state, me: a.memberId, newID: newID, orderKey: newOrderKey())
        a.dispatch(.saveJourneys([made]))
        try await waitUntil { b.state.bookings[made.booking.id] != nil && b.state.items[made.item.id] != nil && b.state.places[made.item.placeId ?? ""] != nil }
        #expect(b.state.bookings[made.booking.id] == made.booking)
        #expect(b.state.items[made.item.id] == made.item)

        // Changed there, it changes here.
        seg.to.min = 700
        let old = try #require(b.state.bookings[made.booking.id])
        b.dispatch(.saveJourneys([journey(old, segs: settled([seg]), in: b.state, me: b.memberId, newID: newID, orderKey: newOrderKey())]))
        try await waitUntil { a.state.bookings[made.booking.id]?.endTime == "11:40" }
        #expect(a.state.bookings[made.booking.id]?.confirmation == "TEST12" && a.state.bookings[made.booking.id]?.details == ["Seat": "12A"])

        a.dispatch(.deleteBooking(id: made.booking.id, cards: [made.item.id]))
        try await waitUntil { b.state.bookings[made.booking.id] == nil && b.state.items[made.item.id] == nil }
        let fresh = try await api.tripState(slug)
        #expect(fresh.state.bookings[made.booking.id] == nil && fresh.state.items[made.item.id] == nil)
        a.stop()
        b.stop()
    }

    func waitUntil(_ cond: @MainActor () -> Bool, timeout: Double = 10) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !cond() {
            if Date() > end { Issue.record("timed out"); return }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
