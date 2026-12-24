import Testing
@testable import HermesCore

/// What holding, dragging and resizing on the calendar make of the times you touch.
@Suite struct BoardTests {
    let rules = SlotRules(open: 6 * 60, close: 24 * 60)
    let day = "2027-03-20"

    private func slot(_ start: Int, _ duration: Int) -> TimeSlot { TimeSlot(day: day, start: start, duration: duration) }

    @Test func touchingMarksAnHourFromThatHalfHour() {
        #expect(rules.touched(day: day, minute: 10 * 60 + 5) == slot(600, 60))
        #expect(rules.touched(day: day, minute: 10 * 60 + 44) == slot(630, 60))
        #expect(rules.touched(day: day, minute: 3 * 60) == slot(360, 60)) // above the first hour
        #expect(rules.touched(day: day, minute: 23 * 60 + 50) == slot(1410, 30)) // never past the end
    }

    @Test func draggingAfterAHoldSetsTheLength() {
        #expect(rules.stretched(day: day, from: 605, to: 12 * 60 + 5) == slot(600, 120))
        #expect(rules.stretched(day: day, from: 605, to: 606) == slot(600, 15)) // never empty
        #expect(rules.stretched(day: day, from: 605, to: 9 * 60) == slot(540, 90)) // up: ends where you held
        #expect(rules.stretched(day: day, from: 605, to: 30 * 60) == slot(600, 840))
    }

    @Test func movingKeepsTheLengthAndStaysInTheDay() {
        #expect(rules.moved(slot(600, 90), to: "2027-03-21", start: 713) == TimeSlot(day: "2027-03-21", start: 720, duration: 90))
        #expect(rules.moved(slot(600, 90), to: day, start: 2000) == slot(1350, 90))
        #expect(rules.moved(slot(600, 90), to: day, start: 0) == slot(360, 90))
        // A night bus, 10 PM to 6 AM, can move to 11 PM.
        #expect(rules.moved(slot(1320, 480), to: day, start: 1380) == slot(1380, 480))
    }

    @Test func draggingAnEdgeKeepsTheOther() {
        #expect(rules.ending(slot(600, 60), at: 12 * 60 + 7) == slot(600, 120))
        #expect(rules.ending(slot(600, 60), at: 500) == slot(600, 15))
        #expect(rules.ending(slot(600, 60), at: 3000) == slot(600, 840))
        #expect(rules.starting(slot(600, 60), at: 9 * 60 + 8) == slot(555, 105))
        #expect(rules.starting(slot(600, 60), at: 900) == slot(645, 15))
        #expect(rules.starting(slot(600, 60), at: 0) == slot(360, 300))
    }

    @Test func everyHotelForANight() throws {
        var s = try makeMock()
        #expect(hotelsFor(s, night: "2027-03-20").map(\.title) == ["Park Hotel Tokyo"])
        #expect(hotelsFor(s, night: "2027-03-24").map(\.title) == ["Gora Ryokan"]) // check-out day is the next one's night
        #expect(hotelsFor(s, night: "2027-04-04").isEmpty)
        s.bookings["b-two"] = Booking(id: "b-two", type: .hotel, title: "Hostel", startDate: "2027-03-20", startTz: "Asia/Tokyo",
                                      endDate: "2027-03-21", endTz: "Asia/Tokyo")
        #expect(hotelsFor(s, night: "2027-03-20").count == 2)
    }
}
