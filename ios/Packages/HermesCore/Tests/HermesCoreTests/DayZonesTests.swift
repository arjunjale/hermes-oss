// Port of design/src/dayzones.test.ts. The TS's setViewer(x) is the `viewer:` argument here.
import Foundation
import Testing
@testable import HermesCore

private func hotel(_ id: String, _ start: String, _ end: String, _ tz: String, placeId: String? = nil) -> Booking {
    Booking(id: id, type: .hotel, title: id, provider: "", confirmation: "", startDate: start, startTz: tz,
            endDate: end, endTz: tz, placeId: placeId, travelers: [])
}

private func flight(_ id: String, _ title: String, _ startDate: String, _ startTime: String, _ startTz: String,
                    _ endDate: String, _ endTime: String, _ endTz: String, travelers: [String] = [],
                    segments: [Segment]? = nil) -> Booking {
    Booking(id: id, type: .flight, title: title, provider: "", confirmation: "", startDate: startDate,
            startTime: startTime, startTz: startTz, endDate: endDate, endTime: endTime, endTz: endTz,
            travelers: travelers, segments: segments)
}

private func ms(_ date: String, _ min: Int, _ tz: String) -> Int { zonedToMs(date, min, tz) ?? 0 }

// London 6-8 Feb, Paris 8-10 Feb (its place knows the zone), Tokyo from 10 Feb, home zone London.
private func europeJapan(_ dayZonesSet: [String: String]? = nil) -> TripState {
    TripState(
        trip: Trip(id: "t", name: "Europe and Japan", startDate: "2027-02-06", endDate: "2027-02-12", tz: "Europe/London",
                   dayZones: dayZonesSet),
        places: ["pp": Place(id: "pp", name: "Hotel Paris", city: "Paris", tz: "Europe/Paris")],
        bookings: [
            "l": hotel("l", "2027-02-06", "2027-02-08", "Europe/London"),
            "p": hotel("p", "2027-02-08", "2027-02-10", "Europe/London", placeId: "pp"), // booked from London: the place's zone wins
            "t": hotel("t", "2027-02-10", "2027-02-12", "Asia/Tokyo"),
        ]
    )
}

@Suite("day zones") struct DayZoneTests {
    @Test func followsWhereYouSleepAndStaysPutOnTheLastDay() {
        #expect(dayZones(europeJapan()) == [
            "2027-02-06": "Europe/London", "2027-02-07": "Europe/London",
            "2027-02-08": "Europe/Paris", "2027-02-09": "Europe/Paris",
            "2027-02-10": "Asia/Tokyo", "2027-02-11": "Asia/Tokyo", "2027-02-12": "Asia/Tokyo",
        ])
        #expect(manyZones(europeJapan()) == true)
    }

    @Test func letsADayBeSetByHandAndLaterDaysWithoutAHotelCarryIt() {
        let s = europeJapan(["2027-02-09": "Europe/Brussels"])
        #expect(zoneOf(s, day: "2027-02-09") == "Europe/Brussels")
        #expect(zoneOf(s, day: "2027-02-10") == "Asia/Tokyo")
    }

    @Test func putsAnInstantOnTheDayWhoseLocalTimeItFallsIn() {
        // 09:30 in Tokyo on 11 Feb is on the Tokyo day at 09:30, not at 00:30 London time.
        #expect(onBoard(ms("2027-02-11", 9 * 60 + 30, "Asia/Tokyo"), europeJapan()) == BoardTime(day: "2027-02-11", min: 9 * 60 + 30))
        // Dinner at 20:00 in Paris on 9 Feb.
        #expect(onBoard(ms("2027-02-09", 20 * 60, "Europe/Paris"), europeJapan()) == BoardTime(day: "2027-02-09", min: 20 * 60))
    }

    @Test func isOneZoneForAOneCountryTrip() {
        var one = europeJapan()
        one.bookings = ["l": hotel("l", "2027-02-06", "2027-02-12", "Europe/London")]
        #expect(manyZones(one) == false)
    }
}

@Suite("landings set the zone") struct LandingZoneTests {
    @Test func switchesOnTheDayYouLandAndStaysUntilSomethingElseChangesIt() {
        // London from 6 Feb with no hotels booked; a flight lands in Tokyo on 9 Feb.
        let s = TripState(
            trip: Trip(id: "t", name: "x", startDate: "2027-02-06", endDate: "2027-02-12", tz: "Europe/London"),
            bookings: ["f": flight("f", "BA 7", "2027-02-08", "19:00", "Europe/London", "2027-02-09", "15:30", "Asia/Tokyo")]
        )
        let z = dayZones(s)
        #expect([z["2027-02-08"], z["2027-02-09"], z["2027-02-12"]] == ["Europe/London", "Asia/Tokyo", "Asia/Tokyo"])
    }
}

