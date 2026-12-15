// Port of design/src/model.test.ts: connection checks (padding, travel, windows, per-person logic).
import Foundation
import Testing
@testable import HermesCore

// ---------- a tiny trip builder ----------

private let DAY = "2027-03-20"
private func t(_ hhmm: String) -> Int { parseTime(hhmm) ?? -1 }

/// The demo trip (mock.ts makeMock(), exported as server/demo/japan.json).
func makeMock() throws -> TripState {
    let url = try #require(Bundle.module.url(forResource: "japan", withExtension: "json", subdirectory: "Fixtures"))
    return try JSONDecoder().decode(TripState.self, from: Data(contentsOf: url))
}

private final class TripBuilder {
    var s: TripState
    private var n = 0

    init() {
        s = TripState(
            // No buffer by default here so each case shows one rule; the buffer has its own cases.
            trip: Trip(id: "t", name: "Test", startDate: "2027-03-19", endDate: "2027-03-25", tz: "Asia/Tokyo",
                       settings: ["travelBuffer": 0, "travelBufferPct": 0]),
            members: [
                Member(id: "a", name: "Ana", color: "#111"),
                Member(id: "b", name: "Ben", color: "#222"),
                Member(id: "c", name: "Cal", color: "#333"),
            ],
            places: [
                "hotel": Place(id: "hotel", name: "Hotel", lat: 35.6655, lng: 139.7597, city: "Tokyo"),
                "shrine": Place(id: "shrine", name: "Shrine", lat: 35.6764, lng: 139.6993, city: "Tokyo"),
                "cafe": Place(id: "cafe", name: "Cafe", lat: 35.6764, lng: 139.6994, city: "Tokyo"), // next door to the shrine
                "narita": Place(id: "narita", name: "Narita", lat: 35.772, lng: 140.3929, city: "Narita"),
            ]
        )
    }

    @discardableResult
    func plan(id: String? = nil, kind: Kind = .sights, title: String? = nil, day: String = DAY, start: String, dur: Int,
              placeId: String? = nil, bookingId: String? = nil, padBefore: Int? = nil, padAfter: Int? = nil) -> Item {
        n += 1
        let id = id ?? "i\(n)"
        let item = Item(id: id, kind: kind, title: title ?? id, day: day, startMin: t(start), durationMin: dur,
                        orderKey: id, placeId: placeId, bookingId: bookingId, locked: false, status: .planned,
                        votes: [], createdBy: "a", padBefore: padBefore, padAfter: padAfter)
        s.items[id] = item
        return item
    }

    func booking(_ type: BookingType, _ travelers: [String], id: String? = nil, startDate: String = DAY,
                 endDate: String = DAY) -> Booking {
        n += 1
        let id = id ?? "b\(n)"
        let b = Booking(id: id, type: type, title: id, provider: "", confirmation: "X", startDate: startDate,
                        startTz: "Asia/Tokyo", endDate: endDate, endTz: "Asia/Tokyo", travelers: travelers)
        s.bookings[id] = b
        return b
    }

    func leg(_ from: Item, _ to: Item, _ minutes: Int, _ mode: LegMode = .train) {
        let key = legKey(from.id, to.id)
        s.legs[key] = Leg(id: key, mode: mode, minutes: minutes, source: .manual)
    }

    /// A flight that landed today: the block is the landing (deplaning), the booking started yesterday.
    @discardableResult
    func landing(_ who: [String], _ start: String, dur: Int = 45) -> Item {
        let b = booking(.flight, who, startDate: "2027-03-19", endDate: DAY)
        return plan(kind: .transit, title: "lands", start: start, dur: dur, placeId: "narita", bookingId: b.id)
    }

    func checkIn(_ who: [String], _ start: String, dur: Int = 45) -> Item {
        let b = booking(.hotel, who, startDate: DAY, endDate: "2027-03-23")
        return plan(kind: .stay, title: "check in", start: start, dur: dur, placeId: "hotel", bookingId: b.id)
    }

    func gap(_ from: Item, _ to: Item, day: String = DAY) -> Gap? {
        dayModel(s, day: day).gaps.first { $0.fromId == from.id && $0.toId == to.id }
    }
}

// The TS module's clock defaults to 24-hour; the labels below are checked on that clock.
private let clock24 = false

// ---------- the bug that started this ----------

