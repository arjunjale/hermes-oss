import Foundation
import Testing
@testable import HermesCore

private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
private let now = at("2027-06-01T12:00:00Z")

private func say(_ f: LoggedFlight) -> String {
    func t(_ m: Int?) -> String { m.map(hhmm) ?? "?" }
    return "\(f.number.isEmpty ? "-" : f.number) \(f.from) \(f.date) \(t(f.depMin)) \(f.to) \(f.arrMin == nil ? "" : f.arrDate ?? "") \(t(f.arrMin))"
}

private func flight(_ from: String, _ to: String, _ date: String, _ dep: String? = nil, _ arr: String? = nil, _ number: String = "") -> LoggedFlight {
    var f = LoggedFlight(from: from, to: to, date: date, depMin: dep.flatMap(parseTime), arrMin: arr.flatMap(parseTime), number: number)
    if f.arrMin != nil { f.arrDate = FlightLog().landingDay(f) }
    return f
}

@Suite("airports") struct AirportTableTests {
    @Test func everyoneIsSomewhere() {
        #expect(airports.count > 1900)
        #expect(Set(airports.map(\.code)).count == airports.count)
        for a in airports {
            #expect(a.code.count == 3 && !a.city.isEmpty && validZone(a.tz) && a.country.count == 2, "\(a.code)")
            #expect(abs(a.lat) <= 90 && abs(a.lon) <= 180 && !(a.lat == 0 && a.lon == 0), "\(a.code)")
            #expect(!continent(of: a.country).isEmpty, "\(a.code) \(a.country)")
        }
    }

    @Test func distances() {
        func km(_ a: String, _ b: String) -> Double { distanceKm(airport(code: a)!.spot, airport(code: b)!.spot) }
        #expect(abs(km("JFK", "LHR") - 5540) < 20)
        #expect(abs(km("SFO", "SIN") - 13_590) < 40)
        #expect(abs(km("SYD", "SCL") - 11_350) < 60)
        #expect(abs(km("LHR", "CDG") - 348) < 5)
    }

    @Test func theWayBetween() {
        let sfo = airport(code: "SFO")!.spot, hnd = airport(code: "HND")!.spot
        let mid = along(sfo, hnd, 0.5)
        #expect(mid.lat > 45 && abs(distanceKm(sfo, mid) - distanceKm(mid, hnd)) < 1)
        #expect(crossesDateLine(sfo, hnd) && !crossesEquator(sfo, hnd))
        #expect(overTheArctic(airport(code: "SFO")!.spot, airport(code: "DXB")!.spot))
        #expect(abs(bearing(Spot(lat: 0, lon: 0), Spot(lat: 0, lon: 10)) - 90) < 0.01)
    }

    @Test func overThePoleItBendsRoundIt() {
        func spot(_ c: String) -> Spot { airport(code: c)!.spot }
        // Nearly straight over the top, both ways round and across the date line.
        for (a, b) in [("SFO", "DXB"), ("DXB", "SFO"), ("SFO", "DEL"), ("JFK", "SIN"), ("ORD", "HKG")] {
            let w = FlightWay(spot(a), spot(b))
            let all = (0...200).map { w.at(Double($0) / 200) }
            #expect(all.allSatisfy { $0.lat < 82.6 }, "\(a) \(b)")
            #expect(distanceKm(all[0], spot(a)) < 1 && distanceKm(all[200], spot(b)) < 1)
            // No corners, and hardly any longer.
            let steps = zip(all, all.dropFirst()).map { distanceKm($0, $1) }
            #expect(steps.max()! < steps.min()! * 1.6 && steps.reduce(0, +) < distanceKm(spot(a), spot(b)) * 1.04, "\(a) \(b)")
        }
        let usual = FlightWay(spot("SFO"), spot("HND"))
        #expect(!usual.bends && usual.at(0.3) == along(spot("SFO"), spot("HND"), 0.3))
    }

    @Test func smallAirportsComeAfter() {
        #expect(findAirports("san").prefix(2).map(\.code) == ["SAN", "SFO"])
        #expect(findAirports("newcastle").map(\.code) == ["NCL", "NTL"])
        #expect(airport(named: "Sydney")?.code == "SYD")
        #expect(airports(city: "tokyo").map(\.code) == ["HND", "NRT"])
    }

    @Test func airlinesByAnyName() {
        #expect(airlineCode("ANA") == "NH" && airlineCode("UAL") == "UA" && airlineCode("All Nippon Airways") == "NH")
        #expect(airlineCode("United Airlines") == "UA" && airlineCode("Emirates (EK/UAE)") == "EK" && airlineCode("Air India") == "AI")
        #expect(airlineCode("Lufthansa") == "LH" && airlineCode("Nobody Air") == nil)
        #expect(airline(of: "US 1549") == "US Airways")
    }
}

@Suite("the flight log") struct FlightLogTests {
    let log = FlightLog(flights: [
        flight("SFO", "NRT", "2027-03-19", "11:40", "15:50", "UA 837"),
        flight("KIX", "SFO", "2027-04-04", "19:10", "12:15", "UA 34"),
        flight("SFO", "LAX", "2025-01-10", "08:00", "09:25", "UA 100"),
        flight("LAX", "SFO", "2025-01-12", "20:00", "21:30", "UA 101"),
        flight("SFO", "LAX", "2026-05-01"),
        flight("LAX", "SYD", "2026-05-01"),
        flight("SYD", "SFO", "2026-05-20"),
        flight("SFO", "JFK", "2027-12-24", "09:00", "17:30", "B6 16"),
    ])

    @Test func addsUp() {
        let s = log.stats(now: now)
        #expect(s.count == 7) // the last hasn't happened
        #expect(s.airports.first?.airport.code == "SFO" && s.airports.first?.flights == 6)
        #expect(s.home?.code == "SFO")
        #expect(s.routes.first?.route == Route("SFO", "LAX") && s.routes.first?.flights == 3)
        #expect(Set(s.countries.map(\.code)) == ["US", "JP", "AU"])
        #expect(s.countries.map(\.code) == ["US", "AU", "JP"])
        #expect(s.continents == ["Asia", "North America", "Oceania"])
        #expect(s.longest?.to == "SYD")
        #expect(s.domestic == 3 && s.international == 4)
        #expect(s.byYear.map(\.label) == ["2025", "2026", "2027"] && s.byYear.map(\.flights) == [2, 3, 2])
        #expect(s.byWeekday.map(\.flights).reduce(0, +) == 7)
        #expect(s.farthestFromHome?.airport.code == "SYD" && s.south?.code == "SYD")
        #expect(log.years(now: now) == [2027, 2026, 2025])
        #expect(log.stats(year: 2026, now: now).count == 3)
        #expect(log.newAirports(in: 2026, now: now).map(\.code) == ["SYD"])
        #expect(FlightLog().stats(now: now).count == 0)
    }

    @Test func times() {
        #expect(log.minutes(log.flights[0]) == 12 * 60 + 10)
        #expect(log.minutes(log.flights[1]) == 9 * 60 + 5)
        // No times: what's usual for that far.
        #expect(abs(log.minutes(log.flights[5]) - 15 * 60) < 45)
        // One that couldn't be is set aside.
        #expect(log.minutes(flight("SFO", "LAX", "2025-01-10", "08:00", "20:00")) < 100)
        #expect(!log.flown(log.flights[7], now: now) && log.flown(log.flights[0], now: now))
    }

    @Test func connectionsWithoutTimesStayInOrder() {
        let l = FlightLog(flights: [flight("LAX", "SYD", "2026-05-01"), flight("SFO", "LAX", "2026-05-01")])
        #expect(l.inOrder.map(\.from) == ["SFO", "LAX"])
        let three = FlightLog(flights: [flight("MUC", "ATH", "2026-05-02"), flight("ORD", "MUC", "2026-05-02"), flight("DSM", "ORD", "2026-05-02")])
        #expect(three.inOrder.map(\.from) == ["DSM", "ORD", "MUC"])
    }

    @Test func homeIsWhereTripsStart() {
        // Always changing planes in Denver doesn't make it home.
        let l = FlightLog(flights: (1...6).flatMap { n in [
            flight("BOI", "DEN", "2026-0\(n)-01", "08:00", "10:00"), flight("DEN", "JFK", "2026-0\(n)-01", "11:00", "16:30"),
            flight("JFK", "DEN", "2026-0\(n)-05", "08:00", "10:30"), flight("DEN", "BOI", "2026-0\(n)-05", "12:00", "13:50"),
        ] })
        #expect(l.stats(now: now).home?.code == "BOI")
    }

