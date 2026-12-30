import Foundation
import Testing
@testable import HermesCore

/// Sightings by the clock in one time zone, made easy to write.
private struct Day {
    var watch = FlightWatch()
    var found: [NoticedFlight] = []
    var tz = "UTC"

    static func ms(_ at: String, _ tz: String) -> Int {
        let p = at.split(separator: " ")
        return zonedToMs(String(p[0]), parseTime(String(p[1]))!, tz)!
    }

    /// At an airport, or so many kilometres north of it.
    mutating func at(_ code: String, _ time: String, north: Double = 0, within: Double = 100, speed: Double? = nil) {
        let a = airport(code: code)!
        see(Spot(lat: a.lat + north / 111.2, lon: a.lon), time, within: within, speed: speed)
    }

    mutating func see(_ p: Spot, _ time: String, within: Double = 100, speed: Double? = nil) {
        found += watch.see(Sighting(ms: Self.ms(time, tz), lat: p.lat, lon: p.lon, within: within, speed: speed))
    }

    /// Along the ground from one to the other, seen every so many minutes.
    mutating func go(_ from: String, _ to: String, _ start: String, hours: Double, every: Int = 6) {
        let a = airport(code: from)!.spot, b = airport(code: to)!.spot, t0 = Self.ms(start, tz), n = Int(hours * 60) / every
        for i in 1...n {
            let p = along(a, b, Double(i) / Double(n))
            found += watch.see(Sighting(ms: t0 + i * every * 60_000, lat: p.lat, lon: p.lon, within: 300))
        }
    }

    mutating func later(_ time: String) { if let f = watch.settle(now: Self.ms(time, tz)) { found.append(f) } }

    var said: [String] { found.map { "\($0.from)-\($0.to)\($0.sure ? "" : "?")" } }
}

@Suite("noticing flights") struct FlightWatchTests {
    @Test func oneAirportToAnother() {
        var d = Day(tz: "America/Los_Angeles")
        d.at("SFO", "2027-05-03 07:10")
        d.at("SFO", "2027-05-03 07:25", north: 1)
        d.at("LAX", "2027-05-03 10:20")
        // Not yet: it may have been passing over on the way to another.
        #expect(d.said == [])
        d.at("LAX", "2027-05-03 10:32", north: -12)
        #expect(d.said == ["SFO-LAX"])
        #expect(d.found[0].flight.date == "2027-05-03" && d.found[0].flight.depMin == nil && d.found[0].flight.source == .phone)
        // The drive on from there isn't another.
        d.go("LAX", "SAN", "2027-05-03 10:40", hours: 2.5)
        #expect(d.said == ["SFO-LAX"])
    }

    @Test func openingTheAppAfterLanding() {
        var d = Day()
        d.at("LHR", "2027-05-03 08:00")
        d.at("CDG", "2027-05-03 11:00")
        d.later("2027-05-03 11:05")
        #expect(d.said == [])
        d.later("2027-05-03 11:25")
        #expect(d.said == ["LHR-CDG"])
        d.later("2027-05-03 12:25")
        #expect(d.said.count == 1)
        // Or at once, when the phone can tell it's standing still.
        d.at("FCO", "2027-05-03 16:00", speed: 0)
        #expect(d.said == ["LHR-CDG", "CDG-FCO"])
    }

    @Test func acrossTheWorldAndBack() {
        var d = Day(tz: "America/Los_Angeles")
        d.at("SFO", "2027-05-03 22:40")
        d.at("SIN", "2027-05-04 17:20")
        d.at("SIN", "2027-05-04 17:40", north: 14)
        d.go("SIN", "KUL", "2027-05-08 09:00", hours: 4.5)
        d.at("KUL", "2027-05-12 01:00")
        d.at("HND", "2027-05-12 09:30", speed: 1)
        d.at("SFO", "2027-05-12 22:00", speed: 1)
        #expect(d.said == ["SFO-SIN", "KUL-HND", "HND-SFO"])
        // By the clock where each left.
        #expect(d.found.map(\.flight.date) == ["2027-05-04", "2027-05-12", "2027-05-13"])
    }