@Suite("a short flight splits the day") struct ShortFlightSplitTests {
    // London, then a 3-hour flight to Istanbul on 8 Feb: leaves 10:00 London, lands 16:00 Istanbul.
    let s = TripState(
        trip: Trip(id: "t", name: "x", startDate: "2027-02-06", endDate: "2027-02-10", tz: "Europe/London"),
        bookings: ["f": flight("f", "TK 1980", "2027-02-08", "10:00", "Europe/London", "2027-02-08", "16:00", "Europe/Istanbul")]
    )

    @Test func isLondonBeforeTheFlightAndIstanbulAfter() {
        #expect(splits(s)["2027-02-08"] == Split(mode: .clock, depMin: 600, arrMin: 960, from: "Europe/London", to: "Europe/Istanbul"))
        #expect(zoneAt(s, day: "2027-02-08", min: 8 * 60) == "Europe/London")
        #expect(zoneAt(s, day: "2027-02-08", min: 19 * 60) == "Europe/Istanbul")
        #expect(zoneOf(s, day: "2027-02-09") == "Europe/Istanbul")
    }

    @Test func putsBreakfastInLondonAndDinnerInIstanbulAtTheirOwnClocks() {
        #expect(onBoard(ms("2027-02-08", 8 * 60, "Europe/London"), s) == BoardTime(day: "2027-02-08", min: 8 * 60))
        #expect(onBoard(ms("2027-02-08", 20 * 60, "Europe/Istanbul"), s) == BoardTime(day: "2027-02-08", min: 20 * 60))
    }
}

@Suite("a hop west that lands before it leaves on the clock") struct HopWestTests {
    // Leaves Paris 10:00, lands in London 09:50 local (a 50-minute hop, an hour back).
    let s = TripState(
        trip: Trip(id: "t", name: "x", startDate: "2027-02-06", endDate: "2027-02-08", tz: "Europe/Paris"),
        bookings: ["f": flight("f", "AF 1", "2027-02-07", "10:00", "Europe/Paris", "2027-02-07", "09:50", "Europe/London")]
    )

    @Test func runsTheDayOnLondonTimeAndKnowsWhatHappenedInParis() {
        #expect(splits(s)["2027-02-07"] == Split(mode: .shifted, depMin: 9 * 60, arrMin: 9 * 60 + 50, from: "Europe/Paris", to: "Europe/London"))
        // An 08:00 London-clock slot before the flight was 09:00 in Paris, where you were.
        #expect(zoneAt(s, day: "2027-02-07", min: 8 * 60) == "Europe/London")
        #expect(localZoneAt(s, day: "2027-02-07", min: 8 * 60) == "Europe/Paris")
        #expect(localZoneAt(s, day: "2027-02-07", min: 12 * 60) == "Europe/London")
        // Breakfast at 08:30 in Paris shows at 07:30 on the London-time day.
        #expect(onBoard(ms("2027-02-07", 8 * 60 + 30, "Europe/Paris"), s) == BoardTime(day: "2027-02-07", min: 7 * 60 + 30))
    }
}

@Suite("zone markers") struct ZoneMarkerTests {
    let s = TripState(
        trip: Trip(id: "t", name: "x", startDate: "2027-02-06", endDate: "2027-02-10", tz: "Europe/London"),
        bookings: [
            "f": flight("f", "TK", "2027-02-08", "10:00", "Europe/London", "2027-02-08", "16:00", "Europe/Istanbul"),
            "g": flight("g", "TK2", "2027-02-09", "22:00", "Europe/Istanbul", "2027-02-10", "07:00", "Asia/Dubai"),
        ]
    )

    @Test func marksTheLandingOnASplitDayAndTheTopOfADayAfterAnOvernightChange() {
        // The TS leaves `top` out on a split day; here it's false.
        #expect(zoneMarks(s, day: "2027-02-08", dayStart: 360) == [ZoneMark(min: 960, kind: .switch, label: "Istanbul time", jump: "+3h")])
        #expect(zoneMarks(s, day: "2027-02-09", dayStart: 360) == [])
        // The overnight flight lands in Dubai at 07:00: the switch is drawn there.
        #expect(zoneMarks(s, day: "2027-02-10", dayStart: 360) == [ZoneMark(min: 420, kind: .switch, label: "Dubai time", jump: "+1h", top: false)])
    }
}

@Suite("flying home over the date line") struct DateLineTests {
    // Last day in Osaka; the flight leaves Osaka 17:00 on 4 Apr and lands in LA 10:00 on 4 Apr.
    let s = TripState(
        trip: Trip(id: "t", name: "Japan", startDate: "2027-04-02", endDate: "2027-04-05", tz: "Asia/Tokyo"),
        bookings: [
            "h": Booking(id: "h", type: .hotel, title: "Osaka", startDate: "2027-04-02", startTz: "Asia/Tokyo",
                         endDate: "2027-04-04", endTz: "Asia/Tokyo"),
            "f": flight("f", "JL 60", "2027-04-04", "17:00", "Asia/Tokyo", "2027-04-04", "10:00", "America/Los_Angeles"),
        ]
    )