    @Test func theSameFlightTwice() {
        let a = flight("SFO", "NRT", "2027-03-19", "11:40", "15:50", "UA 837")
        #expect(sameFlight(a, flight("SFO", "NRT", "2027-03-19")))
        #expect(sameFlight(a, flight("SFO", "NRT", "2027-03-19", "11:45", nil, "NH 7008")))
        #expect(!sameFlight(a, flight("SFO", "NRT", "2027-03-19", "17:40")))
        #expect(!sameFlight(a, flight("SFO", "NRT", "2027-03-20", "11:40", nil, "UA 837")))
        #expect(!sameFlight(a, flight("SFO", "HND", "2027-03-19", "11:40", nil, "NH 7")))
        // The shuttle, twice in a day.
        #expect(!sameFlight(flight("SFO", "LAX", "2027-01-01", "08:00", nil, "UA 1"), flight("SFO", "LAX", "2027-01-01", nil, nil, "UA 3")))
    }

    @Test func importingAgainAddsNothing() {
        var l = log
        var g = flight("SFO", "NRT", "2027-03-19", "11:40", "15:50", "UA 837")
        #expect(l.compare([FoundFlight(flight: g)]).map(\.state) == [.known])
        g.seat = "38C"
        let found = l.compare([FoundFlight(flight: g), FoundFlight(flight: flight("CDG", "LHR", "2024-07-01")), FoundFlight(flight: flight("CDG", "LHR", "2024-07-01", "10:00", "10:20", "BA 303"))])
        #expect(found.map(\.state) == [.adds(l.flights[0].id), .new])
        #expect(found[1].flight.number == "BA 303")
        l.add(found)
        #expect(l.flights.count == 9 && l.flights[0].seat == "38C" && l.flights[0].number == "UA 837")
        #expect(l.compare(found).allSatisfy { $0.state == .known })
    }

    @Test func deletedStaysDeleted() {
        var l = FlightLog()
        var f = flight("SFO", "LAX", "2026-01-01")
        f.ref = "cal:1"
        l.flights = [f]
        l.remove([f.id])
        #expect(l.flights.isEmpty && l.dismissed == ["cal:1"])
        // Found again, it's offered but not ticked.
        let again = l.compare([FoundFlight(flight: f, origin: ""), FoundFlight(flight: flight("SFO", "JFK", "2026-02-01"), origin: "")])
        #expect(again.map(\.flight.to) == ["JFK", "LAX"] && again.allSatisfy { $0.state == .new } && again.map { $0.doubt != nil } == [false, true])
    }

    @Test func savesAndReadsBack() throws {
        var l = log
        l.airports["QZZ"] = Airport(code: "QZZ", city: "Somewhere", tz: "UTC", country: "IS", lat: 64, lon: -20)
        l.flights[0].cabin = .business; l.flights[0].note = "Window, \"clear\" skies, Fuji"
        #expect(try JSONDecoder().decode(FlightLog.self, from: l.json()) == l)
        let back = try readFlightText(l.csv(), now: now)
        #expect(back.skipped.isEmpty && back.found.count == 8)
        #expect(l.compare(back.found).allSatisfy { $0.state == .known })
        #expect(back.found.contains { $0.flight.note == l.flights[0].note && $0.flight.cabin == .business })
        #expect(try readFlightText(String(decoding: l.json(), as: UTF8.self)).log == l)
    }

    @Test func milestones() {
        let ids = log.milestones(now: now).map(\.id)
        #expect(ids.starts(with: ["first"]) && ids.contains("equator") && ids.contains("dateline") && ids.contains("ultra") && ids.contains("continents3"))
        #expect(!ids.contains("moon"))
    }

    @Test func seats() {
        #expect(seatPlace("38A") == .window && seatPlace("12C") == .aisle && seatPlace("9B") == .middle && seatPlace("Lounge") == nil)
    }

    @Test func fromTrips() {
        let seg = Segment(number: "NH7", from: "San Francisco (SFO)", to: "Tokyo Haneda (HND)", depDate: "2027-07-01", depTime: "11:05", fromTz: "America/Los_Angeles", arrDate: "2027-07-02", arrTime: "15:20", toTz: "Asia/Tokyo")
        var b = Booking(id: "b1", type: .flight, title: "NH 7", provider: "ANA", confirmation: "K7QX2P", startDate: "2027-07-01", startTz: "America/Los_Angeles", endDate: "2027-07-02", endTz: "Asia/Tokyo", travelers: ["m1"])
        b.segments = [seg]
        let trip = Trip(id: "t1", name: "Japan", startDate: "2027-07-01", endDate: "2027-07-09", tz: "Asia/Tokyo")
        var state = TripState(trip: trip, bookings: ["b1": b])
        var l = FlightLog()
        l.follow(trips: [(state, "m1")], now: now)
        #expect(l.flights.map(say) == ["NH 7 SFO 2027-07-01 11:05 HND 2027-07-02 15:20"])
        #expect(l.flights[0].code == "K7QX2P")
        // A seat you add here stays when the trip changes.
        l.flights[0].seat = "38A"
        state.bookings["b1"]!.segments![0].depTime = "12:05"
        l.follow(trips: [(state, "m1")], now: now)
        #expect(l.flights.count == 1 && l.flights[0].depMin == 725 && l.flights[0].seat == "38A")
        // Not on it, or taken out of the trip before flying: gone. After flying: it stays.
        var later = l
        l.follow(trips: [(state, "m2")], now: now)
        #expect(l.flights.isEmpty)
        later.follow(trips: [], now: at("2027-08-01T00:00:00Z"))
        #expect(later.flights.count == 1)
        // Deleted here: the trip doesn't bring it back.
        later.remove([later.flights[0].id])
        later.follow(trips: [(state, "m1")], now: now)
        #expect(later.flights.isEmpty)
    }
}

@Suite("playing flights back") struct FlightReplayTests {
    private var log: FlightLog {
        var l = FlightLog()
        l.flights = [
            flight("SFO", "LAS", "2017-06-11", "09:00", "10:30"),
            flight("LAS", "SFO", "2017-06-14", "09:00", "10:30"),
            flight("SFO", "SIN", "2019-03-01", "09:00", "18:00"),
            flight("SIN", "HND", "2021-05-01", "09:00", "17:00"),
            // Not flown yet, and somewhere unknown.
            flight("HND", "SFO", "2028-01-01", "09:00", "10:00"),
            flight("SFO", "ZZZ", "2018-01-01", "09:00", "10:00"),
        ]
        return l
    }

    @Test func oneAfterAnother() throws {
        let r = try #require(FlightReplay(log: log, now: now))
        #expect(r.flights.map(\.to) == ["LAS", "SFO", "SIN", "HND"])
        #expect(r.starts[0] == 0 && zip(r.starts, r.starts.dropFirst()).allSatisfy { $1 - $0 > 2.5 })
        // Long ones take longer, none too long.
        #expect(r.lengths[2] > r.lengths[0] && r.lengths.allSatisfy { $0 >= 2.4 && $0 <= 5 })
        #expect(abs(r.total - (r.lengths.reduce(0, +) + 4 * FlightReplay.rest)) < 1e-9)
    }

    @Test func anyMoment() throws {
        let r = try #require(FlightReplay(log: log, now: now))
        #expect(r.at(0) == .init(index: 0, part: 0) && r.at(-5) == r.at(0))
        #expect(r.airports(at: r.at(0)) == ["SFO"] && r.km(at: r.at(0)) == 0)
        let down = r.at(r.lengths[0] + 0.1)
        #expect(down == .init(index: 0, part: 1) && r.airports(at: down) == ["SFO", "LAS"])
        let half = r.at(r.starts[2] + r.lengths[2] / 2)
        #expect(half.index == 2 && abs(half.part - 0.5) < 1e-9 && r.airports(at: half) == ["SFO", "LAS"])
        #expect(abs(r.km(at: half) - (r.kms[0] + r.kms[1] + r.kms[2] / 2)) < 1e-6)
        let end = r.at(r.total + 100)
        #expect(end == .init(index: 3, part: 1) && r.airports(at: end).count == 4 && abs(r.km(at: end) - r.kms.reduce(0, +)) < 1e-6)
    }

