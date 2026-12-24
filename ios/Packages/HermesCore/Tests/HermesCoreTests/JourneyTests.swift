// Port of design/src/journey.test.ts.
import Foundation
import Testing
@testable import HermesCore

private func end(_ name: String, _ tz: String, _ date: String, _ hhmm: String) -> End {
    End(name: name, tz: tz, place: nil, date: date, min: parseTime(hhmm))
}

private let LA = "America/Los_Angeles", NY = "America/New_York", LDN = "Europe/London"
// SFO 11:03 -> JFK 19:39, then JFK 21:10 -> LHR 09:30 next day (the JetBlue / Expedia email).
private let sfoLhr: [Seg] = [
    Seg(id: 1, number: "B6 416", from: end("San Francisco (SFO)", LA, "2027-02-05", "11:03"), to: end("New York (JFK)", NY, "2027-02-05", "19:39")),
    Seg(id: 2, number: "B6 7", from: end("New York (JFK)", NY, "2027-02-05", "21:10"), to: end("London Heathrow (LHR)", LDN, "2027-02-06", "09:30")),
]
private let londonDays = ["2027-02-06", "2027-02-07", "2027-02-08"]
private func london(_ dayZones: [String: String]? = nil) -> TripState {
    TripState(trip: Trip(id: "t", name: "London", startDate: "2027-02-06", endDate: "2027-02-08", tz: LDN, dayZones: dayZones))
}

/// A flight booking with no times of its own, then the journey's fields applied.
private func booking(_ id: String, _ title: String, _ fields: JourneyFields) -> Booking {
    var b = Booking(id: id, type: .flight, title: title, startDate: "", startTz: "", endDate: "", endTz: "")
    b.apply(fields)
    return b
}

@Suite("journeys with connections") struct JourneyConnectionTests {
    @Test func landsOnceAtTheFinalAirportInTripTime() {
        #expect(placeJourney(sfoLhr, london(), days: londonDays) == Slot(day: "2027-02-06", start: 9 * 60 + 30, dur: 45, how: .lands))
    }

    @Test func worksOutTheLayoverAcrossZones() {
        #expect(layovers(sfoLhr) == [91])
    }

    @Test func goesHomeAsADeparture() {
        let home = [Seg(id: 3, number: "BA 287", from: end("London Heathrow (LHR)", LDN, "2027-02-08", "14:00"),
                        to: end("San Francisco (SFO)", LA, "2027-02-08", "17:00"))]
        #expect(placeJourney(home, london(), days: londonDays) == Slot(day: "2027-02-08", start: 14 * 60, dur: 60, how: .departs))
    }

    @Test func showsAShortRideAsOneBlock() {
        let eurostar = [Seg(id: 4, number: "9014", from: end("London St Pancras", LDN, "2027-02-07", "08:01"),
                            to: end("Paris Nord", "Europe/Paris", "2027-02-07", "11:20"))]
        // Local clocks: leaves London 08:01, lands in Paris 11:20; the block spans the two.
        #expect(placeJourney(eurostar, london(), days: londonDays) == Slot(day: "2027-02-07", start: 8 * 60 + 1, dur: 199, how: .ride))
    }

    @Test func isUnplannedWhenNeitherEndIsInTheTrip() {
        #expect(placeJourney(sfoLhr, london(), days: ["2027-03-01"]) == nil)
    }

    @Test func shortensNamesToCodes() {
        #expect(shortName("London Heathrow (LHR)") == "LHR")
        #expect(shortName("Heathrow Airport") == "Heathrow")
    }
}

@Suite("editing a saved journey") struct EditingJourneyTests {
    @Test func roundTripsLegsThroughABooking() {
        let b = booking("b1", "x", bookingFromSegs(sfoLhr))
        #expect(b.startTime == "11:03")
        #expect(b.endDate == "2027-02-06")
        #expect(b.endTz == LDN)
        let back = segsFromBooking(b)
        #expect(back.map(\.number) == ["B6 416", "B6 7"])
        #expect(back.map(\.from.name) == ["San Francisco (SFO)", "New York (JFK)"])
        #expect(back.map(\.from.min) == [11 * 60 + 3, 21 * 60 + 10])
        #expect(back.map(\.to.tz) == [NY, LDN])
    }

    @Test func readsAnOldBookingWithoutLegsAsOneLeg() throws {
        let old = Booking(id: "b2", type: .flight, title: "JL 1", startDate: "2027-03-19", startTime: "09:20", startTz: LA,
                          endDate: "2027-03-20", endTime: "13:05", endTz: "Asia/Tokyo")
        let g = try #require(segsFromBooking(old).first)
        #expect(g.from.date == "2027-03-19")
        #expect(g.from.min == 9 * 60 + 20)
        #expect(g.to.tz == "Asia/Tokyo")
        #expect(g.to.min == 13 * 60 + 5)
    }
}

@Suite("flying out on one trip day and landing on the next") struct DepartsAndLandsTests {
    // The London trip starts Friday 5 Feb: the SFO departure is on the board too.
    let trip = TripState(
        trip: Trip(id: "t", name: "London", startDate: "2027-02-05", endDate: "2027-02-11", tz: LDN),
        bookings: ["b": booking("b", "JetBlue", bookingFromSegs(sfoLhr))]
    )
    let days = ["2027-02-05", "2027-02-06", "2027-02-07"]