@Suite("Leo's arrival (the reported bug)") struct LeosArrivalTests {
    @Test func landingThenHotelCheckInIsNotAWarningWhenHeGetsThereAfterCheckInOpens() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["c"], "15:50")
        let hotel = tb.checkIn(["a", "b", "c"], "18:00")
        tb.leg(lands, hotel, 85)
        let g = try #require(tb.gap(lands, hotel))
        #expect(g.warn == false)
        #expect(g.window == true)
        // Free 1h after touchdown (16:50), not 1h after the 45m landing block (17:35).
        #expect(g.freeAt == t("16:50"))
        #expect(g.arriveAt == t("18:15"))
        #expect(g.late == 15)
        #expect(lateLabel(tb.s, g, twelveHour: clock24) == "Cal · checks in ~18:15")
    }

    @Test func theDemoTripHasNoWarningOnDay1ForLeo() throws {
        let s = try makeMock()
        let day1 = s.trip.startDate
        let m = dayModel(s, day: day1)
        let leo = try #require(s.members.first { $0.name == "Leo" }).id
        #expect(m.gaps.filter { $0.warn && ($0.who.isEmpty || $0.who.contains(leo)) } == [])
    }
}

// ---------- fixed plans ----------

@Suite("fixed plans") struct FixedPlanTests {
    @Test func noTravelAndNoPaddingNoGapAtAll() {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60)
        let b = tb.plan(start: "11:00", dur: 60)
        #expect(tb.gap(a, b) == nil)
    }

    @Test func enoughTimeForTheTravelFine() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "12:00", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        let g = try #require(tb.gap(a, b))
        #expect(g.warn == false)
        #expect(g.leaveBy == t("11:30"))
    }

    @Test func notEnoughTimeShortByExactlyTheMissingMinutes() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:20", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        let g = try #require(tb.gap(a, b))
        #expect(g.warn == true)
        #expect(g.short == 10)
    }

    @Test func exactlyEnoughTimeIsNotAWarning() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:30", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        #expect(try #require(tb.gap(a, b)).warn == false)
    }

    @Test func aSightseeingPlanCanBeCutShortTheLabelSaysWhenToLeave() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 120, placeId: "hotel")
        let b = tb.plan(start: "12:10", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        #expect(gapLabel(tb.s, try #require(tb.gap(a, b)), twelveHour: clock24) == "short 20m · leave by 11:40")
    }

    @Test func aRestaurantBookingNeeds10MinutesEarly() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let r = tb.booking(.restaurant, [])
        let b = tb.plan(kind: .food, start: "11:35", dur: 60, placeId: "shrine", bookingId: r.id)
        tb.leg(a, b, 30)
        let g = try #require(tb.gap(a, b))
        #expect(g.padBefore == 10)
        #expect(g.short == 5)
    }

    @Test func aDepartingFlightNeeds2hAtTheAirport() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "08:00", dur: 60, placeId: "hotel")
        let f = tb.booking(.flight, [], startDate: DAY, endDate: "2027-03-21")
        let b = tb.plan(kind: .transit, start: "12:00", dur: 60, placeId: "narita", bookingId: f.id)
        tb.leg(a, b, 90)
        let g = try #require(tb.gap(a, b))
        #expect(g.padBefore == 120)
        #expect(g.warn == true)
        #expect(g.short == 30)
    }

    @Test func paddingSetByHandWinsOverTheDefault() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "08:00", dur: 60, placeId: "hotel")
        let f = tb.booking(.flight, [], startDate: DAY, endDate: "2027-03-21")
        let b = tb.plan(kind: .transit, start: "12:00", dur: 60, placeId: "narita", bookingId: f.id, padBefore: 60)
        tb.leg(a, b, 90)
        #expect(try #require(tb.gap(a, b)).warn == false)
        #expect(paddingFor(tb.s, b).before == 60)
    }

    @Test func aStoredLegWinsOverTheStraightLineEstimate() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:10", dur: 60, placeId: "shrine")
        #expect(try #require(tb.gap(a, b)?.travel).source == .estimate)
        tb.leg(a, b, 5, .taxi)
        let g = try #require(tb.gap(a, b))
        #expect(g.travel?.source == .manual)
        #expect(g.warn == false)
    }

    @Test func placesNextDoorNeedNoTravel() {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "shrine")
        let b = tb.plan(start: "11:00", dur: 60, placeId: "cafe")
        #expect(tb.gap(a, b) == nil)
    }

    @Test func twoFixedPlansThatOverlapAreAConflictNotAConnection() {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 90)
        let b = tb.plan(start: "11:00", dur: 60)
        let m = dayModel(tb.s, day: DAY)
        #expect(m.conflicts.contains(a.id) && m.conflicts.contains(b.id))
        #expect(tb.gap(a, b) == nil)
    }
}

