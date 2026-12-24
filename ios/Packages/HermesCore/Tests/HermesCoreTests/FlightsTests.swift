import Foundation
import Testing
@testable import HermesCore

private let LA = "America/Los_Angeles", TOKYO = "Asia/Tokyo", NY = "America/New_York", LDN = "Europe/London"

private func trip(tz: String = LA, _ start: String = "2027-03-19", _ end: String = "2027-04-04") -> TripState {
    var s = TripState(trip: Trip(id: "t", name: "Japan", startDate: start, endDate: end, tz: tz))
    s.members = [Member(id: "me", name: "Sam", color: "#000"), Member(id: "maya", name: "Maya", color: "#111")]
    return s
}

private func seg(_ number: String, _ from: String, _ to: String, _ date: String, _ dep: String, _ arr: String) -> Seg {
    let a = airport(code: from)!, b = airport(code: to)!
    var s = Seg(id: nextSegID(), number: number, from: End(name: a.label, tz: a.tz, date: date, min: parseTime(dep)),
                to: End(name: b.label, tz: b.tz, date: date, min: parseTime(arr)))
    s.to.date = arrivalDate(s)
    return s
}

private func flight(_ id: String = "b1", type: BookingType = .flight, travelers: [String] = ["me"]) -> Booking {
    Booking(id: id, type: type, title: "", startDate: "", startTz: "", endDate: "", endTz: "", travelers: travelers)
}

private func save(_ b: Booking, _ segs: [Seg], name: String? = nil, _ s: inout TripState) -> Journey {
    var n = 0
    let j = journey(b, segs: segs, name: name, in: s, me: "me", newID: { n += 1; return "\($0)\(s.items.count)\(n)" }, orderKey: "k")
    s.bookings[j.booking.id] = j.booking
    s.items[j.item.id] = j.item
    if let p = j.place { s.places[p.id] = p }
    for id in j.removed { s.items[id] = nil }
    return j
}

@Suite("airports and airlines") struct AirportTests {
    @Test func theListIsSound() {
        #expect(airports.count > 300)
        #expect(Set(airports.map(\.code)).count == airports.count)
        for a in airports {
            #expect(a.code.count == 3 && a.code.allSatisfy(\.isUppercase), "\(a.code)")
            #expect(TimeZone(identifier: a.tz) != nil, "\(a.code) \(a.tz)")
            #expect(!a.city.isEmpty && shortName(a.label) == a.code, "\(a.label)")
            #expect(airport(named: a.label) == a)
            #expect(findAirports(a.code).first == a, "\(a.code)")
        }
    }

    @Test func findsThemByCodeCityAndName() {
        #expect(findAirports("hnd").map(\.code) == ["HND"])
        #expect(findAirports("Tokyo").map(\.code) == ["HND", "NRT"])
        #expect(findAirports("heathr").map(\.code) == ["LHR"])
        #expect(findAirports("new york jfk").map(\.code) == ["JFK"])
        #expect(findAirports("sao paulo").map(\.code) == ["GRU", "CGH"])
        #expect(findAirports("zurich airport").map(\.code) == ["ZRH"])
        #expect(findAirports("t").isEmpty && findAirports("qqq").isEmpty)
    }

    @Test func knowsAnAirportByWhatPeopleCallIt() {
        #expect(airport(named: "Haneda Airport")?.code == "HND")
        #expect(airport(named: "Kansai International Airport")?.code == "KIX")
        #expect(airport(named: "San Francisco (SFO)")?.code == "SFO")
        #expect(airport(named: "sfo")?.code == "SFO")
        #expect(airport(named: "Tokyo") == nil) // two airports
        #expect(airport(named: "Grandma's house") == nil)
    }

    @Test func namesTheTownNotTheWard() {
        #expect(town(city: "Minato", region: "Tokyo") == "Tokyo")
        #expect(town(city: "Hoan Kiem", region: "Ha Noi") == "Hanoi")
        #expect(town(city: "Hackney, London", region: "England") == "London")
        #expect(town(city: "Kyoto", region: "Kyoto") == "Kyoto")
        #expect(town(city: "Hakone, Ashigarashimo-Gun", region: "Kanagawa") == "Hakone")
        #expect(town(city: "Kabupaten Badung", region: "Bali") == "Bali")
        #expect(town(city: "Brooklyn", region: "NY") == "Brooklyn")
        #expect(town(city: "", region: "Monaco") == "Monaco")
    }

    @Test func readsFlightNumbers() {
        #expect(tidyFlightNumber("nh7") == "NH 7")
        #expect(tidyFlightNumber(" BA0286 ") == "BA 286")
        #expect(tidyFlightNumber("6e 5316") == "6E 5316")
        #expect(tidyFlightNumber("Night flight") == "Night flight")
        #expect(airline(of: "NH 7") == "ANA")
        #expect(airline(of: "b6416") == "JetBlue")
        #expect(airline(of: "ZZ 9") == nil && airline(of: "") == nil && airline(of: "to Tokyo") == nil)
    }
}

