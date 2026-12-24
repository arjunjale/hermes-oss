import Foundation
import Testing
@testable import HermesCore

private let japan = Trip(id: "t", name: "Japan", startDate: "2027-03-19", endDate: "2027-04-04", tz: "Asia/Tokyo")

/// "NH 7 SFO 2027-03-19 11:05 HND 2027-03-20 15:20", "?" for what wasn't read.
private func say(_ s: Seg) -> String {
    func end(_ e: End) -> String {
        "\(e.name.isEmpty ? "?" : shortName(e.name)) \(e.date.isEmpty ? "?" : e.date) \(e.min.map { "\(pad2($0 / 60)):\(pad2($0 % 60))" } ?? "?")"
    }
    return "\(s.number) \(end(s.from)) \(end(s.to))"
}
private func said(_ r: ReadFlights) -> [[String]] { r.journeys.map { $0.map(say) } }

@Suite("reading a flight confirmation") struct ReadFlightTests {
    @Test func detailsAfterTheNumber() {
        let r = readFlights("""
        Thanks for flying with United, Sam!
        Confirmation number: LQ7RTE
        Issued Jan 3, 2027
        Fri, Mar 19, 2027 - UA 837
        San Francisco, CA, US (SFO) 11:40 AM  ->  Tokyo, JP (NRT) 3:50 PM (+1 day)
        Boarding 10:50 AM · Seat 38C  Economy · 11h 10m
        Sun, Apr 4, 2027 - UA 34
        Osaka, JP (KIX) 7:10 PM -> San Francisco, CA, US (SFO) 12:15 PM
        Total: $698.00 USD
        """, trip: japan)
        #expect(said(r) == [["UA 837 SFO 2027-03-19 11:40 NRT 2027-03-20 15:50"], ["UA 34 KIX 2027-04-04 19:10 SFO 2027-04-04 12:15"]])
        #expect(r.confirmation == "LQ7RTE")
        #expect(r.seat.isEmpty) // two flights: whose seat?
    }

    @Test func detailsBeforeTheNumber() {
        let r = readFlights("""
        San Francisco (SFO) → Tokyo (HND)
        Fri, Mar 19
        11:05 AM – 3:20 PM+1
        ANA · NH 7 · 11 hr 15 min · Nonstop
        """, trip: japan)
        #expect(said(r) == [["NH 7 SFO 2027-03-19 11:05 HND 2027-03-20 15:20"]])
    }

    @Test func aConnectionIsOneJourney() {
        let london = Trip(id: "t", name: "London", startDate: "2027-02-06", endDate: "2027-02-10", tz: "Europe/London")
        let r = readFlights("""
        Your JetBlue confirmation code is KXPQRT

        Friday, February 5
        Flight B6 416
        SFO San Francisco, CA 11:03am
        JFK New York, NY 7:39pm
        Layover 1h 31m
        Flight B6 7
        JFK New York, NY 9:10pm
        LHR London, UK 9:30am
        """, trip: london)
        #expect(said(r) == [["B6 416 SFO 2027-02-05 11:03 JFK 2027-02-05 19:39", "B6 7 JFK 2027-02-05 21:10 LHR 2027-02-06 09:30"]])
        #expect(r.confirmation == "KXPQRT")
    }

    @Test func dayFirstDatesTwentyFourHourTimesAndNoCodes() {
        let r = readFlights("""
        Booking reference: 7XK2PA
        BA0286 British Airways | Economy | Confirmed
        19 Mar 2027 16:35 San Francisco (CA) Terminal I
        20 Mar 2027 10:50 Heathrow (London) Terminal 5
        Seat 41K
        """, trip: japan)
        #expect(said(r) == [["BA 286 SFO 2027-03-19 16:35 LHR 2027-03-20 10:50"]])
        #expect(r.confirmation == "7XK2PA" && r.seat == "41K")
    }

    @Test func airlinesByNameAndCapitals() {
        let r = readFlights("""
        RECORD LOCATOR: MKQZPL
        SAT, MAR 20, 2027
        AMERICAN AIRLINES 100
        DEPART: NEW YORK JFK (JFK) 6:15 PM
        ARRIVE: LONDON HEATHROW (LHR) 6:20 AM
        """, trip: japan)
        #expect(said(r) == [["AA 100 JFK 2027-03-20 18:15 LHR 2027-03-21 06:20"]])
        #expect(r.confirmation == "MKQZPL")
    }