// ---------- flights ----------

@Suite("flight arrivals") struct FlightArrivalTests {
    @Test func arrivalPaddingCountsFromTouchdownAndOverlapsTheLandingBlock() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["a"], "15:00", dur: 45)
        let b = tb.plan(start: "18:00", dur: 60, placeId: "hotel") // fixed, e.g. a dinner
        tb.leg(lands, b, 60)
        let g = try #require(tb.gap(lands, b))
        #expect(g.freeAt == t("16:00")) // 15:00 + 1h, not 15:45 + 1h
        #expect(g.arriveAt == t("17:00"))
        #expect(g.warn == false)
    }

    @Test func aLandingBlockLongerThanThePaddingFreeWhenTheBlockEnds() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["a"], "15:00", dur: 90)
        let b = tb.plan(start: "18:00", dur: 60, placeId: "hotel")
        tb.leg(lands, b, 30)
        #expect(try #require(tb.gap(lands, b)).freeAt == t("16:30"))
    }

    @Test func lateAfterAFlightTheLabelSaysWhenTheydGetThereNotALeaveByInThePast() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["a"], "15:00")
        let b = tb.plan(start: "16:30", dur: 60, placeId: "hotel")
        tb.leg(lands, b, 60)
        let g = try #require(tb.gap(lands, b))
        #expect(g.warn == true)
        #expect(gapLabel(tb.s, g, twelveHour: clock24) == "Ana · 30m late · gets there 17:00")
    }

    @Test func aSameDayFlightBlockPadsAfterItsEnd() throws {
        let tb = TripBuilder()
        let f = tb.booking(.flight, ["a"], startDate: DAY, endDate: DAY)
        let fl = tb.plan(kind: .transit, start: "09:00", dur: 120, placeId: "narita", bookingId: f.id)
        let b = tb.plan(start: "13:00", dur: 60, placeId: "hotel")
        tb.leg(fl, b, 60)
        let g = try #require(tb.gap(fl, b))
        #expect(g.freeAt == t("12:00")) // lands 11:00 + 1h
        #expect(g.warn == false)
    }
}

// ---------- windows (hotel check-in) ----------

@Suite("hotel check-in is a window") struct WindowTests {
    @Test func timingCheckInIsAWindowCheckOutIsFixed() throws {
        let tb = TripBuilder()
        let ci = tb.checkIn(["a"], "15:00")
        #expect(timingOf(tb.s, ci).isWindow)
        let hb = try #require(tb.s.bookings[ci.bookingId ?? ""])
        let co = tb.plan(kind: .stay, day: hb.endDate, start: "11:00", dur: 30, placeId: "hotel", bookingId: hb.id)
        #expect(timingOf(tb.s, co) == .fixed)
    }