    @Test func onlySomeYears() throws {
        let r = try #require(FlightReplay(log: log, years: [2017, 2021], now: now))
        #expect(r.flights.map(\.to) == ["LAS", "SFO", "HND"])
        #expect(r.chapters.map(\.year) == [2017, 2021] && r.chapters[0].from == 0 && r.chapters[0].to == r.chapters[1].from && r.chapters[1].to == r.total)
        // Only what those years saw.
        #expect(r.airports(at: r.at(0)) == ["SFO"] && r.airports(at: r.at(r.starts[2])) == ["SFO", "LAS", "SIN"])
        #expect(FlightReplay(log: log, years: [2018], now: now) == nil && FlightReplay(log: FlightLog(), now: now) == nil)
    }

    @Test func aFlightBackAndForward() throws {
        let r = try #require(FlightReplay(log: log, now: now))
        #expect(r.next(after: 0) == r.starts[1] && r.next(after: r.starts[3]) == r.total)
        // Well into a flight it goes back to its start; just into it, to the one before.
        #expect(r.previous(before: r.starts[2] + 1.5) == r.starts[2] && r.previous(before: r.starts[2] + 0.2) == r.starts[1] && r.previous(before: 0.1) == 0)
    }
}

@Suite("flights as trips") struct FlightTripTests {
    private func trips(_ f: [LoggedFlight], names: [String: String] = [:]) -> [FlightTrip] { FlightLog(flights: f).trips(names: names) }
    private func say(_ t: [FlightTrip]) -> [String] { t.map { "\($0.title): \($0.path.joined(separator: " "))" } }

    @Test func thereAndBack() {
        let t = trips([
            flight("SFO", "NRT", "2027-03-19", "11:40", "15:50"), flight("KIX", "SFO", "2027-04-04", "19:10", "12:15"),
            flight("SFO", "LAX", "2025-01-10", "08:00", "09:25"), flight("LAX", "OAK", "2025-01-12", "20:00", "21:30"),
            flight("SFO", "LAX", "2026-05-01"), flight("LAX", "SYD", "2026-05-01"), flight("SYD", "SFO", "2026-05-20"),
        ])
        // Oakland is home as much as San Francisco is.
        #expect(say(t) == ["Los Angeles: SFO LAX OAK", "Sydney: SFO LAX SYD SFO", "Tokyo: SFO NRT KIX SFO"])
        #expect(t[1].stops.map(\.code) == ["SFO", "LAX", "SYD"])
        #expect(t[1].stops.map(\.part) == [.startAndEnd, .connection, .stay(nights: 19)])
        // Osaka is where it left from, by train.
        #expect(t[2].stops.map(\.part) == [.startAndEnd, .stay(nights: 15), .onward])
        #expect(t[2].start == "2027-03-19" && t[2].end == "2027-04-04")
    }

    @Test func severalPlaces() {
        #expect(say(trips([
            flight("SFO", "LHR", "2024-06-01", "16:00", "10:30"), flight("LHR", "FCO", "2024-06-05", "09:00", "12:30"),
            flight("FCO", "ATH", "2024-06-09", "09:00", "12:00"), flight("ATH", "SFO", "2024-06-14", "10:00", "14:00"),
        ])) == ["London, Rome & Athens: SFO LHR FCO ATH SFO"])
        #expect(say(trips([
            flight("SFO", "DEL", "2024-06-01"), flight("DEL", "BOM", "2024-06-05"), flight("BOM", "GOI", "2024-06-09"), flight("GOI", "BLR", "2024-06-14"), flight("BLR", "SFO", "2024-06-20"),
        ])) == ["India: SFO DEL BOM GOI BLR SFO"])
    }

    @Test func aMonthAwayIsStillOneTrip() {
        // A base to come and go from isn't home, unless you stay.
        #expect(say(trips([
            flight("SFO", "DEL", "2024-06-01"), flight("DEL", "GOI", "2024-06-25"), flight("GOI", "DEL", "2024-06-29"), flight("DEL", "SFO", "2024-07-04"), flight("SFO", "LAX", "2024-10-04"), flight("LAX", "SFO", "2024-10-06"),
        ])) == ["Delhi & Goa: SFO DEL GOI DEL SFO", "Los Angeles: SFO LAX SFO"])
    }

    @Test func aTermAbroadAndMoving() {
        let t = say(trips([
            flight("SFO", "SEA", "2023-05-01"), flight("SEA", "SFO", "2023-05-04"),
            flight("SFO", "BCN", "2023-09-01"), flight("BCN", "FCO", "2023-09-22"), flight("FCO", "BCN", "2023-09-24"),
            flight("BCN", "LIS", "2023-10-13"), flight("LIS", "BCN", "2023-10-15"), flight("BCN", "AMS", "2023-11-10"), flight("AMS", "BCN", "2023-11-12"),
            flight("BCN", "SFO", "2023-12-20"), flight("SFO", "SEA", "2024-05-01"), flight("SEA", "SFO", "2024-05-04"),
            // To New York for good.
            flight("SFO", "JFK", "2024-08-01"), flight("EWR", "MIA", "2024-11-01"), flight("MIA", "LGA", "2024-11-04"), flight("JFK", "SFO", "2025-03-01"), flight("SFO", "JFK", "2025-03-08"),
        ]))
        #expect(t == ["Seattle: SFO SEA SFO", "Barcelona: SFO BCN", "Rome: BCN FCO BCN", "Lisbon: BCN LIS BCN", "Amsterdam: BCN AMS BCN", "Barcelona: BCN SFO", "Seattle: SFO SEA SFO",
                      "New York: SFO JFK", "Miami: EWR MIA LGA", "San Francisco: JFK SFO JFK"])
    }

    @Test func whatsMissing() {
        // The way back from London, and the way out to Denver, aren't in the log.
        #expect(say(trips([
            flight("SFO", "LAX", "2024-01-01"), flight("LAX", "SFO", "2024-01-04"), flight("SFO", "LHR", "2024-04-01"), flight("SFO", "BOS", "2024-07-01"), flight("BOS", "SFO", "2024-07-04"), flight("DEN", "SFO", "2024-10-01"),
        ])) == ["Los Angeles: SFO LAX SFO", "London: SFO LHR", "Boston: SFO BOS SFO", "Denver: DEN SFO"])
        #expect(say(trips([
            flight("JFK", "SFO", "2024-01-01"), flight("SFO", "JFK", "2024-01-08"), flight("CUN", "BOS", "2024-05-29"), flight("LGA", "ORD", "2024-11-01"), flight("ORD", "LGA", "2024-11-04"),
        ])) == ["San Francisco: JFK SFO JFK", "Cancún: CUN BOS", "Chicago: LGA ORD LGA"])
        // Years without a flight say nothing about living in Iceland.
        #expect(say(trips([
            flight("SFO", "LAS", "2017-06-11"), flight("JFK", "KEF", "2017-09-02"), flight("SFO", "LHR", "2023-06-01"), flight("LHR", "SFO", "2023-06-15"),
        ])) == ["Las Vegas: SFO LAS", "Reykjavík: JFK KEF", "London: SFO LHR SFO"])
        #expect(trips([]).isEmpty)
        #expect(say(trips([flight("SFO", "LAX", "2024-01-01")])) == ["Los Angeles: SFO LAX"])
        #expect(say(trips([flight("SFO", "ZZZ", "2024-01-01"), flight("ZZZ", "SFO", "2024-01-05")])) == ["ZZZ: SFO ZZZ SFO"])
    }

    @Test func changingPlanesAtHome() {
        // Two hours at home on the way isn't getting home.
        #expect(say(trips([
            flight("SFO", "LAS", "2024-01-01", "08:00", "09:30"), flight("LAS", "SFO", "2024-01-04", "08:00", "09:40"), flight("SFO", "SEA", "2024-01-04", "11:40", "13:50"), flight("SEA", "SFO", "2024-01-08", "08:00", "10:10"),
        ])) == ["Las Vegas & Seattle: SFO LAS SFO SEA SFO"])
    }

    @Test func yourWordGoesFirst() {
        var l = FlightLog(flights: [
            flight("SFO", "LAX", "2024-01-01"), flight("LAX", "SFO", "2024-01-04"), flight("SFO", "BOS", "2024-01-06"), flight("BOS", "SFO", "2024-01-09"),
        ])
        #expect(l.trips().count == 2)
        l.tripStarts[l.flights[2].id] = false
        #expect(say(l.trips()) == ["Los Angeles & Boston: SFO LAX SFO BOS SFO"])
        l.tripStarts[l.flights[1].id] = true
        l.tripNames[l.flights[1].id] = "Birthday"
        #expect(l.trips().map(\.title) == ["Los Angeles", "Birthday"])
        // Taking out the flight it was said about doesn't lose it.
        l.remove([l.flights[1].id])
        #expect(l.trips().map(\.title) == ["Los Angeles", "Birthday"] && l.tripStarts.count == 1)
        let back = try? JSONDecoder().decode(FlightLog.self, from: l.json())
        #expect(back == l)
    }

    @Test func bookedInATrip() {
        var f = [flight("SFO", "HND", "2027-03-19"), flight("KIX", "SFO", "2027-04-04"), flight("SFO", "LAX", "2027-04-04"), flight("LAX", "SFO", "2027-04-08")]
        for i in f.indices { f[i].ref = "trip:\(i < 3 ? "t1" : "t2"):b\(i):0" }
        let t = trips(f, names: ["t1": "Japan with friends"])
        #expect(t.map(\.title) == ["Japan with friends", "Los Angeles"] && t.map(\.flights.count) == [3, 1] && t[0].booked == "t1")
    }

    @Test func oneSplitMakesOneMoreTrip() {
        var log = FlightLog(flights: [
            flight("SFO", "SEA", "2023-01-04"), flight("SEA", "SFO", "2023-01-08"),
            flight("SFO", "ICN", "2024-10-04"), flight("ICN", "SIN", "2024-10-08"),
            flight("SIN", "DPS", "2024-10-16"), flight("DPS", "SIN", "2024-10-20"), flight("SIN", "SFO", "2024-10-22"),
        ])
        #expect(log.trips().map(\.flights.count) == [2, 5])
        // Back in Singapore, where the second one starts, it goes on home.
        log.tripStarts[log.flights[4].id] = true
        #expect(log.trips().map(\.flights.count) == [2, 2, 3])
        // And joining the first two leaves the rest alone.
        log.tripStarts[log.flights[2].id] = false
        #expect(log.trips().map(\.flights.count) == [4, 3])
    }

    @Test func aBackupKeepsWhatYouSaid() throws {
        var log = FlightLog(flights: [
            flight("SFO", "DEN", "2026-08-14"), flight("DEN", "BOS", "2026-08-17"), flight("BOS", "SFO", "2026-08-21"),
            flight("SFO", "SEA", "2026-10-02"), flight("SEA", "SFO", "2026-10-04"),
        ])
        log.tripStarts[log.flights[1].id] = true
        log.tripNames[log.flights[1].id] = "Reunion"
        var other = FlightLog()
        other.add(other.compare(try readFlightFile(log.json()).found))
        #expect(other.trips().map(\.title) == log.trips().map(\.title))
        #expect(other.trips().map(\.title) == ["Denver", "Reunion", "Seattle"])
    }
}