@Suite("adding a flight") struct FlightTests {
    @Test func worksOutTheArrivalDate() {
        #expect(seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20").to.date == "2027-03-20")
        // Back over the date line: it lands before it left, on the clock.
        #expect(seg("NH 8", "KIX", "SFO", "2027-04-04", "17:30", "10:40").to.date == "2027-04-04")
        #expect(seg("HA 456", "HND", "HNL", "2027-04-04", "00:30", "12:30").to.date == "2027-04-03")
        #expect(seg("B6 416", "SFO", "JFK", "2027-02-05", "23:00", "07:30").to.date == "2027-02-06")
        #expect(seg("QF 1", "SYD", "SIN", "2027-02-05", "16:00", "21:15").to.date == "2027-02-05")
        var s = seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")
        s.to.min = nil
        #expect(arrivalDate(s) == "2027-03-19")
    }

    @Test func aConnectionWaitsForTheFlightBefore() {
        var legs = [seg("B6 416", "SFO", "JFK", "2027-02-05", "16:00", "00:30"), seg("B6 7", "JFK", "LHR", "2027-02-05", "08:00", "20:00")]
        legs = settled(legs)
        #expect(legs[0].to.date == "2027-02-06" && legs[1].from.date == "2027-02-06" && legs[1].to.date == "2027-02-06")
        legs[1].from.min = 10
        #expect(settled(legs)[1].from.date == "2027-02-07") // ten past midnight is before it lands
        let later = moved(settled(legs), to: "2027-02-10")
        #expect(later.map(\.from.date) == ["2027-02-10", "2027-02-12"])
        #expect(settled(later) == later)
    }