    @Test func drivesAreNotFlights() {
        var d = Day()
        d.at("SFO", "2027-05-03 08:00")
        d.go("SFO", "LAX", "2027-05-03 08:00", hours: 5.5)
        d.go("LAX", "LAS", "2027-05-04 08:00", hours: 4.3)
        d.go("LAS", "PHX", "2027-05-05 08:00", hours: 4.8, every: 20)
        // Dropping someone off, and across the bay.
        d.at("SFO", "2027-05-09 08:00")
        d.at("OAK", "2027-05-09 08:50")
        d.at("SJC", "2027-05-09 09:40")
        #expect(d.said == [])
    }

    @Test(arguments: [
        // The TGV and the ICE from one airport's station to another's, and past a few: at 320 km/h, seen often or hardly at all.
        ("CDG", "LYS", "Europe/Paris", 1.75, 5), ("CDG", "MRS", "Europe/Paris", 3, 10), ("CDG", "MRS", "Europe/Paris", 3, 30),
        ("FRA", "CGN", "Europe/Berlin", 0.9, 9), ("HND", "ITM", "Asia/Tokyo", 2.4, 5), ("HND", "FUK", "Asia/Tokyo", 4.9, 15), ("PEK", "PVG", "Asia/Shanghai", 4.4, 12),
    ]) func norAreFastTrains(_ from: String, _ to: String, _ tz: String, _ hours: Double, _ every: Int) {
        var d = Day(tz: tz)
        d.at(from, "2027-05-03 07:30")
        d.at(from, "2027-05-03 08:00")
        d.go(from, to, "2027-05-03 08:00", hours: hours, every: every)
        d.at(to, "2027-05-03 18:00")
        #expect(d.said == [])
    }

    @Test func aPhoneLeftOnInTheAir() {
        var d = Day()
        let a = airport(code: "SFO")!.spot, b = airport(code: "DEN")!.spot
        d.at("SFO", "2027-05-03 08:00")
        d.at("OAK", "2027-05-03 09:04", speed: 110) // climbing out over the bay
        d.see(along(a, b, 0.1), "2027-05-03 09:14", speed: 210)
        d.see(along(a, b, 0.6), "2027-05-03 10:05")
        d.see(along(a, b, 0.97), "2027-05-03 10:50", speed: 120)
        d.at("DEN", "2027-05-03 11:02")
        d.at("DEN", "2027-05-03 11:10", north: 2)
        #expect(d.said == ["SFO-DEN"])
    }

    @Test func passingOverOneOnTheWayToAnother() {
        // No speeds at all: over Oakland on the way out, over Ontario on the way in.
        var d = Day()
        d.at("SFO", "2027-05-03 08:00")
        d.at("OAK", "2027-05-03 09:04")
        d.at("ONT", "2027-05-03 10:02")
        d.at("LAX", "2027-05-03 10:14")
        d.at("LAX", "2027-05-03 10:45", north: 9)
        #expect(d.said == ["SFO-LAX"])
    }

    @Test func passingOverOneHalfWay() {
        // Dallas, an hour and a half before Cancún: no time to have stopped.
        var d = Day()
        d.at("DEN", "2027-05-03 08:00")
        d.at("DAL", "2027-05-03 10:00")
        d.at("CUN", "2027-05-03 11:55")
        d.at("CUN", "2027-05-03 12:10", north: -8)
        #expect(d.said == ["DEN-CUN"])
        // Changing planes there takes longer.
        var e = Day()
        e.at("DEN", "2027-05-03 08:00")
        e.at("DAL", "2027-05-03 10:00")
        e.at("CUN", "2027-05-03 13:20", speed: 0)
        #expect(e.said == ["DEN-DAL", "DAL-CUN"])
    }

    @Test func thePhoneComesOnInTown() {
        var d = Day()
        d.at("SFO", "2027-05-03 08:00")
        let downtown = Spot(lat: 40.758, lon: -73.985)
        d.see(downtown, "2027-05-03 15:30")
        d.see(Spot(lat: 40.76, lon: -73.98), "2027-05-03 15:45")
        #expect(d.found.count == 1 && d.found[0].from == "SFO" && nearby(d.found[0].to, "JFK") && !d.found[0].sure)
        // And one that was never seen at the airport it left from.
        var e = Day()
        e.see(Spot(lat: 37.78, lon: -122.42), "2027-05-03 06:00")
        e.at("BOS", "2027-05-03 15:00", speed: 0)
        #expect(e.said == ["SFO-BOS?"])
    }

    @Test func aNightByTheAirport() {
        var d = Day()
        d.at("ORD", "2027-05-03 19:00", north: 2)
        d.at("SEA", "2027-05-04 13:00", speed: 0)
        #expect(d.said == ["ORD-SEA?"])
    }

