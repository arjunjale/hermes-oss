// Ports of design/src/zones.test.ts, hours.test.ts and money.test.ts, plus a few checks of the
// time.ts and trips.ts helpers (which have no TS tests of their own).
import Foundation
import Testing
@testable import HermesCore

@Suite("time zones") struct ZonesTests {
    @Test func roundTripsAWallClockTime() throws {
        let ms = try #require(zonedToMs("2027-06-10", 18 * 60 + 30, "America/Los_Angeles"))
        #expect(Date(timeIntervalSince1970: Double(ms) / 1000).ISO8601Format() == "2027-06-11T01:30:00Z")
        #expect(msToZoned(ms, "America/Los_Angeles") == ZonedTime(date: "2027-06-10", min: 18 * 60 + 30))
    }

    @Test func movesAnSFODepartureOntoLondonTime() {
        // 18:30 in San Francisco (PDT, UTC-7) is 02:30 the next day in London (BST, UTC+1).
        #expect(convert("2027-06-10", 18 * 60 + 30, from: "America/Los_Angeles", to: "Europe/London") == ZonedTime(date: "2027-06-11", min: 2 * 60 + 30))
    }

    @Test func handlesWinterOffsetsAndDSTChanges() {
        #expect(convert("2027-01-10", 9 * 60, from: "Europe/London", to: "Asia/Tokyo") == ZonedTime(date: "2027-01-10", min: 18 * 60))
        // The night London springs forward (28 Mar 2027): 00:30 GMT is 09:30 in Tokyo.
        #expect(convert("2027-03-28", 30, from: "Europe/London", to: "Asia/Tokyo") == ZonedTime(date: "2027-03-28", min: 9 * 60 + 30))
        #expect(convert("2027-03-28", 3 * 60, from: "Europe/London", to: "UTC") == ZonedTime(date: "2027-03-28", min: 2 * 60))
    }

    @Test func namesZonesWithLettersNeverGMTPlus0() {
        #expect(zoneAbbr("Europe/London", date: "2027-02-06") == "GMT")
        #expect(zoneAbbr("Europe/London", date: "2027-07-01") == "BST")
        #expect(zoneAbbr("America/New_York", date: "2027-02-05") == "EST")
        #expect(zoneAbbr("America/Los_Angeles", date: "2027-07-01") == "PDT")
        #expect(zoneAbbr("Europe/Paris", date: "2027-02-06") == "CET")
        #expect(zoneAbbr("Asia/Tokyo", date: "2027-01-10") == "JST")
        #expect(zoneAbbr("Asia/Kolkata", date: "2027-01-10") == "IST")
        #expect(zoneAbbr("Europe/Istanbul", date: "2027-01-10") == "TRT")
    }
}

// 2027-03-22 is a Monday.
private let MON = "2027-03-22"
private let TUE = "2027-03-23"
private let SUN = "2027-03-21"
private func week(_ mon: [[Int]]) -> WeekHours { [[], mon, [], [], [], [], []] }

@Suite("opening hours") struct HoursTests {
    @Test func openForAVisitInsideTheHours() {
        #expect(openFor(week([[600, 1080]]), day: MON, start: 660, duration: 90) == true)
    }

    @Test func closedIfTheVisitRunsPastClosing() {
        #expect(openFor(week([[600, 1080]]), day: MON, start: 1020, duration: 90) == false)
    }

    @Test func closedAllDay() {
        #expect(openFor(week([[600, 1080]]), day: SUN, start: 660, duration: 60) == false)
        #expect(hoursLabel(week([[600, 1080]]), day: SUN) == "Closed on Sundays")
    }

    @Test func hoursPastMidnightCountForTheNextMorning() {
        let late = week([[1080, 1560]]) // Mon 18:00 – Tue 02:00
        #expect(openFor(late, day: TUE, start: 60, duration: 30) == true)
        #expect(openFor(late, day: TUE, start: 150, duration: 30) == false)
        #expect(hoursLabel(late, day: MON, twelveHour: false) == "Open 18:00–02:00")
    }

    @Test func splitHoursLunchAndDinner() {
        let split = week([[690, 870], [1050, 1320]])
        #expect(openFor(split, day: MON, start: 720, duration: 60) == true)
        #expect(openFor(split, day: MON, start: 900, duration: 60) == false)
        #expect(hoursLabel(split, day: MON, twelveHour: false) == "Open 11:30–14:30, 17:30–22:00")
    }

    @Test func unknownHoursAreNotAProblem() {
        #expect(openFor(nil, day: MON, start: 0, duration: 60) == nil)
    }
}

@Suite("money") struct MoneyTests {
    @Test func hasEveryCurrentCurrencyPopularOnesFirst() {
        #expect(currencies.count > 150)
        #expect(Array(popularCurrencies.prefix(4)) == ["USD", "EUR", "GBP", "JPY"])
        for c in ["VND", "ISK", "NZD", "BRL", "TRY", "ZAR", "MAD", "PEN", "COP", "EGP"] {
            #expect(currencies.contains { $0.code == c }, "\(c)")
        }
    }