@Suite("following a calendar") struct FollowCalendarTests {
    private func event(_ id: String, _ from: String, _ to: String, _ date: String, _ dep: String, _ arr: String, _ number: String) -> FoundFlight {
        var f = flight(from, to, date, dep, arr, number)
        f.source = .calendar
        f.ref = "cal:\(id)"
        var x = FoundFlight(flight: f, origin: "\(number) \(from)-\(to)")
        x.calendar = "home"
        return x
    }
    private func follow(_ l: inout FlightLog, _ e: [FoundFlight], calendars: Set<String> = ["home"]) -> CalendarNews {
        l.follow(calendar: e, calendars: calendars, from: "2027-03-01", to: "2028-07-01", now: now)
    }

    @Test func addsOnceAndKeepsUp() {
        var l = FlightLog()
        let out = event("1", "SFO", "NRT", "2027-07-01", "11:00", "14:00", "UA 837"), back = event("2", "NRT", "SFO", "2027-07-12", "17:00", "10:00", "UA 838")
        #expect(follow(&l, [out, back]).title == "Added 2 flights from your calendar")
        #expect(follow(&l, [out, back]).title == nil && l.flights.count == 2)
        // A week later, at another time: the same flight, moved, with what you've filled in.
        l.flights[0].seat = "31A"
        let was = l.flights.first { $0.from == "SFO" }!.id
        let news = follow(&l, [event("1", "SFO", "NRT", "2027-07-08", "12:00", "15:00", "UA 837"), back])
        #expect(news.title == "Updated SFO to NRT from your calendar" && l.flights.count == 2 && l.flights.contains { $0.id == was && $0.date == "2027-07-08" && $0.depMin == 720 })
        #expect(l.flights.contains { $0.seat == "31A" })
    }

    @Test func yourChangesStay() {
        var l = FlightLog()
        let e = event("1", "SFO", "NRT", "2027-07-01", "11:00", "14:00", "UA 837")
        _ = follow(&l, [e])
        l.flights[0].date = "2027-07-20"
        l.flights[0].depMin = 600
        #expect(follow(&l, [e]).title == nil && l.flights.count == 1 && l.flights[0].date == "2027-07-20")
        // Deleted stays deleted.
        l.remove([l.flights[0].id])
        #expect(follow(&l, [e]).title == nil && l.flights.isEmpty)
    }

    @Test func goneFromTheCalendar() {
        var l = FlightLog()
        let past = event("0", "SFO", "LAX", "2027-05-01", "08:00", "09:30", "UA 1"), next = event("1", "SFO", "NRT", "2027-07-01", "11:00", "14:00", "UA 837")
        _ = follow(&l, [past, next])
        // A calendar that's switched off or hasn't loaded says nothing about its flights.
        #expect(follow(&l, [], calendars: []).title == nil && l.flights.count == 2)
        // Another event for the same flight keeps it.
        l.flights[1].seat = "31A"
        l.flights[0].seat = "31A"
        #expect(follow(&l, [past, event("9", "SFO", "NRT", "2027-07-01", "11:00", "14:00", "UA 837")]).title == nil && l.flights.count == 2 && l.flights.allSatisfy { $0.seat == "31A" })
        // One you've flown stays, whatever happens to its event.
        #expect(follow(&l, []).title == "Took out SFO to NRT, gone from your calendar" && l.flights.map(\.to) == ["LAX"])
    }

    @Test func onlySureOnes() {
        var l = FlightLog(flights: [flight("SFO", "NRT", "2027-07-01", "11:00", "14:00", "UA 837")])
        var doubt = event("1", "SFO", "LHR", "2027-08-01", "11:00", "14:00", "BA 286")
        doubt.doubt = "London has more than one airport"
        // One that's in the log from elsewhere isn't added again, or taken out.
        #expect(follow(&l, [doubt, event("2", "SFO", "NRT", "2027-07-01", "11:00", "14:00", "UA 837")]).title == nil && l.flights.count == 1)
        #expect(follow(&l, []).title == nil && l.flights.count == 1)
    }
}

@Suite("searching flights") struct FlightSearchTests {
    let log: FlightLog = {
        var a = flight("EWR", "OSL", "2026-02-01", "19:00", "08:30", "SK 908"); a.cabin = .business; a.seat = "2A"
        var b = flight("OSL", "EWR", "2026-02-10", "11:00", "13:20", "SK 907"); b.seat = "22E"; b.aircraft = "Airbus A330-300"
        return FlightLog(flights: [a, b, flight("SFO", "NRT", "2027-03-19", "11:40", "15:50", "UA 837"), flight("SFO", "LAX", "2027-05-10", "08:00", "09:25", "WN 5")])
    }()

    private func find(_ s: String) -> [String] { log.search(s, now: now).map { "\($0.from)\($0.to)" } }

    @Test func words() {
        #expect(find("longest flight this year") == ["SFONRT"])
        #expect(find("via OSL") == ["OSLEWR", "EWROSL"])
        #expect(find("from EWR last year in business") == ["EWROSL"])
        #expect(find("to tokyo") == ["SFONRT"])
        #expect(find("japan") == ["SFONRT"])
        #expect(find("united") == ["SFONRT"] && find("ua 837") == ["SFONRT"] && find("ua837") == ["SFONRT"])
        #expect(find("a330") == ["OSLEWR"])
        #expect(find("march") == ["SFONRT"] && find("2026").count == 2 && find("since 2027").count == 2)
        #expect(find("middle seat") == ["OSLEWR"] && find("overnight") == ["EWROSL"])
        #expect(find("domestic") == ["SFOLAX"] && find("shortest") == ["SFOLAX"])
        #expect(find("southwest") == ["SFOLAX"])
        #expect(find("atlantis").isEmpty)
        #expect(find("").count == 4)
    }
}