    @Test func connections() {
        var d = Day()
        d.at("BOS", "2027-05-03 10:00")
        d.at("ORD", "2027-05-03 13:30")
        d.at("ORD", "2027-05-03 13:50", north: 1)
        d.at("SFO", "2027-05-03 20:00")
        // On to the next with nothing in between, and both at once.
        d.at("HNL", "2027-05-04 03:00", speed: 0)
        #expect(d.said == ["BOS-ORD", "ORD-SFO", "SFO-HNL"])
    }

    @Test func nonsenseIsLeftOut() {
        var d = Day()
        d.at("SFO", "2027-05-03 08:00")
        d.at("LHR", "2027-05-03 08:20") // the wifi in the terminal used to be in London
        d.at("SFO", "2027-05-03 08:30", within: 60_000)
        d.at("LAX", "2027-05-03 07:00") // an old one, late
        d.at("SFO", "2027-05-03 09:00", speed: 0)
        #expect(d.said == [])
        #expect(d.watch.seen == Day.ms("2027-05-03 09:00", "UTC"))
    }

    @Test func itPicksUpWhereItLeftOff() throws {
        var d = Day()
        d.at("SFO", "2027-05-03 08:00")
        d.watch = try JSONDecoder().decode(FlightWatch.self, from: JSONEncoder().encode(d.watch))
        d.at("LAX", "2027-05-03 11:00")
        d.watch = try JSONDecoder().decode(FlightWatch.self, from: JSONEncoder().encode(d.watch))
        d.later("2027-05-03 12:00")
        #expect(d.said == ["SFO-LAX"])
    }
}

@Suite("noticed flights in the log") struct NoticedFlightTests {
    private func noticed(_ from: String, _ to: String, _ left: String, _ tz: String = "America/Los_Angeles", sure: Bool = true) -> NoticedFlight {
        let ms = Day.ms(left, tz)
        return NoticedFlight(from: from, to: to, left: ms, landed: ms + 5 * 3_600_000, sure: sure)
    }

    @Test func addedOnceAndFlownAtOnce() {
        var l = FlightLog()
        let n = noticed("SFO", "JFK", "2027-05-03 08:00")
        let first = l.notice(n), again = l.notice(n)
        #expect(first && !again && l.flights.count == 1)
        #expect(l.unseen.map(\.to) == ["JFK"] && l.noticed.values.first == true)
        // It has landed, though the day isn't over and there's no time to go by.
        #expect(l.flown(l.flights[0], now: Date(timeIntervalSince1970: Double(n.landed) / 1000 + 60)))
        l.remove([l.flights[0].id])
        l.notice(n)
        #expect(l.noticed.isEmpty && l.flights.isEmpty)
    }

    @Test func notWhenItsThereAlready() {
        var l = FlightLog(flights: [
            LoggedFlight(from: "SFO", to: "EWR", date: "2027-05-03", depMin: 9 * 60, number: "UA 1", source: .calendar),
            // Late, and past midnight by the time it left.
            LoggedFlight(from: "JFK", to: "BOS", date: "2027-05-06", depMin: 22 * 60 + 40, number: "B6 18", source: .email),
            LoggedFlight(from: "BOS", to: "ORD", date: "2027-05-09", depMin: 8 * 60, number: "UA 3", source: .trip),
            LoggedFlight(from: "ORD", to: "SFO", date: "2027-05-09", depMin: 12 * 60, number: "UA 4", source: .trip),
        ])
        l.notice(noticed("SFO", "LGA", "2027-05-03 12:00"))
        l.notice(noticed("JFK", "BOS", "2027-05-07 00:50", "America/New_York"))
        // The phone stayed off in Chicago.
        l.notice(noticed("BOS", "SFO", "2027-05-09 09:00", "America/New_York"))
        #expect(l.flights.count == 4)
        // These are others.
        l.notice(noticed("LGA", "SFO", "2027-05-04 09:00", "America/New_York"))
        l.notice(noticed("SFO", "JFK", "2027-05-04 20:00"))
        #expect(l.unseen.map { "\($0.from)-\($0.to)" } == ["SFO-JFK", "LGA-SFO"])
    }