    @Test func currenciesWithoutCentsAreStoredWholeOthersInCents() {
        #expect(noMinor("JPY") && noMinor("KRW") && noMinor("VND") && noMinor("ISK") && noMinor("CLP"))
        #expect(!(noMinor("USD") || noMinor("EUR") || noMinor("IDR")))
        #expect(toStored(1500, "JPY") == 1500)
        #expect(toStored(12.34, "USD") == 1234)
        #expect(fromStored(1234, "EUR") == 12.34)
    }

    @Test func formatsWithTheRightSymbolAndDecimals() {
        // Intl's default locale stands in as `locale`; the TS test runs under en-US.
        let en = Locale(identifier: "en_US")
        #expect(fmtMoney(1500, "JPY", locale: en)?.contains("1,500") == true)
        #expect(fmtMoney(1234, "USD", locale: en)?.contains("12.34") == true)
        #expect(fmtMoney(nil, "USD") == nil)
    }
}

@Suite("time and trip helpers") struct TimeHelperTests {
    @Test func formatsTimesOnEitherClock() {
        #expect(fmtTime(0) == "12:00 am")
        #expect(fmtTime(13 * 60 + 5) == "1:05 pm")
        #expect(fmtTime(13 * 60 + 5, twelveHour: false) == "13:05")
        #expect(hhmm(25 * 60) == "01:00")
        #expect(fmtDur(45) == "45m")
        #expect(fmtDur(120) == "2h")
        #expect(fmtDur(135) == "2h 15m")
        #expect(parseTime("9:05") == 545)
        #expect(parseTime("soon") == nil)
    }

    @Test func walksDatesAndWeeks() {
        #expect(addDays("2027-02-28", 1) == "2027-03-01")
        #expect(addDays("2028-02-28", 1) == "2028-02-29")
        #expect(addDays("2027-01-01", -1) == "2026-12-31")
        #expect(addDays("not a date", 1) == "not a date")
        #expect(weekStart("2027-03-24") == "2027-03-21") // a Wednesday; weeks start Sunday
        #expect(weekStart("2027-03-24", startsOn: 1) == "2027-03-22")
        #expect(addMonths("2027-12", 1) == "2028-01")
        #expect(monthWeeks("2027-02").first == "2027-01-31")
        #expect(fmtDay("2027-03-20") == DayLabel(weekday: "Sat", date: "20 Mar", long: "Saturday 20 March"))
        #expect(fmtMonth("2027-03") == "March 2027")
        let trip = Trip(id: "t", name: "x", startDate: "2027-03-20", endDate: "2027-04-04", tz: "Asia/Tokyo")
        #expect(tripDays(trip).count == 16)
        #expect(tripDays(Trip(id: "t", name: "x", startDate: "", endDate: "", tz: "UTC")) == [])
        #expect(tripWeeks(trip) == ["2027-03-14", "2027-03-21", "2027-03-28", "2027-04-04"])
    }

    @Test func describesWhereATripIsInTime() throws {
        // 2027-03-25 12:00 UTC is 21:00 in Tokyo.
        let now = try #require(ISO8601DateFormatter().date(from: "2027-03-25T12:00:00Z"))
        #expect(todayIn("Asia/Tokyo", now: now) == "2027-03-25")
        #expect(phaseOf(startDate: "2027-03-20", endDate: "2027-04-04", tz: "Asia/Tokyo", now: now) == .now(day: 6, of: 16))
        #expect(phaseLabel(phaseOf(startDate: "2027-03-26", endDate: "2027-04-04", tz: "Asia/Tokyo", now: now)) == "Tomorrow")
        #expect(phaseLabel(.past(ago: 90)) == "3 months ago")
        #expect(timeIn("Asia/Tokyo", twelveHour: false, now: now) == "21:00")
        #expect(fmtRange("2026-12-30", "2027-01-02") == "Wed 30 Dec 2026 – Sat 2 Jan 2027")
        #expect(tzCity("America/Los_Angeles") == "Los Angeles")
    }

    @Test func readsTheTripSettingsSchema() {
        let s = TripState(trip: Trip(id: "t", name: "x", startDate: "2027-03-20", endDate: "2027-03-21", tz: "UTC",
                                     settings: ["weekStart": "mon"]))
        #expect(tripSettings(s)["travelBuffer"]?.int == 10)
        #expect(weekStartsOn(s, prefs: ["weekStart": "trip"]) == 1)
        #expect(weekStartsOn(s, prefs: ["weekStart": "sun"]) == 0)
        #expect(boardHours(s) == DayHours(startHour: 6, endHour: 24))
    }
}