    @Test func showsADepartsCardInPacificTimeAndALandsCardInLondonTime() {
        #expect(journeySlots(sfoLhr, trip, days: days) == [
            Slot(day: "2027-02-05", start: 11 * 60 + 3, dur: 45, how: .departs),
            Slot(day: "2027-02-06", start: 9 * 60 + 30, dur: 45, how: .lands),
        ])
    }
}

@Suite("placing a journey before it is saved") struct UnsavedJourneyTests {
    @Test func letsItsOwnLandingSetTheZoneOfTheDayItLandsOn() {
        // A Tokyo trip with no bookings: Tokyo 22:00 on 22 Mar to London 05:00 on 23 Mar.
        let tokyo = TripState(trip: Trip(id: "t", name: "x", startDate: "2027-03-20", endDate: "2027-03-25", tz: "Asia/Tokyo"))
        let ba = [Seg(id: 9, number: "BA 6", from: end("Tokyo Haneda (HND)", "Asia/Tokyo", "2027-03-22", "22:00"),
                      to: end("London Heathrow (LHR)", LDN, "2027-03-23", "05:00"))]
        let days = ["2027-03-20", "2027-03-21", "2027-03-22", "2027-03-23", "2027-03-24", "2027-03-25"]
        #expect(journeySlots(ba, withJourney(tokyo, id: "draft", type: .flight, segs: ba), days: days) == [
            Slot(day: "2027-03-22", start: 22 * 60, dur: 45, how: .departs),
            Slot(day: "2027-03-23", start: 5 * 60, dur: 45, how: .lands),
        ])
    }
}

@Suite("landing cards") struct LandingCardTests {
    private func st(_ travelers: [String], segments: [Segment]? = [
        Segment(number: "B6 7", from: "New York (JFK)", to: "London Heathrow (LHR)", depDate: "", depTime: "", fromTz: NY,
                arrDate: "", arrTime: "", toTz: LDN),
    ]) -> TripState {
        TripState(
            trip: Trip(id: "t", name: "x", startDate: "2027-02-05", endDate: "2027-02-11", tz: LDN),
            members: [Member(id: "m1", name: "Sam Lee", color: "#000"), Member(id: "m2", name: "Maya", color: "#000"),
                      Member(id: "m3", name: "Leo", color: "#000")],
            bookings: ["b": Booking(id: "b", type: .flight, title: "JetBlue", startDate: "", startTz: "", endDate: "", endTz: "",
                                    travelers: travelers, segments: segments)]
        )
    }

    @Test func saysWhoLandsWhere() {
        #expect(landingOf(st(["m1"]), bookingId: "b", role: .lands, title: "x") == Landing(who: "Sam", verb: "lands at", where: "LHR", train: false))
        #expect(landingOf(st(["m1", "m2"]), bookingId: "b", role: .lands, title: "x")?.who == "Sam & Maya")
        let all = landingOf(st([]), bookingId: "b", role: .lands, title: "x")
        #expect(all?.who == "Everyone")
        #expect(all?.verb == "land at")
    }

    @Test func recognisesOlderCardsByTheirTitleAndIgnoresEverythingElse() {
        let old = landingOf(st(["m3"], segments: nil), bookingId: "b", title: "UA 837 lands at Narita")
        #expect(old?.who == "Leo")
        #expect(old?.where == "Narita")
        #expect(landingOf(st(["m3"]), bookingId: "b", role: .departs, title: "BA 6 departs HND") == nil)
        #expect(landingOf(st(["m3"]), bookingId: nil, title: "Dinner") == nil)
    }
}

@Suite("one card for one landing") struct MergeLandingTests {
    @Test func mergesPeopleOnTheSameFlightBookedSeparately() {
        func flight(_ id: String, _ who: String, _ title: String, segs: Bool) -> Booking {
            Booking(id: id, type: .flight, title: title, startDate: "2027-02-05", startTz: NY, endDate: "2027-02-06",
                    endTime: "09:30", endTz: LDN, travelers: [who],
                    segments: segs ? [Segment(number: "B6 7", from: "New York (JFK)", to: "London Heathrow (LHR)", depDate: "",
                                              depTime: "", fromTz: NY, arrDate: "", arrTime: "", toTz: LDN)] : nil)
        }
        func card(_ id: String, _ bookingId: String) -> Item {
            Item(id: id, kind: .transit, title: "x lands at LHR", day: "2027-02-06", startMin: 570, durationMin: 45, orderKey: id,
                 bookingId: bookingId, locked: true, status: .booked, votes: [], createdBy: "m1", role: .lands)
        }
        let s = TripState(
            trip: Trip(id: "t", name: "London", startDate: "2027-02-05", endDate: "2027-02-11", tz: LDN),
            members: [Member(id: "m1", name: "Sam", color: ""), Member(id: "m2", name: "Noor", color: ""), Member(id: "m3", name: "Eric", color: "")],
            // Sam sees his own legs; Noor's come without them (private), and land at the same minute.
            bookings: ["a": flight("a", "m1", "JetBlue", segs: true), "r": flight("r", "m2", "B6 7", segs: false)],
            items: ["c1": card("c1", "a"), "c2": card("c2", "r")]
        )
        // The TS passes Object.values(s.items), which is key order.
        let merged = mergeLandings(s, s.items.values.sorted { $0.id < $1.id })
        #expect(merged.hidden == ["c2"])
        #expect(merged.labels["c1"] == Landing(who: "Sam & Noor", verb: "land at", where: "LHR", train: false))
    }
}
