import Foundation
import Testing
import HermesCore
@testable import HermesSync

private func trip(_ id: String = "t1") -> TripState {
    TripState(
        trip: Trip(id: id, name: "Lisbon", startDate: "2027-05-01", endDate: "2027-05-03", tz: "Europe/Lisbon"),
        members: [Member(id: "m1", name: "Ana", color: "#3b6cf6"), Member(id: "m2", name: "Ben", color: "#d9622b"),
                  Member(id: "m3", name: "Cleo", color: "#1f9d6b")],
        places: ["p1": Place(id: "p1", name: "Time Out Market", lat: 38.707, lng: -9.146, city: "Lisbon")],
        bookings: ["b1": Booking(id: "b1", type: .restaurant, title: "Dinner", confirmation: "XK42", startDate: "2027-05-01",
                                 startTime: "20:00", startTz: "Europe/Lisbon", endDate: "2027-05-01", endTz: "Europe/Lisbon",
                                 travelers: ["m1", "m2", "m3"])],
        items: [
            "i1": Item(id: "i1", kind: .food, title: "Market lunch", day: "2027-05-01", startMin: 780, durationMin: 90,
                       orderKey: "0001", placeId: "p1", status: .planned, votes: ["m2", "m3"], createdBy: "m1"),
            "i2": Item(id: "i2", kind: .food, title: "Dinner", day: "2027-05-01", startMin: 1200, durationMin: 120,
                       orderKey: "0002", bookingId: "b1", status: .booked, createdBy: "m2"),
            "i3": Item(id: "i3", kind: .sights, title: "Belém tower", orderKey: "0003", status: .idea, votes: ["m3"], createdBy: "m3"),
        ],
        legs: ["i1>i2": Leg(id: "i1>i2", mode: .walk, minutes: 25, source: .manual, note: "Along the river"),
               "i2>i1": Leg(id: "i2>i1", mode: .transit, minutes: 9, source: .google)]
    )
}

private func scratch() -> LocalTrips {
    LocalTrips(root: FileManager.default.temporaryDirectory.appending(path: "hermes-tests-\(UUID().uuidString)"))
}

@Suite @MainActor struct LocalTripTests {
    @Test func savesLoadsAndDeletes() throws {
        let storage = scratch()
        storage.save(LocalTrips.Saved(state: trip(), me: "m2"))
        let back = try #require(storage.load("t1"))
        #expect(back.state == trip())
        #expect(back.me == "m2")
        #expect(storage.all().map(\.id) == ["t1"])
        storage.delete("t1")
        #expect(storage.all().isEmpty)
    }

    @Test func editsAreSavedAndUndoable() throws {
        let storage = scratch()
        let store = TripStore(local: LocalTrips.Saved(state: trip(), me: "m1"), storage: storage)
        #expect(store.mode == .local && store.can.edit && !store.can.askAI)
        store.dispatch(.move(id: "i1", day: "2027-05-02", startMin: 600))
        store.saveNow()
        #expect(storage.load("t1")?.state.items["i1"]?.day == "2027-05-02")
        store.undo()
        store.saveNow()
        #expect(storage.load("t1")?.state.items["i1"]?.day == "2027-05-01")
        store.setMe("m3")
        #expect(storage.load("t1")?.me == "m3")
    }

    @Test func discardedTripsStayDeleted() {
        let storage = scratch()
        let store = TripStore(local: LocalTrips.Saved(state: trip(), me: "m1"), storage: storage)
        store.dispatch(.update(id: "i1") { $0.title = "Lunch" })
        store.discard()
        storage.delete("t1")
        store.stop() // the screen closing
        store.saveNow()
        #expect(storage.load("t1") == nil)
    }

    @Test func removingSomeoneTakesThemOffEverything() {
        let s = applyAction(trip(), .removeMember(id: "m3"))
        #expect(s.members.map(\.id) == ["m1", "m2"])
        #expect(s.items["i1"]?.votes == ["m2"])
        #expect(s.items["i3"]?.votes == [])
        #expect(s.bookings["b1"]?.travelers == ["m1", "m2"])
        let added = applyAction(s, .addMember(Member(id: "m4", name: "Dee", color: "#a43fd1")))
        #expect(added.members.last?.name == "Dee")
        #expect(applyAction(added, .addMember(Member(id: "m4", name: "Again", color: "#000000"))) == added)
    }

    @Test func hotelsComeAndGoOnTheirOwn() {
        let stay = Booking(id: "b9", type: .hotel, title: "Inn", startDate: "2027-05-01", startTz: "UTC", endDate: "2027-05-03", endTz: "UTC", placeId: "p9")
        let s = applyAction(trip(), .addStay(stay, place: Place(id: "p9", name: "Inn", city: "Rome")))
        #expect(s.bookings["b9"]?.title == "Inn")
        #expect(s.places["p9"]?.city == "Rome")
        #expect(applyAction(s, .deleteBooking(id: "b9")).bookings["b9"] == nil)
        #expect(diff(s, applyAction(s, .deleteBooking(id: "b9"))).map(\.kind) == [.booking])
    }