    @Test func toldTwiceItIsReadOnce() {
        let r = readFlights("""
        You're going to Tokyo! Flight UA 837
        Manage your trip
        Flight UA 837
        19 March 2027
        SFO 11:40 AM
        NRT 3:50 PM
        """, trip: japan)
        #expect(said(r) == [["UA 837 SFO 2027-03-19 11:40 NRT 2027-03-20 15:50"]])
    }

    @Test func whatIsMissingStaysBlank() {
        #expect(said(readFlights("I'm on NH 7 on March 19", trip: japan)) == [["NH 7 ? 2027-03-19 ? ? 2027-03-19 ?"]])
        #expect(readFlights("Dinner at 7 PM, see you AT 8", trip: japan).journeys.isEmpty)
        #expect(readFlights("", trip: japan).journeys.isEmpty)
    }

    @Test func doesNotTakeOtherThingsForFlights() {
        let r = readFlights("Arrive by 11:40 AM 2 bags. Gate opens 10 AM 45 min before. TO 3 people. Dept CA 9410.", trip: japan)
        #expect(r.journeys.isEmpty, "\(said(r))")
    }
}

@Suite("reading a hotel confirmation") struct ReadHotelTests {
    @Test func bookingDotCom() {
        let r = readHotel("""
        Booking.com
        Your booking is confirmed
        Confirmation number: 4419028377
        PIN code: 1234
        Park Hotel Tokyo
        1-7-1 Higashi Shimbashi, Minato, Tokyo
        Check-in Saturday, March 20, 2027 (from 3:00 PM)
        Check-out Wednesday, March 24, 2027 (until 11:00 AM)
        """, trip: japan)
        #expect(r.name == "Park Hotel Tokyo" && r.provider == "Booking.com" && r.confirmation == "4419028377")
        #expect(r.checkIn == "2027-03-20" && r.checkOut == "2027-03-24" && r.checkInMin == 900 && r.checkOutMin == 660)
    }

    @Test func inColumns() {
        let r = readHotel("""
        Reservation confirmed: HMXK4Z2QAB
        Your stay at Gion Machiya House in Kyoto
        Check-in      Checkout
        Fri, Mar 26   Tue, Mar 30
        4:00 PM       10:00 AM
        Airbnb
        """, trip: japan)
        #expect(r.name.hasPrefix("Gion Machiya House") && r.provider == "Airbnb" && r.confirmation == "HMXK4Z2QAB")
        #expect(r.checkIn == "2027-03-26" && r.checkOut == "2027-03-30")
    }

    @Test func aSentenceAndDayFirstDates() {
        let r = readHotel("Your reservation at The Hoshinoya Kyoto is confirmed. 26 Mar 2027 – 30 Mar 2027. Reservation no: 88213-PH", trip: japan)
        #expect(r.name == "Hoshinoya Kyoto" && r.confirmation == "88213-PH")
        #expect(r.checkIn == "2027-03-26" && r.checkOut == "2027-03-30")
    }

    @Test func slashedDatesOnlyWhenTheyCanMeanOneThing() {
        #expect(readHotel("Check-in: 03/20/2027\nCheck-out: 03/24/2027", trip: japan).checkIn == "2027-03-20")
        // 1 April or 4 January: only one is near the trip.
        #expect(readHotel("Check-in: 01/04/2027\nCheck-out: 05/04/2027", trip: japan).checkIn == "2027-04-01")
        // 4 March or 3 April: both are, so it's left to you.
        #expect(readHotel("Check-in: 03/04/2027\nCheck-out: 05/04/2027", trip: japan).checkIn == nil)
    }

    @Test func whatIsMissingStaysBlank() {
        let kyoto = readHotel("""
        Thanks, Sam! Your booking in Kyoto is confirmed.
        Hotel Granvia Kyoto
        Confirmation number: 4471.902.118
        Check-in Wednesday, March 24, 2027 (from 15:00)
        Check-out Saturday, March 27, 2027 (until 12:00)
        3 nights, 2 adults
        """, trip: japan)
        #expect(kyoto.name == "Hotel Granvia Kyoto" && kyoto.city == "Kyoto" && kyoto.confirmation == "4471.902.118")
        #expect(kyoto.checkIn == "2027-03-24" && kyoto.checkOut == "2027-03-27" && kyoto.checkInMin == 900 && kyoto.checkOutMin == 720)
        #expect(readHotel("Your stay in Hotel Granvia is booked", trip: japan).name == "Hotel Granvia")

        let r = readHotel("See you soon!", trip: japan)
        #expect(r == ReadHotel())
    }
}