    @Test func aTicketFillsItIn() {
        var l = FlightLog()
        l.notice(noticed("SFO", "LGA", "2027-05-03 08:00", sure: false))
        let id = l.flights[0].id
        let g = LoggedFlight(from: "SFO", to: "JFK", date: "2027-05-03", depMin: 8 * 60 + 20, arrMin: 17 * 60, number: "B6 916", source: .email, ref: "mail:1:0")
        let c = l.compare([FoundFlight(flight: g)])
        #expect(c[0].state == .adds(id))
        l.add(c)
        #expect(l.noticed.isEmpty)
        #expect(l.flights.count == 1 && l.flights[0].id == id && l.flights[0].to == "JFK" && l.flights[0].number == "B6 916" && l.flights[0].depMin == 500 && l.flights[0].source == .email)
    }

    @Test func theCalendarFillsItInByItself() {
        var l = FlightLog()
        l.notice(noticed("SFO", "JFK", "2027-05-03 08:00"))
        let g = LoggedFlight(from: "SFO", to: "JFK", date: "2027-05-03", depMin: 8 * 60 + 20, number: "B6 916", source: .calendar, ref: "cal:1")
        var f = FoundFlight(flight: g)
        f.calendar = "home"
        func follow() -> String? { l.follow(calendar: [f], calendars: ["home"], from: "2027-02-01", to: "2028-05-01", now: Date(timeIntervalSince1970: 1_809_500_000)).title }
        #expect(follow() == "Updated SFO to JFK from your calendar")
        #expect(l.flights.count == 1 && l.flights[0].number == "B6 916" && l.noticed.isEmpty)
        #expect(follow() == nil)
    }

    @Test func aTripAddedLaterFillsItInToo() {
        var l = FlightLog()
        l.notice(noticed("SFO", "NRT", "2027-07-01 11:30"))
        let seg = Segment(number: "NH7", from: "San Francisco (SFO)", to: "Tokyo Haneda (HND)", depDate: "2027-07-01", depTime: "11:05", fromTz: "America/Los_Angeles", arrDate: "2027-07-02", arrTime: "15:20", toTz: "Asia/Tokyo")
        var b = Booking(id: "b1", type: .flight, title: "NH 7", provider: "ANA", confirmation: "K7QX2P", startDate: "2027-07-01", startTz: "America/Los_Angeles", endDate: "2027-07-02", endTz: "Asia/Tokyo", travelers: ["m1"])
        b.segments = [seg]
        let state = TripState(trip: Trip(id: "t1", name: "Japan", startDate: "2027-07-01", endDate: "2027-07-09", tz: "Asia/Tokyo"), bookings: ["b1": b])
        for _ in 0..<2 { l.follow(trips: [(state, "m1")], now: Date(timeIntervalSince1970: 1_814_600_000)) }
        #expect(l.flights.count == 1 && l.flights[0].to == "HND" && l.flights[0].number == "NH 7" && l.flights[0].source == .trip && l.noticed.isEmpty)
    }

    @Test func itsKeptInABackup() throws {
        var l = FlightLog()
        l.notice(noticed("SFO", "JFK", "2027-05-03 08:00"))
        #expect(try JSONDecoder().decode(FlightLog.self, from: l.json()) == l)
    }
}

@Suite("a year of flights") struct ManyFlightsTests {
    /// Between a hundred of the busiest airports, however long the wait, whether or not the phone says how fast it's going.
    @Test func allNoticed() {
        let list = stride(from: 0, to: bigAirports.count, by: 3).map { bigAirports[$0] }
        var d = Day(), t = Day.ms("2027-01-01 00:00", "UTC"), want: [String] = [], n = 0
        func see(_ a: Airport, _ north: Double, _ minutes: Int, _ speed: Double?) {
            t += minutes * 60_000
            d.found += d.watch.see(Sighting(ms: t, lat: a.lat + north / 111.2, lon: a.lon, within: 200, speed: speed))
        }
        see(list[0], 0, 0, nil)
        for (a, b) in zip(list, list.dropFirst()) {
            let km = distanceKm(a.spot, b.spot)
            guard km > 300 else { t += 86_400_000 * 3; see(b, 0, 0, nil); want.append(""); continue }
            n += 1
            see(a, 1, 30, nil)
            see(b, 1, 20 + n % 5 * 60 + usualMinutes(km: km), n % 3 == 0 ? 8 : nil)
            see(b, -1, 9, nil)
            want.append("\(a.code)-\(b.code)")
        }
        #expect(n > 100)
        #expect(d.said.filter { !$0.hasSuffix("?") } == want.filter { !$0.isEmpty })
    }
}