    @Test func showsTheFlightOnTheDayItLeavesOnce() {
        var s = trip()
        _ = save(flight(), [seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &s)
        _ = save(flight("b2"), [seg("NH 8", "KIX", "SFO", "2027-04-04", "17:30", "10:40")], &s)
        let zones = TripZones(s, viewer: "me")
        #expect(legsToShow(zones, day: "2027-03-19").map(\.number) == ["NH 7"])
        #expect(legsToShow(zones, day: "2027-03-20").isEmpty) // its landing card is there
        #expect(legsToShow(zones, day: "2027-04-04").isEmpty) // its departure card is there
        #expect(legsToShow(TripZones(s, viewer: "maya"), day: "2027-03-19").isEmpty)

        // A trip that starts the day you land, on Tokyo's clock: the flight left the day before.
        var t = trip(tz: TOKYO, "2027-03-20", "2027-04-04")
        _ = save(flight(), [seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &t)
        #expect(legsToShow(TripZones(t, viewer: "me"), day: "2027-03-20").isEmpty)
    }

    @Test func landsOnTheTripInTheZoneItBrings() {
        // The trip's own zone is home; the landing is still at Tokyo's time.
        var s = trip()
        let j = save(flight(), [seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &s)
        #expect(j.booking.title == "NH 7 · SFO to HND")
        #expect(j.booking.startDate == "2027-03-19" && j.booking.startTime == "11:05" && j.booking.startTz == LA)
        #expect(j.booking.endDate == "2027-03-20" && j.booking.endTime == "15:20" && j.booking.endTz == TOKYO)
        #expect(j.item.title == "NH 7 lands at HND")
        #expect(j.item.day == "2027-03-20" && j.item.startMin == 15 * 60 + 20 && j.item.role == .lands)
        #expect(j.item.locked && j.item.status == .booked && j.item.bookingId == "b1" && j.item.createdBy == "me")
        #expect(j.place?.name == "Tokyo Haneda (HND)" && j.place?.city == "Tokyo" && j.place?.tz == TOKYO)
        #expect(j.booking.placeId == j.place?.id && j.item.placeId == j.place?.id)
        // And the flight itself is on the day it leaves.
        let out = TripZones(s, viewer: "me").journeyPieces(day: "2027-03-19")
        #expect(out.map(\.start) == [11 * 60 + 5] && out.map(\.end) == [23 * 60 + 20] && out[0].number == "NH 7")
    }

    @Test func goesHomeFromTheAirportYouLeave() {
        var s = trip()
        let j = save(flight(), [seg("NH 8", "KIX", "SFO", "2027-04-04", "17:30", "10:40")], &s)
        // The last day, in the time zone of where you are.
        #expect(j.item.day == "2027-04-04")
        #expect(j.item.role == .departs || j.item.role == .lands)
        #expect(j.booking.title == "NH 8 · KIX to SFO")
    }

    @Test func aShortHopIsOneBlock() {
        var s = trip(tz: TOKYO)
        let j = save(flight(), [seg("NH 985", "HND", "ITM", "2027-03-25", "08:00", "09:10")], &s)
        #expect(j.item.title == "NH 985 · HND to ITM" && j.item.role == .ride && j.item.durationMin == 70)
    }

    @Test func namesEachEndOfAConnection() {
        var s = trip(tz: LDN, "2027-02-06", "2027-02-10")
        let j = save(flight(), [seg("B6 416", "SFO", "JFK", "2027-02-05", "11:03", "19:39"), seg("B6 7", "JFK", "LHR", "2027-02-05", "21:10", "09:30")], &s)
        #expect(j.booking.title == "B6 416, B6 7 · SFO to LHR")
        #expect(j.item.title == "B6 7 lands at LHR")
        #expect(j.booking.segments?.count == 2)
        #expect(journeyMinutes(journeyLegs(j.booking)) == 14 * 60 + 27)
    }

    @Test func writesOutWhatWasTypedInAHurry() {
        var s = trip()
        var g = seg("nh7", "SFO", "HND", "2027-03-19", "11:05", "15:20")
        g.from.name = "sfo"
        g.to.name = "Haneda"
        let j = save(flight(), [g], &s)
        #expect(j.booking.title == "NH 7 · SFO to HND" && j.booking.segments?[0].from == "San Francisco (SFO)" && j.place?.name == "Tokyo Haneda (HND)")
    }

    @Test func usesTheTripsOwnAirport() {
        var s = trip()
        s.places["hnd"] = Place(id: "hnd", name: "Haneda Airport", lat: 35.5, lng: 139.8, city: "Tokyo")
        let j = save(flight(), [seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &s)
        #expect(j.place == nil && j.item.placeId == "hnd")
    }

    @Test func withNoNumberItGoesByItsAirlineOrName() {
        var s = trip()
        var b = flight()
        b.provider = "ANA"
        #expect(save(b, [seg("", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &s).item.title == "ANA lands at HND")
        #expect(save(flight("b2"), [seg("", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &s).booking.title == "Flight · SFO to HND")
        #expect(save(flight("b3"), [seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], name: "Way out", &s).item.title == "Way out lands at HND")
    }

    @Test func outsideTheTripOrWithNoTimesItWaitsInUnplanned() {
        var s = trip()
        let j = save(flight(), [seg("NH 7", "SFO", "HND", "2027-06-01", "11:05", "15:20")], &s)
        #expect(j.item.day == nil && !j.item.locked && j.item.status == .booked)
        var g = seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")
        g.from.min = nil
        g.to.min = nil
        #expect(save(flight("b2"), [g], &s).item.startMin == nil)
    }

    @Test func guessesTheWayBack() {
        var s = trip()
        #expect(nextFlight(s, viewer: "me").from.date == "2027-03-19" && nextFlight(s, viewer: "me").from.name.isEmpty)
        _ = save(flight(), [seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], &s)
        let back = nextFlight(s, viewer: "me")
        #expect(back.from.name == "Tokyo Haneda (HND)" && back.from.tz == TOKYO && back.from.date == "2027-04-04" && back.from.min == nil)
        #expect(back.to.name == "San Francisco (SFO)" && back.to.tz == LA)
        // Someone else's flight says nothing about yours.
        #expect(nextFlight(s, viewer: "maya").from.name.isEmpty)
        _ = save(flight("b2"), [seg("NH 8", "KIX", "SFO", "2027-04-04", "17:30", "10:40")], &s)
        #expect(nextFlight(s, day: "2027-03-25", viewer: "me").to.name.isEmpty)
        let r = returning([seg("NH 7", "SFO", "HND", "2027-03-19", "11:05", "15:20")], on: "2027-04-04")
        #expect(r.count == 1 && r[0].from.name == "Tokyo Haneda (HND)" && r[0].to.tz == LA && r[0].from.date == "2027-04-04")
    }
}

@Suite("changing a flight") struct FlightChangeTests {
    /// As in the sample trip: no legs of its own, a card with no role.
    private func sample() -> TripState {
        var s = trip(tz: TOKYO, "2027-03-20")
        s.places["hnd"] = Place(id: "hnd", name: "Haneda Airport", city: "Tokyo")
        s.places["nrt"] = Place(id: "nrt", name: "Narita Airport", city: "Tokyo")
        s.bookings["b-nh7"] = Booking(id: "b-nh7", type: .flight, title: "NH 7 · SFO to HND", provider: "ANA", confirmation: "K7QX2P",
                                      startDate: "2027-03-19", startTime: "11:05", startTz: LA, endDate: "2027-03-20", endTime: "15:20", endTz: TOKYO,
                                      placeId: "hnd", costCents: 148_000, currency: "USD", travelers: ["me"], details: ["Seats": "31A"])
        s.items["i"] = Item(id: "i", kind: .transit, title: "NH 7 lands at Haneda", notes: "Meet at gate", day: "2027-03-20", startMin: 920, durationMin: 45,
                            placeId: "hnd", bookingId: "b-nh7", locked: true, status: .booked, votes: ["maya"], createdBy: "maya")
        return s
    }

    @Test func readsTheRouteFromAnOldTitle() {
        let legs = journeyLegs(sample().bookings["b-nh7"]!)
        #expect(legs.count == 1 && legs[0].number == "NH 7")
        #expect(legs[0].from.name == "San Francisco (SFO)" && legs[0].to.name == "Tokyo Haneda (HND)")
        #expect(legs[0].from.tz == LA && legs[0].from.min == 665)
    }

    @Test func savedAsItWasItStaysAsItWas() {
        var s = sample()
        let b = s.bookings["b-nh7"]!, i = s.items["i"]!
        let j = save(b, journeyLegs(b), &s)
        #expect(j.booking.title == b.title && j.booking.placeId == "hnd" && j.booking.details == b.details && j.booking.costCents == b.costCents)
        #expect(j.item.title == i.title && j.item.day == i.day && j.item.startMin == i.startMin && j.item.placeId == "hnd")
        #expect(j.item.notes == i.notes && j.item.votes == i.votes && j.item.createdBy == "maya" && j.place == nil)
    }

    @Test func aNewTimeMovesTheCard() {
        var s = sample()
        let b = s.bookings["b-nh7"]!
        var legs = journeyLegs(b)
        legs[0].to.min = 16 * 60
        let j = save(b, legs, &s)
        #expect(j.item.id == "i" && j.item.startMin == 16 * 60 && j.item.title == "NH 7 lands at Haneda" && j.item.locked)
        #expect(j.booking.endTime == "16:00")
    }

    @Test func aNewAirportMovesAndRenamesIt() {
        var s = sample()
        let b = s.bookings["b-nh7"]!
        let j = save(b, [seg("UA 837", "SFO", "NRT", "2027-03-19", "11:40", "15:50")], &s)
        #expect(j.booking.title == "UA 837 · SFO to NRT" && j.item.title == "UA 837 lands at NRT")
        #expect(j.item.placeId == "nrt" && j.booking.placeId == "nrt" && j.item.startMin == 950)
    }

    @Test func yourOwnTitleStays() {
        var s = sample()
        s.items["i"]!.title = "We made it!"
        let b = s.bookings["b-nh7"]!
        #expect(save(b, [seg("UA 837", "SFO", "NRT", "2027-03-19", "11:40", "15:50")], &s).item.title == "We made it!")
    }

    @Test func anExtraDepartureCardGoes() {
        var s = sample()
        s.items["dep"] = Item(id: "dep", kind: .transit, title: "NH 7 departs SFO", day: "2027-03-20", startMin: 60, durationMin: 45, bookingId: "b-nh7", role: .departs)
        let b = s.bookings["b-nh7"]!
        let j = save(b, journeyLegs(b), &s)
        #expect(j.item.id == "i" && j.removed == ["dep"])
    }
}

@Suite("nights with no hotel") struct FreeNightsTests {
    @Test func findsTheGaps() {
        var s = trip(tz: TOKYO, "2027-03-20", "2027-03-27")
        #expect(freeNights(s) == [FreeNights(from: "2027-03-20", to: "2027-03-27", count: 7)])
        s.bookings["h"] = Booking(id: "h", type: .hotel, title: "Park Hotel", startDate: "2027-03-22", startTz: TOKYO, endDate: "2027-03-24", endTz: TOKYO)
        #expect(freeNights(s) == [FreeNights(from: "2027-03-20", to: "2027-03-22", count: 2), FreeNights(from: "2027-03-24", to: "2027-03-27", count: 3)])
        s.bookings["h"]!.startDate = "2027-03-20"
        s.bookings["h"]!.endDate = "2027-03-27"
        #expect(freeNights(s).isEmpty)
    }

    @Test func aNightInTheAirNeedsNoHotel() {
        var s = trip(tz: LA, "2027-03-19", "2027-03-27")
        s.bookings["f"] = Booking(id: "f", type: .flight, title: "NH 7 · SFO to HND", startDate: "2027-03-19", startTime: "11:05", startTz: LA, endDate: "2027-03-20", endTime: "15:20", endTz: TOKYO, travelers: ["me"])
        #expect(freeNights(s, viewer: "me") == [FreeNights(from: "2027-03-20", to: "2027-03-27", count: 7)])
        // Someone else's flight doesn't give you a bed.
        #expect(freeNights(s, viewer: "maya").first?.from == "2027-03-19")
        // A flight there and back in a day leaves the night alone.
        s.bookings["f"]!.endDate = "2027-03-19"
        #expect(freeNights(s, viewer: "me").first?.from == "2027-03-19")
    }
}