@Suite("flights in a calendar") struct CalendarFlightTests {
    private func read(_ title: String, _ location: String = "", _ notes: String = "", _ start: String = "2027-03-19T18:40:00Z", _ end: String = "2027-03-20T06:50:00Z", allDay: Bool = false, tz: String = "America/Los_Angeles") -> String {
        guard let f = readFlight(CalendarEvent(id: "e", title: title, location: location, notes: notes, start: at(start), end: at(end), allDay: allDay, tz: tz)) else { return "none" }
        return say(f.flight) + (f.doubt.map { " ? \($0)" } ?? "")
    }

    @Test func waysTheyreWritten() {
        let want = "UA 837 SFO 2027-03-19 11:40 NRT 2027-03-20 15:50"
        #expect(read("UA837 SFO to NRT", "San Francisco (SFO)") == want)
        #expect(read("Flight to Narita (UA 837)", "San Francisco SFO") == want)
        #expect(read("Flight: UA 837 from SFO to NRT") == want)
        #expect(read("✈ SFO→NRT • UA 837") == want)
        #expect(read("United 837 (SFO - NRT)") == want)
        #expect(read("SFO-NRT", "", "United Airlines flight 837\nConfirmation: LQ7RTE") == want)
        #expect(read("United Airlines flight UA837", "", "Depart: San Francisco (SFO)\nArrive: Tokyo (NRT)") == want)
        #expect(read("Flight to Tokyo (UA 837)", "San Francisco SFO", "Departs SFO, arrives NRT") == want)
        #expect(read("SFO ✈️ NRT") == "- SFO 2027-03-19 11:40 NRT 2027-03-20 15:50")
    }

    @Test func saysWhenItsGuessing() {
        #expect(read("Flight to Tokyo (UA 837)", "San Francisco SFO") == "UA 837 SFO 2027-03-19 11:40 HND 2027-03-20 15:50 ? Tokyo has more than one airport")
        #expect(read("UA 837") == "UA 837  2027-03-19 11:40  2027-03-20 ? ? Which airports?".replacingOccurrences(of: "2027-03-20 ? ?", with: " ? ?"))
        #expect(read("Flight to Denver", "San Francisco", "", "2027-03-19T18:40:00Z", "2027-03-19T21:10:00Z") == "- SFO 2027-03-19 11:40 DEN 2027-03-19 15:10 ? No flight number")
        #expect(read("Flight to Denver") == "-  2027-03-19 11:40 DEN  ? ? Where from?")
    }