    @Test func arrivingBeforeCheckInOpensFineNoNote() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "shrine")
        let ci = tb.checkIn(["a", "b", "c"], "15:00")
        tb.leg(a, ci, 30)
        let g = try #require(tb.gap(a, ci))
        #expect(g.warn == false)
        #expect(g.late == 0)
    }

    @Test func arrivingAfterTheLateCheckInCutoffIsAWarning() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["a", "b", "c"], "22:30")
        let ci = tb.checkIn(["a", "b", "c"], "15:00")
        tb.leg(lands, ci, 90)
        let g = try #require(tb.gap(lands, ci))
        #expect(g.warn == true) // free 23:30 + 90m = 01:00, after midnight
        #expect(g.short == 60)
    }

    @Test func theTripCanSetALaterCutoff() throws {
        let tb = TripBuilder()
        tb.s.trip.settings?["lateCheckIn"] = .number(26 * 60) // 02:00
        let lands = tb.landing(["a", "b", "c"], "22:30")
        let ci = tb.checkIn(["a", "b", "c"], "15:00")
        tb.leg(lands, ci, 90)
        #expect(try #require(tb.gap(lands, ci)).warn == false)
    }

    @Test func aLateCheckInPushesTheNextConnectionCheckedFromWhenTheyActuallyGetThere() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["a", "b", "c"], "15:50")
        let ci = tb.checkIn(["a", "b", "c"], "16:00", dur: 30)
        let r = tb.booking(.restaurant, [])
        let dinner = tb.plan(kind: .food, start: "19:30", dur: 90, placeId: "shrine", bookingId: r.id)
        tb.leg(lands, ci, 85) // at the hotel 18:15, checked in by 18:45 (not 16:30 as planned)
        tb.leg(ci, dinner, 30)
        let g = try #require(tb.gap(ci, dinner))
        #expect(g.freeAt == t("18:45"))
        #expect(g.arriveAt == t("19:15"))
        #expect(g.warn == false) // 19:15 is in time for a 19:30 table (10m early)
    }

    @Test func thePlannedOrderIsKeptCheckingInFirstMakesTheDinnerLateAndSaysSo() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["a", "b", "c"], "15:50")
        let ci = tb.checkIn(["a", "b", "c"], "16:00", dur: 30)
        let r = tb.booking(.restaurant, [])
        let dinner = tb.plan(kind: .food, start: "19:00", dur: 90, placeId: "shrine", bookingId: r.id)
        tb.leg(lands, ci, 85) // at the hotel 18:15, checked in 18:45
        tb.leg(ci, dinner, 30) // at dinner 19:15 for a 19:00 table (10m early): 25m short
        let g = try #require(tb.gap(ci, dinner))
        #expect(g.warn == true)
        #expect(g.short == 25)
        #expect(tb.gap(lands, dinner) == nil) // nobody skips the hotel with their bags
    }

    @Test func checkInPlacedWhenItOpensButTheFlightLandsLaterCheckInStillComesAfterLanding() throws {
        let tb = TripBuilder()
        let ci = tb.checkIn(["a"], "15:00")
        let lands = tb.landing(["a"], "21:00")
        tb.leg(lands, ci, 60)
        let g = try #require(tb.gap(lands, ci))
        #expect(g.warn == false)
        #expect(g.arriveAt == t("23:00"))
        #expect(tb.gap(ci, lands) == nil)
    }

    @Test func aWindowOverlappingAFixedPlanIsNotAConflictCheckInLater() throws {
        let tb = TripBuilder()
        let ci = tb.checkIn(["a", "b", "c"], "15:00", dur: 60)
        let tea = tb.plan(start: "15:30", dur: 60)
        #expect(dayModel(tb.s, day: DAY).conflicts.isEmpty)
        #expect(tb.gap(ci, tea) == nil)
        #expect(try #require(tb.gap(tea, ci)).warn == false)
    }

    @Test func aWindowThatFitsBeforeTheNextPlanIsDoneThen() throws {
        let tb = TripBuilder()
        let ci = tb.checkIn(["a", "b", "c"], "15:00", dur: 30)
        let tea = tb.plan(start: "16:00", dur: 60, placeId: "shrine")
        tb.leg(ci, tea, 20)
        #expect(try #require(tb.gap(ci, tea)).warn == false)
        #expect(tb.gap(tea, ci) == nil)
    }

    @Test func breakdownExplainsALateWindowArrivalInWords() throws {
        let tb = TripBuilder()
        let lands = tb.landing(["c"], "15:50")
        let ci = tb.checkIn(["a", "b", "c"], "16:00")
        tb.leg(lands, ci, 85)
        #expect(gapBreakdown(tb.s, try #require(tb.gap(lands, ci)), twelveHour: clock24).contains("so arriving later is fine"))
    }
}

// ---------- people ----------

@Suite("per person") struct PerPersonTests {
    @Test func twoPeoplesFlightsAtTheSameTimeDontConflict() {
        let tb = TripBuilder()
        tb.landing(["a", "b"], "15:20")
        tb.landing(["c"], "15:50")
        #expect(dayModel(tb.s, day: DAY).conflicts.isEmpty)
    }