    @Test func keepsTheLastDayInJapanWithNoSplitAndNoLineInTheAfternoon() {
        #expect(splits(s)["2027-04-04"] == nil)
        #expect(zoneOf(s, day: "2027-04-04") == "Asia/Tokyo")
        #expect(zoneMarks(s, day: "2027-04-04", dayStart: 360) == [])
        #expect(zoneOf(s, day: "2027-04-05") == "America/Los_Angeles")
    }
}

@Suite("a journey drawn whole") struct JourneyDrawnWholeTests {
    // The London trip: Fri 5 Feb to Thu 11 Feb, JetBlue SFO 11:03 -> JFK 19:39, JFK 21:10 -> LHR 09:30 Sat.
    let s = TripState(
        trip: Trip(id: "t", name: "London", startDate: "2027-02-05", endDate: "2027-02-11", tz: "Europe/London"),
        bookings: ["b": flight("b", "JetBlue", "2027-02-05", "11:03", "America/Los_Angeles", "2027-02-06", "09:30", "Europe/London",
                               segments: [
                                   Segment(number: "B6 416", from: "San Francisco (SFO)", to: "New York (JFK)", depDate: "2027-02-05",
                                           depTime: "11:03", fromTz: "America/Los_Angeles", arrDate: "2027-02-05", arrTime: "19:39",
                                           toTz: "America/New_York"),
                                   Segment(number: "B6 7", from: "New York (JFK)", to: "London Heathrow (LHR)", depDate: "2027-02-05",
                                           depTime: "21:10", fromTz: "America/New_York", arrDate: "2027-02-06", arrTime: "09:30",
                                           toTz: "Europe/London"),
                               ])],
        items: ["i": Item(id: "i", kind: .transit, title: "JetBlue lands at LHR", day: "2027-02-06", startMin: 570, durationMin: 45,
                          orderKey: "a", bookingId: "b", locked: true, status: .booked, votes: [], createdBy: "m1", role: .lands)]
    )

    private func brief(_ p: Piece) -> String { "\(p.kind.rawValue)|\(p.number)|\(p.start)|\(p.end)|\(p.before)|\(p.after)" }

    @Test func fridayPacificTheFirstFlightTheLayoverAndTheSecondFlightUntilMidnight() {
        #expect(zoneOf(s, day: "2027-02-05") == "America/Los_Angeles")
        #expect(journeyPieces(s, day: "2027-02-05").map(brief) == [
            "leg|B6 416|\(11 * 60 + 3)|\(16 * 60 + 39)|false|false",
            "layover||\(16 * 60 + 39)|\(18 * 60 + 10)|false|false",
            "leg|B6 7|\(18 * 60 + 10)|\(24 * 60)|false|true",
        ])
    }

    @Test func saturdayLondonTheRestOfTheSecondFlightFromWhereFridayEndedToLanding() {
        #expect(zoneOf(s, day: "2027-02-06") == "Europe/London")
        // Friday on Pacific time ends at 08:00 London: those hours aren't drawn twice.
        #expect(journeyPieces(s, day: "2027-02-06").map(brief) == ["leg|B6 7|\(8 * 60)|\(9 * 60 + 30)|true|false"])
        #expect(journeyPieces(s, day: "2027-02-07") == [])
    }
}

@Suite("the London switch") struct LondonSwitchTests {
    @Test func isDrawnAtTheLandingOnSaturday0930() {
        let s = TripState(
            trip: Trip(id: "t", name: "London", startDate: "2027-02-05", endDate: "2027-02-08", tz: "Europe/London"),
            bookings: ["b": flight("b", "JetBlue", "2027-02-05", "11:03", "America/Los_Angeles", "2027-02-06", "09:30", "Europe/London")]
        )
        #expect(zoneMarks(s, day: "2027-02-06", dayStart: 480) == [ZoneMark(min: 570, kind: .switch, label: "London time", jump: "+8h", top: false)])
    }
}

@Suite("your own flights") struct OwnFlightTests {
    // Leo flies London -> Paris on 7 Feb; Maya stays in London.
    let s = TripState(
        trip: Trip(id: "t", name: "x", startDate: "2027-02-06", endDate: "2027-02-09", tz: "Europe/London"),
        bookings: ["f": flight("f", "BA 304", "2027-02-07", "18:00", "Europe/London", "2027-02-07", "20:15", "Europe/Paris",
                               travelers: ["leo"])]
    )

    @Test func areDrawnForYouAndMoveYourClockOtherPeoplesDont() {
        #expect(zoneOf(s, day: "2027-02-08", viewer: "leo") == "Europe/Paris")
        #expect(journeyPieces(s, day: "2027-02-07", viewer: "leo").count == 1)
        #expect(zoneOf(s, day: "2027-02-08", viewer: "maya") == "Europe/London")
        #expect(journeyPieces(s, day: "2027-02-07", viewer: "maya") == [])
        #expect(zoneMarks(s, day: "2027-02-07", dayStart: 360, viewer: "maya") == [])
    }
}