    @Test func theQuickLookMissesNothing() {
        for t in ["UA837 SFO to NRT", "Flight to Narita (UA 837)", "✈ SFO→NRT • UA 837", "United 837 (SFO - NRT)", "SFO-NRT", "SFO ✈️ NRT", "UA 837", "6E 2134", "Flight to Denver", "Vol AF 83"] {
            #expect(mayBeFlight(title: t, location: "", notes: ""), "\(t)")
        }
        #expect(mayBeFlight(title: "United 837", location: "San Francisco International Airport", notes: ""))
        for t in ["Dentist", "Lunch with Sam", "Room 204", "Standup"] { #expect(!mayBeFlight(title: t, location: "", notes: ""), "\(t)") }
    }

    @Test func aNumberAloneTakesItsAirportsFromAnother() {
        let bare = readFlight(CalendarEvent(id: "1", title: "UA 837", start: at("2026-03-19T18:40:00Z"), end: at("2026-03-20T06:50:00Z")))!
        let full = readFlight(CalendarEvent(id: "2", title: "UA837 SFO to NRT", start: at("2027-03-19T18:40:00Z"), end: at("2027-03-20T06:50:00Z")))!
        let done = FlightLog().completed([bare, full])
        #expect(done[0].flight.from == "SFO" && done[0].flight.to == "NRT" && done[0].doubt != nil && done[1].doubt == nil)
    }

    @Test func aCityWithSeveralAirportsSettlesOnTheOneYouUse() {
        let out = readFlight(CalendarEvent(id: "1", title: "Flight to London (BA 286)", location: "San Francisco SFO", start: at("2026-07-10T23:20:00Z"), end: at("2026-07-11T09:45:00Z")))!
        let back = readFlight(CalendarEvent(id: "2", title: "BA 2590 LGW-SFO", start: at("2026-07-24T10:15:00Z"), end: at("2026-07-24T21:20:00Z")))!
        #expect(out.doubt != nil && back.doubt == nil)
        let done = FlightLog().completed([out, back])
        #expect(done[0].flight.to == "LGW" && done[0].doubt == nil)
        // Another airline's airport says nothing about this one.
        var log = FlightLog()
        log.flights = [flight("SFO", "LGW", "2024-01-01", "VS 20")]
        #expect(log.completed([out])[0].doubt != nil)
    }

    @Test func sharesAddUpToAHundred() {
        #expect(percentages([52, 2, 2]) == [93, 4, 3] || percentages([52, 2, 2]) == [93, 3, 4])
        #expect(percentages([1, 1, 1]).reduce(0, +) == 100 && percentages([5]) == [100] && percentages([0, 0]) == [0, 0])
    }

    @Test func notFlights() {
        for t in ["Pick up Mom from SFO, UA 837", "Check in for flight to Tokyo", "Dentist", "Lunch at LAX Coffee", "SAT - SUN camping", "Team sync Q3 2027", "Uber to SFO", "Canceled: UA 837 SFO to NRT",
                  "Flight club", "Book flight to Tokyo", "Dinner with AA group 12", "Move out of apt 4B 200 Main St"] {
            #expect(read(t) == "none", "\(t)")
        }
    }

    @Test func allDayAndOddTimes() {
        #expect(read("Flight SFO-NRT UA837", "", "", "2027-03-19T07:00:00Z", "2027-03-20T07:00:00Z", allDay: true) == "UA 837 SFO 2027-03-19 ? NRT  ?")
        // Both ends' local times written in one zone: 11:40 to 15:50 the next day.
        #expect(read("UA837 SFO to NRT", "", "", "2027-03-19T18:40:00Z", "2027-03-20T22:50:00Z") == "UA 837 SFO 2027-03-19 11:40 NRT 2027-03-20 15:50")
        // An hour's placeholder: when it leaves is all it says.
        #expect(read("UA837 SFO to NRT", "", "", "2027-03-19T18:40:00Z", "2027-03-19T19:40:00Z") == "UA 837 SFO 2027-03-19 11:40 NRT  ?")
    }

    @Test func calendarFile() throws {
        let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:abc@airline
        SUMMARY:BA 286 San Francisco to
          London
        LOCATION:San Francisco International (SFO)
        DESCRIPTION:Booking reference: X7YZ2Q\\nSFO to LHR\\, Terminal 5\\nSeat 38K
        DTSTART;TZID=America/Los_Angeles:20260704T194500
        DTEND;TZID=Europe/London:20260705T141000
        BEGIN:VALARM
        DESCRIPTION:Reminder
        END:VALARM
        END:VEVENT
        BEGIN:VEVENT
        UID:def
        STATUS:CANCELLED
        SUMMARY:BA 287 LHR to SFO
        DTSTART:20260710T100000Z
        DTEND:20260710T210000Z
        END:VEVENT
        END:VCALENDAR
        """
        let f = try readFlightText(ics)
        #expect(f.found.map { say($0.flight) } == ["BA 286 SFO 2026-07-04 19:45 LHR 2026-07-05 14:10"])
        #expect(f.found[0].flight.seat == "38K" && f.found[0].flight.code == "X7YZ2Q" && f.found[0].doubt == nil)
    }
}

@Suite("flights in email") struct MailFlightTests {
    private let jsonLD = """
    <html><head><script type="application/ld+json">[{"@context":"http://schema.org","@type":"FlightReservation","reservationNumber":"LQ7RTE","reservationStatus":"http://schema.org/ReservationConfirmed","airplaneSeat":"38C","airplaneSeatClass":{"@type":"AirplaneSeatClass","name":"Business"},"underName":{"@type":"Person","name":"Sam"},
    "reservationFor":{"@type":"Flight","flightNumber":"837","airline":{"@type":"Airline","name":"United Airlines","iataCode":"UA"},"departureAirport":{"@type":"Airport","name":"San Francisco","iataCode":"SFO"},"departureTime":"2027-03-19T11:40:00-07:00","arrivalAirport":{"@type":"Airport","name":"Tokyo Narita","iataCode":"NRT"},"arrivalTime":"2027-03-20T15:50:00+09:00"}}]</script></head><body>Hi</body></html>
    """

    @Test func theDataAirlinesSend() {
        let r = readFlights(Mail(id: "m", subject: "Your itinerary", sent: at("2027-01-03T10:00:00Z"), html: jsonLD))
        #expect(r.found.map { say($0.flight) } == ["UA 837 SFO 2027-03-19 11:40 NRT 2027-03-20 15:50"])
        #expect(r.found[0].flight.seat == "38C" && r.found[0].flight.cabin == .business && r.found[0].flight.code == "LQ7RTE" && r.found[0].doubt == nil)
    }

    @Test func utcTimesAreMovedToTheAirport() {
        let html = jsonLD.replacingOccurrences(of: "11:40:00-07:00", with: "18:40:00Z").replacingOccurrences(of: "2027-03-20T15:50:00+09:00", with: "2027-03-20T06:50:00Z")
        #expect(readFlights(Mail(id: "m", sent: at("2027-01-03T10:00:00Z"), html: html)).found.map { say($0.flight) } == ["UA 837 SFO 2027-03-19 11:40 NRT 2027-03-20 15:50"])
    }

    @Test func dataOnTheTags() {
        let html = """
        <div itemscope itemtype="http://schema.org/FlightReservation"><meta itemprop="reservationNumber" content="RXJ34P"/><link itemprop="reservationStatus" href="http://schema.org/Confirmed"/>
        <div itemprop="reservationFor" itemscope itemtype="http://schema.org/Flight"><meta itemprop="flightNumber" content="110"/>
        <div itemprop="airline" itemscope itemtype="http://schema.org/Airline"><meta itemprop="name" content="JetBlue"/><meta itemprop="iataCode" content="B6"/></div>
        <div itemprop="departureAirport" itemscope itemtype="http://schema.org/Airport"><meta itemprop="name" content="Boston"/><meta itemprop="iataCode" content="BOS"/></div>
        <meta itemprop="departureTime" content="2025-08-02T07:15:00-04:00"/>
        <div itemprop="arrivalAirport" itemscope itemtype="http://schema.org/Airport"><span itemprop="name">San Juan</span><meta itemprop="iataCode" content="SJU"/></div>
        <meta itemprop="arrivalTime" content="2025-08-02T11:05:00-04:00"/></div></div>
        """
        #expect(readFlights(Mail(id: "m", sent: at("2025-06-03T10:00:00Z"), html: html)).found.map { say($0.flight) } == ["B6 110 BOS 2025-08-02 07:15 SJU 2025-08-02 11:05"])
    }

    @Test func fromTheWordsWhenThereIsNoData() {
        let html = """
        <style>.x{color:red}</style><table><tr><td>Confirmation code: <b>GH4T9K</b></td></tr>
        <tr><td>Sat, Aug 2, 2025</td></tr><tr><td>DL 420</td><td>New York (JFK) 8:05 AM</td><td>&rarr;</td><td>Los Angeles (LAX) 11:20 AM</td></tr></table>
        """
        let r = readFlights(Mail(id: "m", subject: "Your Flight Receipt", sent: at("2025-06-03T10:00:00Z"), html: html))
        #expect(r.found.map { say($0.flight) } == ["DL 420 JFK 2025-08-02 08:05 LAX 2025-08-02 11:20"])
        #expect(r.found[0].flight.code == "GH4T9K" && r.found[0].doubt == nil)
    }

    /// What a plain email says, from the airline whose address it's from.
    private func said(_ text: String, from: String = "x@example.com", sent: String = "2027-01-03T10:00:00Z") -> [String] {
        readFlights(Mail(id: "m", from: from, subject: "Your trip", sent: at(sent), text: text)).found.map { say($0.flight) }
    }

    /// "FI 614" could be a word and a number, but not from Icelandair.
    @Test func anAirlinesOwnCodeThatLooksLikeAWord() {
        let text = "Booking reference: K7TT2P\nFri, May 10, 2024\nFI 614  New York (JFK) 8:35 PM  Reykjavik (KEF) 6:20 AM +1\n"
        #expect(said(text, from: "Icelandair <no-reply@icelandair.is>", sent: "2024-03-03T10:00:00Z") == ["FI 614 JFK 2024-05-10 20:35 KEF 2024-05-11 06:20"])
    }

    /// The codes at the foot of an email, a card's number and a tax aren't flights or days.
    @Test func smallPrintIsNotAFlight() {
        #expect(said("Departure date: March 19, 2027\nFrom: New York/Newark (EWR)\nTo: Charlotte (CLT)\n\n530001 ET01 20270318 0a1b2c", from: "United Airlines <x@enews.united.com>", sent: "2027-03-18T10:00:00Z").isEmpty)
        #expect(said("Wed, 27OCT\nDELTA 1782\nSEATTLE\n9:45pm NYC-KENNEDY\n6:03am\n\nMETHOD OF PAYMENT\nCA************1234 $138.40 USD\nUnited States - September 11th Security Fee $5.60 USD\n\nWed 27 Oct 2027 SEA-JFK",
                     from: "Delta Air Lines <x@t.delta.com>", sent: "2027-08-06T10:00:00Z").allSatisfy { $0.hasPrefix("DL 1782 SEA 2027-10-27") })
        // A partner's flight in full still counts.
        #expect(said("AF0009\nFri, May 7, 2027\nNew York (JFK) 7:30 PM\nParis (CDG) 8:55 AM +1", from: "Delta Air Lines <x@t.delta.com>") == ["AF 9 JFK 2027-05-07 19:30 CDG 2027-05-08 08:55"])
    }

    /// "Tokyo (Haneda) to New York (JFK)", then "HND - JFK": the pair says which way.
    @Test func theWayTwoCodesPoint() {
        #expect(said("We are sending a mobile boarding pass for the following: SAT., APR. 10, / NH0160 / Tokyo (Haneda) to New York (JFK).\nBoarding Pass\nFlight: NH0160 HND - JFK\nUA Marketing\nDate: 10APR\nSchedule Time: 22:45\nBoarding Time: 22:15",
                     from: "ANA <x@121.ana.co.jp>", sent: "2027-04-09T14:00:00Z").map { String($0.prefix(21)) } == ["NH 160 HND 2027-04-10"])
    }

    @Test func boardingTimeOverTheTime() {
        #expect(said("""
        Flight:
        UX92

        Latest Boarding Time:
        20:45

        From:
        NEW YORK JOHN F KENNEDY
        Terminal 4
        24 Jul 2027 - 22:05

        To:
        MADRID ADOLFO SUAREZ BARAJAS
        Terminal 1
        25 Jul 2027 - 11:20
        """, from: "Air Europa <x@aireuropa.com>", sent: "2027-07-24T20:00:00Z") == ["UX 92 JFK 2027-07-24 22:05 MAD 2027-07-25 11:20"])
    }

    /// A friend's ticket, sent on so you know when they land, isn't a flight you took.
    @Test func aFriendsOwnTicket() {
        func doubts(_ from: String, _ passenger: String, note: String = "") -> [String?] {
            let text = note + "---------- Forwarded message ---------\nFrom: JetBlue <x@email.jetblue.com>\nDate: Mon, Jan 4, 2027 at 8:00 PM\nSubject: Your trip\nTo: <someone@example.com>\n\nPassenger: \(passenger)\nFlight: 0688\nDate: Mar 17, 2027\nLAS 1:30 PM\nJFK 9:49 PM"
            return readFlights(Mail(id: "m", from: from, subject: "Fwd: Your trip", sent: at("2027-01-05T10:00:00Z"), text: text)).found.map(\.doubt)
        }
        #expect(doubts("Robin Vale <rv@example.com>", "ROBIN VALE") == ["Forwarded by Robin Vale, so it may be their flight"])
        #expect(doubts("R Vale <rv@example.com>", "ROBIN ALEX VALE") == ["Forwarded by R Vale, so it may be their flight"])
        #expect(doubts("Robin Vale <rv@example.com>", "VALE/ROBIN") == ["Forwarded by Robin Vale, so it may be their flight"])
        // Booked for you by somebody else.
        #expect(doubts("Robin Vale <rv@example.com>", "SAM OKORO") == [nil])
        #expect(doubts("rv@example.com", "ROBIN VALE") == [nil])
        #expect(doubts("Robin Vale <rv@example.com>", "SAM OKORO", note: "See you there!\nRobin Vale\n\n") == [nil])
    }

    @Test func codesStackedOverEachFlight() {
        #expect(said("""
        Your confirmation code is QWERTZ
        BOS
        SJU
        Flight 0761
        Sat, Mar 13
        6:05am
        Terminal: C
        -
        Sat, Mar 13
        11:10am
        SJU
        JFK
        Flight 1204
        Wed, Mar 17
        11:58pm
        Terminal: A
        -
        Thu, Mar 18
        2:55am
        Your Traveler Details
        Boston
        BOS
        San Juan
        SJU
        Flight # 0761
        San Juan
        SJU
        New York
        JFK
        Flight # 1204
        """, from: "JetBlue <trips@email.jetblue.com>") == ["B6 761 BOS 2027-03-13 06:05 SJU 2027-03-13 11:10", "B6 1204 SJU 2027-03-17 23:58 JFK 2027-03-18 02:55"])
    }

    @Test func columnsWithWideGaps() {
        #expect(said("""
        SAN               BOS
        San Diego, CA
        Terminal: 2           Boston, MA
        Date          Mon, Apr 5
        Departs          10:25am
        Arrives          6:54pm
        Flight          419
        """, from: "JetBlue <trips@email.jetblue.com>") == ["B6 419 SAN 2027-04-05 10:25 BOS 2027-04-05 18:54"])
    }

    @Test func theOldTimesAndTheNew() {
        #expect(said("""
        There's been a change to your flight FI631.
        ## Your previous itinerary
        | FI 631 - Boston BOS |
        | KEF |
        | BOS |
        | Mon 14 Jun 2027 17:00 Keflavik | Mon 14 Jun 2027 19:05 Boston, Terminal E |
        ## YOUR NEW ITINERARY
        | FI 631 - Boston BOS |
        | KEF |
        | BOS |
        | Mon 14 Jun 2027 17:40 Keflavik | Mon 14 Jun 2027 19:45 Boston, Terminal E |
        """, from: "Icelandair <no-reply@info.icelandair.is>") == ["FI 631 KEF 2027-06-14 17:40 BOS 2027-06-14 19:45"])
    }

    @Test func aPartnersNumberForTheSameFlight() {
        let both = "- Flight Information\n  FRI., MAY. 14, 22:45\n  UA7901 Marketing\n  NH0110\n  Tokyo (Haneda) - New York (JFK)\n  (Y) 30K"
        let r = readFlights(Mail(id: "m", from: "ANA <mail@121.ana.co.jp>", subject: "Boarding pass", sent: at("2027-05-13T10:00:00Z"), text: both))
        #expect(r.found.map(\.flight.number) == ["NH 110"] && r.found.first?.flight.to == "JFK")
    }

    @Test func whatLooksLikeAFlightButIsnt() {
        // The plane, an address, the days bags close, and a number with no airline.
        #expect(said("Operated with an Airbus A321\nDL 420\nSat, Aug 7, 2027\nNew York (JFK) 8:05 AM\nLos Angeles (LAX) 11:20 AM\nBag drop closes 7:05 AM\nSpirit Airlines, 2800 Executive Way, Miramar") == ["DL 420 JFK 2027-08-07 08:05 LAX 2027-08-07 11:20"])
        #expect(said("Your departure gate for flight FI631 has changed to D22. Have a nice flight!", from: "Icelandair <no-reply@info.icelandair.is>").isEmpty)
        #expect(said("Your room at the Harbour Hotel, Porto\nCheck-in: Aug 7, 2027 3:00 PM\nCheck-out: Aug 9, 2027 11:00 AM", from: "Chase Travel <no-reply@chasetravel.com>").isEmpty)
    }

    @Test func theAirlineFromTheAddress() {
        let text = "Flight: 0688\nDate: Mar 17, 2027\nLAS 1:30 PM\nJFK 9:49 PM"
        #expect(said(text, from: "JetBlue <x@email.jetblue.com>") == ["B6 688 LAS 2027-03-17 13:30 JFK 2027-03-17 21:49"])
        // Without one, nobody can say whose flight it is.
        #expect(said(text).isEmpty)
        // Sent on by someone else, it's in the message.
        #expect(said("---- Forwarded Message ----\nFrom: JetBlue <x@email.jetblue.com>\nSent: Monday, January 4, 2027 at 08:00:42 PM EST\nSubject: Your trip\n\n" + text, from: "A Friend <friend@example.com>") == ["B6 688 LAS 2027-03-17 13:30 JFK 2027-03-17 21:49"])
    }

    @Test func datesOtherWaysRound() {
        #expect(said("AI 101\n19 Mar 27\nDEL 02:05\nLHR 07:00") == ["AI 101 DEL 2027-03-19 02:05 LHR 2027-03-19 07:00"])
        // Priced in dollars, it's the month first.
        #expect(said("UA 1220\n05/04/2027\nEWR 8:00 AM\nORD 9:35 AM\nTotal: $214.20") == ["UA 1220 EWR 2027-05-04 08:00 ORD 2027-05-04 09:35"])
    }

    private func one(_ sent: String, _ f: LoggedFlight, code: String = "ABC123", seat: String = "") -> MailFlights {
        var f = f; f.code = code; f.seat = seat; f.source = .email
        return MailFlights(sent: at(sent), found: [FoundFlight(flight: f)])
    }

    @Test func theNewestWordStands() {
        let booked = one("2025-01-01T00:00:00Z", flight("JFK", "LAX", "2025-08-02", "08:05", "11:20", "DL 420"), seat: "12A")
        let retimed = one("2025-05-01T00:00:00Z", flight("JFK", "LAX", "2025-08-02", "08:35", "11:50", "DL 420"))
        let moved = one("2025-06-01T00:00:00Z", flight("JFK", "LAX", "2025-08-05", "08:35", "11:50", "DL 420"))
        #expect(settled([retimed, booked]).map { say($0.flight) + $0.flight.seat } == ["DL 420 JFK 2025-08-02 08:35 LAX 2025-08-02 11:5012A"])
        #expect(settled([booked, retimed, moved]).map(\.flight.date) == ["2025-08-05"])
        // Someone else's booking on the same route is its own.
        #expect(settled([booked, one("2025-06-01T00:00:00Z", flight("JFK", "LAX", "2025-09-05", "08:35", "11:50", "DL 420"), code: "ZZZ999")]).count == 2)
    }

    @Test func cancelledIsGone() {
        let booked = one("2025-01-01T00:00:00Z", flight("JFK", "LAX", "2025-08-02", "08:05", "11:20", "DL 420"))
        let off = readFlights(Mail(id: "c", subject: "Your trip has been cancelled", sent: at("2025-07-01T00:00:00Z"), text: "Confirmation code: ABC123\nDL 420 JFK 8:05 AM to LAX 11:20 AM Aug 2, 2025"))
        #expect(settled([booked, off]).isEmpty)
    }

    @Test func theRawEmail() throws {
        let body = Data(jsonLD.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        let raw = """
        Message-ID: <abc@united.com>\r
        From: =?UTF-8?Q?United_Airlines?= <no-reply@united.com>\r
        Subject: =?UTF-8?B?\(Data("Your trip – Tokyo".utf8).base64EncodedString())?=\r
        Date: Sun, 3 Jan 2027 02:00:00 -0800\r
        MIME-Version: 1.0\r
        Content-Type: multipart/alternative;\r
         boundary="b1"\r
        \r
        --b1\r
        Content-Type: text/plain; charset=utf-8\r
        Content-Transfer-Encoding: quoted-printable\r
        \r
        Caf=C3=A9 =E2=86=92 see you on bo=\r
        ard\r
        --b1\r
        Content-Type: text/html; charset="utf-8"\r
        Content-Transfer-Encoding: base64\r
        \r
        \(body)\r
        --b1--\r

        """
        let m = try #require(parseMail(Data(raw.utf8)))
        #expect(m.id == "abc@united.com" && m.subject == "Your trip – Tokyo" && m.from == "United Airlines <no-reply@united.com>" && m.date == "2027-01-03")
        #expect(m.text.contains("Café → see you on board"))
        #expect(readFlights(m).found.count == 1)
        // Cut off in the middle of the base64, as a partial download is.
        let cut = try #require(parseMail(Data(raw.utf8.prefix(raw.utf8.count - 40))))
        #expect(readFlights(cut).found.count == 1)

        let mbox = "From a@b Sun Jan 3 2027\n\(raw)\nFrom c@d Mon Jan 4 2027\nSubject: Lunch?\nDate: Mon, 4 Jan 2027 02:00:00 +0000\n\nFrom here on, no.\n"
        #expect(splitMbox(Data(mbox.utf8)).count == 2)
        #expect(try readFlightFile(Data(mbox.utf8), name: "All.mbox").found.count == 1)
    }

    @Test func whichEmailsToOpen() {
        for s in ["Your flight confirmation", "eTicket Itinerary and Receipt for Confirmation LQ7RTE", "Your trip to Tokyo", "Boarding pass for UA 837", "Booking confirmation - save on hotels", "Check-in is open"] {
            #expect(mayHaveFlight(subject: s, from: "x@example.com"), "\(s)")
        }
        #expect(mayHaveFlight(subject: "Receipt for your purchase", from: "receipts@united.com"))
        for s in ["Fare sale: flights from $49", "How was your flight?", "Lunch on Friday?", "Your statement is ready"] { #expect(!mayHaveFlight(subject: s, from: "news@united.com"), "\(s)") }
    }
}

@Suite("other apps' files") struct FlightFileTests {
    @Test func flightradar() throws {
        let f = try readFlightText("""
        Date,"Flight number",From,To,"Dep time","Arr time",Duration,Airline,Aircraft,Registration,"Seat number","Seat type","Flight class","Flight reason",Note,Dep_id,Arr_id,Airline_id,Aircraft_id
        2019-07-04,UA837,"San Francisco / San Francisco International (SFO/KSFO)","Tokyo / Narita International (NRT/RJAA)",11:40:00,14:55:00,11:15:00,"United Airlines (UA/UAL)","Boeing 777-300ER (B77W)",N2341U,38A,1,2,1,"Fuji, at last",1,2,3,4
        2018-01-02,,"London / Heathrow (LHR/EGLL)","Nowhere / Lost (QQX/ZZZZ)",00:00:00,00:00:00,00:00:00,"British Airways (BA/BAW)",,,,0,0,0,,1,2,3,4
        """)
        #expect(f.kind == "myFlightradar24" && f.found.count == 2)
        let a = f.found[0].flight
        #expect(say(a) == "UA 837 SFO 2019-07-04 11:40 NRT 2019-07-05 14:55")
        #expect(a.aircraft == "Boeing 777-300ER" && a.tail == "N2341U" && a.seat == "38A" && a.cabin == .business && a.reason == .leisure && a.note == "Fuji, at last")
        // An airport the app doesn't know keeps its code, to be placed later.
        #expect(f.found[1].flight.to == "QQX" && f.found[1].flight.depMin == nil && f.found[1].flight.airlineName == "British Airways")
    }

    @Test func openFlights() throws {
        let f = try readFlightText("""
        Date,From,To,Flight_Number,Airline,Distance,Duration,Seat,Seat_Type,Class,Reason,Plane,Registration,Trip,Note,From_OID,To_OID,Airline_OID,Plane_OID
        2015-03-01 09:30:00,JFK,LHR,BA178,British Airways,3451,06:55,22K,W,Y,B,Boeing 747-400,G-CIVA,,,3797,507,1355,55
        2015-03-09,LHR,JFK,,British Airways,3451,08:00,,,F,L,,,,,507,3797,1355,
        """)
        #expect(f.kind == "OpenFlights" && f.found.map { say($0.flight) } == ["BA 178 JFK 2015-03-01 09:30 LHR  ?", "- LHR 2015-03-09 ? JFK  ?"])
        #expect(f.found[0].flight.cabin == .economy && f.found[0].flight.reason == .business && f.found[1].flight.cabin == .first && f.found[1].flight.airlineName == "British Airways")
    }

    @Test func flighty() throws {
        let f = try readFlightText("""
        Date,Airline,Flight,From,To,Dep Terminal,Dep Gate,Arr Terminal,Arr Gate,Canceled,Diverted To,Gate Departure (Scheduled),Gate Departure (Actual),Gate Arrival (Scheduled),Aircraft Type Name,Tail Number,PNR,Seat,Seat Type,Cabin Class,Flight Reason,Notes,Flight Flighty ID
        2024-05-06,UAL,837,SFO,NRT,I,G96,1,32,false,,2024-05-06T11:15,2024-05-06T11:31,2024-05-07T14:20,Boeing 777-300ER,N2747U,LQ7RTE,38A,Window,Economy,Leisure,,x1
        2024-05-20,UAL,838,NRT,SFO,1,33,I,G97,true,,2024-05-20T17:00,,2024-05-20T10:30,Boeing 777-300ER,,,,,,,,x2
        """)
        #expect(f.kind == "Flighty" && f.found.map { say($0.flight) } == ["UA 837 SFO 2024-05-06 11:15 NRT 2024-05-07 14:20"])
        #expect(f.skipped == ["Row 3: cancelled"] && f.found[0].flight.tail == "N2747U" && f.found[0].flight.code == "LQ7RTE")
    }

    @Test func appInTheAir() throws {
        let f = try readFlightText("flights:\neconomy;12A;;;U2;6004;Airbus A320;LGW;MAD;2017-07-11T20:45:00;2017-07-12T00:15:00;2017-07-11T20:45:00\n")
        #expect(f.found.map { say($0.flight) } == ["U2 6004 LGW 2017-07-11 20:45 MAD 2017-07-12 00:15"] && f.found[0].flight.seat == "12A")
    }

    @Test func aSpreadsheet() throws {
        let f = try readFlightText("My flights\nDay;Origin;Destination;Flight;Notes\n25/12/2019;London Heathrow;Paris;BA 304;Christmas\n04/03/2020;CDG;LHR;;\n05/03/2020;;LHR;;\n")
        #expect(f.found.map { say($0.flight) } == ["BA 304 LHR 2019-12-25 ? CDG  ?", "- CDG 2020-03-04 ? LHR  ?"] && f.skipped == ["Row 5: no departure airport"])
    }

    @Test func fromClaude() throws {
        let f = try readFlightText("""
        Here are the flights I found:
        ```json
        {"flights": [{"date": "2023-10-01", "from": "BLR", "to": "DEL", "flight": "6E 2134", "departs": "06:10", "arrives": "08:55", "seat": "14C", "confirmation": "PQR45T"},
                     {"date": "2023-10-09", "from": {"code": "DEL"}, "to": "SFO", "airline": "Air India"}]}
        ```
        """)
        #expect(f.found.map { say($0.flight) } == ["6E 2134 BLR 2023-10-01 06:10 DEL 2023-10-01 08:55", "- DEL 2023-10-09 ? SFO  ?"])
        #expect(f.found[1].flight.airlineName == "Air India")
    }

    @Test func aPastedEmailFromYearsAgo() throws {
        let f = try readFlightText("Confirmation: GH4T9K\nSat, Aug 2, 2014\nDL 420 New York (JFK) 8:05 AM to Los Angeles (LAX) 11:20 AM", now: now)
        #expect(f.found.map { say($0.flight) } == ["DL 420 JFK 2014-08-02 08:05 LAX 2014-08-02 11:20"])
        #expect(throws: FlightFileError.self) { try readFlightText("Dear diary") }
    }

    @Test func planes() {
        #expect(aircraftName("77W") == "Boeing 777-300ER" && aircraftName("B738") == "Boeing 737-800" && aircraftName("a350-900") == "Airbus A350-900")
        #expect(aircraftName("Boeing 737 MAX 8") == "Boeing 737 MAX 8" && aircraftName("A321neo") == "Airbus A321neo" && aircraftName("Zeppelin") == "Zeppelin")
    }
}