    @Test func aShortConnectionForOnePersonNamesThemAndDoesntCountForOthers() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let bk = tb.booking(.ticket, ["b"])
        let b = tb.plan(start: "11:10", dur: 60, placeId: "shrine", bookingId: bk.id)
        tb.leg(a, b, 30)
        let g = try #require(tb.gap(a, b))
        #expect(g.who == ["b"])
        #expect(gapLabel(tb.s, g, twelveHour: clock24).hasPrefix("Ben · "))
    }

    @Test func aConnectionEveryoneSharesIsLabelledWithoutNames() throws {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:10", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        #expect(try #require(tb.gap(a, b)).who == [])
    }

    @Test func eachPersonIsCheckedAgainstTheirOwnPreviousPlan() throws {
        let tb = TripBuilder()
        // Ana goes to the shrine, Ben stays at the hotel; both meet at the cafe at 12:00.
        let ab = tb.booking(.ticket, ["a"])
        let bb = tb.booking(.ticket, ["b"])
        let ana = tb.plan(start: "10:00", dur: 60, placeId: "shrine", bookingId: ab.id)
        let ben = tb.plan(start: "10:00", dur: 60, placeId: "hotel", bookingId: bb.id)
        let meet = tb.plan(start: "11:20", dur: 60, placeId: "cafe")
        tb.leg(ben, meet, 40)
        #expect(tb.gap(ana, meet) == nil) // next door
        let g = try #require(tb.gap(ben, meet))
        #expect(g.who == ["b"])
        #expect(g.short == 20) // free 11:00 + 40m = 11:40 for an 11:20 meet
    }
}

// ---------- notes and edge cases ----------

@Suite("edge cases") struct EdgeCaseTests {
    @Test func notesAreNotPlacesTheyNeverBreakOrCreateConnections() {
        let tb = TripBuilder()
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        tb.plan(kind: .note, start: "11:00", dur: 30)
        let b = tb.plan(start: "12:00", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        #expect(tb.gap(a, b) != nil)
        #expect(dayModel(tb.s, day: DAY).conflicts.isEmpty)
    }

    @Test func unscheduledPlansAreIgnored() {
        let tb = TripBuilder()
        tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let idea = tb.plan(start: "10:30", dur: 60)
        tb.s.items[idea.id]?.day = nil
        tb.s.items[idea.id]?.startMin = nil
        #expect(dayModel(tb.s, day: DAY).conflicts.isEmpty)
    }

    @Test func theDemoTripWarnsAboutExactlyTheseConnectionsWithTheDefaultBuffer() throws {
        let s = try makeMock()
        var found: [String] = []
        for d in tripDays(s.trip) {
            for g in dayModel(s, day: d).gaps where g.warn {
                found.append("\(s.items[g.fromId]?.title ?? "?") -> \(s.items[g.toId]?.title ?? "?"): \(g.short)")
            }
        }
        #expect(found == [
            "Shibuya Crossing -> Meiji Jingu forest walk: 37",
            "Todai-ji -> Deer in Nara Park: 4",
            "Peace Memorial Park -> Miyajima and the floating torii: 2",
            "Kuromon brunch -> NH 8 departs Kansai: 15",
        ])
    }
}

// ---------- buffer on top of travel ----------

@Suite("travel buffer") struct TravelBufferTests {
    private func withBuffer(_ fixed: JSONValue, _ pct: JSONValue) -> TripBuilder {
        let tb = TripBuilder()
        tb.s.trip.settings = ["travelBuffer": fixed, "travelBufferPct": pct]
        return tb
    }

    @Test func defaults10MinutesOr15PercentOfLongTrips() {
        let tb = TripBuilder()
        tb.s.trip.settings = [:]
        #expect(bufferFor(tb.s, 0) == 0)
        #expect(bufferFor(tb.s, 20) == 10)
        #expect(bufferFor(tb.s, 120) == 18)
    }

    @Test func exactlyTheTravelTimeIsNowShortByTheBuffer() throws {
        let tb = withBuffer(10, 0)
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:30", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        let g = try #require(tb.gap(a, b))
        #expect(g.buffer == 10)
        #expect(g.need == 40)
        #expect(g.warn == true)
        #expect(g.short == 10)
        #expect(g.leaveBy == t("10:50"))
        #expect(gapBreakdown(tb.s, g, twelveHour: clock24).contains("10 min buffer"))
    }

    @Test func travelPlusBufferFitsFine() throws {
        let tb = withBuffer(10, 0)
        let a = tb.plan(start: "10:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:40", dur: 60, placeId: "shrine")
        tb.leg(a, b, 30)
        #expect(try #require(tb.gap(a, b)).warn == false)
    }