    @Test func deletingABookingKeepsItsPlanUnlocked() {
        var s = trip()
        let id = s.items.keys.sorted()[0]
        s.items[id]?.bookingId = "b1"
        s.items[id]?.locked = true
        s.items[id]?.status = .booked
        #expect(applyAction(s, .deleteBooking(id: "b1", cards: ["i2", "i3"])).items.keys.sorted() == ["i1", "i3"]) // i3 isn't one of its cards
        let after = applyAction(s, .deleteBooking(id: "b1"))
        #expect(after.items[id]?.bookingId == nil)
        #expect(after.items[id]?.locked == false)
        #expect(after.items[id]?.status != .booked)
        #expect(after.items.count == s.items.count)
    }

    @Test func aFlightThereAndBackIsOneEdit() throws {
        let store = TripStore(local: LocalTrips.Saved(state: trip(), me: "m1"), storage: scratch())
        let before = store.state
        func flight(_ number: String, _ from: String, _ to: String, _ day: String, _ dep: Int, _ arr: Int, in s: TripState) -> Journey {
            let a = airport(code: from)!, b = airport(code: to)!
            let seg = Seg(id: 1, number: number, from: End(name: a.label, tz: a.tz, date: day, min: dep), to: End(name: b.label, tz: b.tz, date: day, min: arr))
            return journey(Booking(id: newID("b"), type: .flight, title: "", startDate: "", startTz: "", endDate: "", endTz: "", travelers: ["m1"]),
                           segs: settled([seg]), in: s, me: "m1", newID: newID, orderKey: newOrderKey())
        }
        let out = flight("TP 1", "LHR", "LIS", "2027-05-01", 600, 760, in: before)
        let back = flight("TP 2", "LIS", "LHR", "2027-05-03", 900, 1060, in: before)
        store.dispatch(.saveJourneys([out, back]))
        #expect(store.state.bookings.count == before.bookings.count + 2 && store.state.items.count == before.items.count + 2)
        #expect(store.state.items[out.item.id]?.day == "2027-05-01" && store.state.items[back.item.id]?.day == "2027-05-03")
        #expect(store.state.places[out.item.placeId ?? ""]?.name == "Lisbon (LIS)")
        store.undo()
        #expect(store.state == before)
        store.redo()
        store.dispatch(.deleteBooking(id: out.booking.id, cards: [out.item.id]))
        #expect(store.state.items[out.item.id] == nil && store.state.items[back.item.id] != nil)
    }

    @Test func filesKeepTheirShaAsId() throws {
        let storage = scratch()
        let a = try storage.addFile(trip: "t1", data: Data("hello".utf8), name: "note.txt", mime: "text/plain", by: "m1")
        #expect(a.id == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        #expect(try Data(contentsOf: storage.fileURL(trip: "t1", attachment: a)) == Data("hello".utf8))
        storage.delete("t1")
        #expect(!FileManager.default.fileExists(atPath: storage.fileURL(trip: "t1", attachment: a).path))
    }

    @Test func publishingMovesPeopleToTheirServerIds() {
        // You (m1) became the server's "mZ"; Ben was invited under his own id; Cleo had no email.
        let s = Publish.remap(trip(), ids: ["m1": "mZ", "m2": "m2"])
        #expect(s.members.map(\.id) == ["mZ", "m2"])
        #expect(s.items["i1"]?.votes == ["m2"])
        #expect(s.items["i3"]?.votes == [])
        #expect(s.items["i1"]?.createdBy == "mZ")
        #expect(s.bookings["b1"]?.travelers == ["mZ", "m2"])
    }
}

/// Against a running dev server: `HERMES_TEST_SERVER=http://localhost:8100 swift test`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] != nil))
@MainActor
struct LivePublishTests {
    let api = APIClient(config: ServerConfig(baseURL: URL(string: ProcessInfo.processInfo.environment["HERMES_TEST_SERVER"] ?? "http://localhost:8100")!))

    @Test func aPhoneTripGoesLive() async throws {
        var s = trip()
        s.trip.name = "Publish test \(Int.random(in: 0..<1_000_000))"
        s.items["i1"]?.attachments = [Attachment(id: "x", name: "menu.txt", mime: "text/plain", size: 4, addedBy: "m1", addedAt: "")]
        s.members[0].color = "#d9622b" // the colour the server gives the first person invited
        let r = try await Publish.trip(s, me: "m1", emails: ["m2": "ben@example.com"], api: api,
                                       files: { _ in Data("menu".utf8) })
        let live = try await api.tripState(r.slug)
        let state = live.state
        #expect(state.trip.name == s.trip.name)
        #expect(Set(state.members.map(\.name)) == ["Ana", "Ben"])
        #expect(Set(state.members.map(\.color)).count == 2) // Ana doesn't take Ben's colour
        #expect(state.items.count == 3)
        #expect(state.items["i1"]?.placeId == "p1")
        #expect(state.items["i1"]?.votes == ["m2"])
        #expect(state.items["i1"]?.attachments?.first?.name == "menu.txt")
        #expect(state.bookings["b1"]?.travelers.count == 2)
        #expect(state.bookings["b1"]?.confirmation == "XK42")
        #expect(state.legs["i1>i2"]?.minutes == 25)
        #expect(r.notes.count == 1) // Cleo had no email
        #expect(r.notes.first?.contains("Cleo") == true)
    }
}