    @Test func thePercentageWinsOnLongJourneys() throws {
        let tb = withBuffer(10, 20)
        let a = tb.plan(start: "08:00", dur: 60, placeId: "hotel")
        let b = tb.plan(start: "11:50", dur: 60, placeId: "narita")
        tb.leg(a, b, 150)
        #expect(try #require(tb.gap(a, b)).buffer == 30) // 20% of 150 beats 10
        #expect(try #require(tb.gap(a, b)).short == 10) // free 09:00 + 150 + 30 = 12:00 for 11:50
    }

    @Test func noTravelNoBuffer() {
        let tb = withBuffer(15, 50)
        let a = tb.plan(start: "10:00", dur: 60, placeId: "shrine")
        let b = tb.plan(start: "11:00", dur: 60, placeId: "cafe")
        #expect(tb.gap(a, b) == nil)
    }

    @Test func theBufferIsAddedOnTopOfAirportTime() throws {
        let tb = withBuffer(10, 0)
        let a = tb.plan(start: "08:00", dur: 60, placeId: "hotel")
        let f = tb.booking(.flight, [], startDate: DAY, endDate: "2027-03-21")
        let b = tb.plan(kind: .transit, start: "12:00", dur: 60, placeId: "narita", bookingId: f.id)
        tb.leg(a, b, 60)
        let g = try #require(tb.gap(a, b))
        #expect(g.need == 60 + 10 + 120)
        #expect(g.short == 10)
    }
}

@Suite("padding from trip settings") struct PaddingSettingsTests {
    @Test func airportTimeBeforeAFlightFollowsTheTripSetting() throws {
        let tb = TripBuilder()
        tb.s.trip.settings?["flightBefore"] = 60
        let a = tb.plan(start: "08:00", dur: 60, placeId: "hotel")
        let f = tb.booking(.flight, [], startDate: DAY, endDate: "2027-03-21")
        let b = tb.plan(kind: .transit, start: "11:00", dur: 60, placeId: "narita", bookingId: f.id)
        tb.leg(a, b, 60)
        let g = try #require(tb.gap(a, b))
        #expect(g.padBefore == 60)
        #expect(g.warn == false)
    }

    @Test func clearingTheAirportFollowsTheTripSettingStillFromTouchdown() throws {
        let tb = TripBuilder()
        tb.s.trip.settings?["flightAfter"] = 90
        let lands = tb.landing(["a"], "15:00")
        let b = tb.plan(start: "18:00", dur: 60, placeId: "hotel")
        tb.leg(lands, b, 30)
        #expect(try #require(tb.gap(lands, b)).freeAt == t("16:30"))
    }

    @Test func trainRestaurantTicketAndCarTimesFollowTheTripSettings() {
        let tb = TripBuilder()
        tb.s.trip.settings?.merge(["trainBefore": 30, "restaurantBefore": 0, "ticketBefore": 5, "carBefore": 45]) { _, new in new }
        let kinds: [(BookingType, Int)] = [(.train, 30), (.restaurant, 0), (.ticket, 5), (.car, 45)]
        for (type, before) in kinds {
            let bk = tb.booking(type, [])
            let it = tb.plan(start: "12:00", dur: 30, bookingId: bk.id)
            #expect(paddingFor(tb.s, it).before == before, "\(type)")
        }
    }
}

@Suite("travel plans") struct TravelPlanTests {
    @Test func needNoTravelTimeBeforeThem() {
        let state = TripState(
            trip: Trip(id: "t", name: "x", startDate: "2027-02-06", endDate: "2027-02-06", tz: "Europe/London"),
            places: [
                "lhr": Place(id: "lhr", name: "Heathrow", lat: 51.47, lng: -0.4543, city: "London"),
                "h": Place(id: "h", name: "Hotel", lat: 51.513, lng: -0.126, city: "London"),
            ]
        )
        let land = Item(id: "a", kind: .transit, title: "lands", placeId: "lhr", bookingId: "b1")
        let ride = Item(id: "b", kind: .transit, title: "Heathrow to the hotel", placeId: "h")
        let lunch = Item(id: "c", kind: .food, title: "Lunch", placeId: "h")
        #expect(travelBetween(state, land, ride) == nil)
        #expect(travelBetween(state, land, lunch) != nil)
    }
}
