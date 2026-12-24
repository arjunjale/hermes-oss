// The itinerary as text, for a friend to read (TripText.swift).
import Foundation
import Testing
@testable import HermesCore

private func text(_ s: TripState, twelveHour: Bool = true) -> String? {
    TripText(s, range: fmtRange, day: { "\(fmtDay($0).weekday) \(fmtDay($0).date)" },
             time: { fmtTime($0, twelveHour: twelveHour) })?.plain
}

/// The text of a two-person trip to London around these sections.
private func london(_ sections: String) throws -> String? {
    text(try TripFile.read(text: """
    {"trip": {"name": "London", "startDate": "2027-02-06", "endDate": "2027-02-08", "tz": "Europe/London"},
     "members": [{"id": "s", "name": "Sam Lee"}, {"id": "n", "name": "Noor"}], \(sections)}
    """).state)
}

@Suite struct TripTextTests {
    @Test func readsLikeAnItinerary() throws {
        let url = try #require(Bundle.module.url(forResource: "japan", withExtension: "json", subdirectory: "Fixtures"))
        let out = try #require(text(try TripFile.read(Data(contentsOf: url)).state))
        #expect(out.hasPrefix("""
        JAPAN, SPRING BREAK
        Sat 20 Mar – Sun 4 Apr 2027

        SAT 20 MAR · TOKYO
        • 1:05 pm  Priya lands at Haneda
        • 3:20 pm  Sam & Maya land at Haneda
        • 3:50 pm  Leo lands at Narita
        • 6:00 pm  Check in, Park Hotel
        • 7:30 pm  Yakitori alley crawl (Omoide Yokocho)

        SUN 21 MAR · TOKYO
        • 8:00 am  Breakfast at Tsukiji (Tsukiji Outer Market)
        • 10:30 am  Senso-ji and Nakamise
        """))
        // Only some of the group.
        #expect(out.contains("\n• 9:00 am  Leo & Priya: Universal Studios Japan\n"))
    }

    @Test func leavesTheRestOut() throws {
        let out = try #require(try london(#"""
        "bookings": [{"id": "b", "type": "restaurant", "title": "Dishoom table", "confirmation": "QX71", "startDate": "2027-02-07", "details": {"Table": "by the window"}}],
        "items": [
          {"title": "Dinner", "day": "2027-02-07", "start": "19:00", "booking": "b", "notes": "Ask for chai", "link": "https://example.com", "cost": 40, "currency": "GBP"},
          {"title": "Maybe a musical"}]
        """#))
        // No codes, details, notes, links, costs or ideas, and no heading for an empty day.
        #expect(out == "LONDON\nSat 6 Feb – Mon 8 Feb 2027\n\nSUN 7 FEB\n• 7:00 pm  Dinner\n")
    }

    @Test func namesAPlaceOnlyWhenItsNews() throws {
        let out = try #require(try london(#"""
        "places": [
          {"id": "g", "name": "Ginza", "area": "Ginza", "city": "Tokyo"}, {"id": "l", "name": "London Heathrow (LHR)", "city": "London"},
          {"id": "c", "name": "Café Zoë", "city": "London"}, {"id": "k", "name": "Kings Cross Station", "city": "London"}],
        "items": [
          {"title": "Dinner", "day": "2027-02-06", "start": "19:00", "place": "g"},
          {"title": "Fly to London", "day": "2027-02-06", "start": "09:00", "place": "l"},
          {"title": "Brunch at cafe zoe", "day": "2027-02-06", "start": "11:00", "place": "c"},
          {"title": "Train from Kings Cross", "day": "2027-02-06", "start": "14:00", "place": "k"}]
        """#))
        #expect(out.hasSuffix("""
        • 9:00 am  Fly to London (London Heathrow)
        • 11:00 am  Brunch at cafe zoe
        • 2:00 pm  Train from Kings Cross
        • 7:00 pm  Dinner (Ginza)

        """))
    }

    @Test func saysWhereYoureStaying() throws {
        let hotel = #"{"id": "h", "type": "hotel", "title": "The Hoxton", "city": "London", "startDate": "2027-02-06", "endDate": "2027-02-08"}"#
        let alone = #"{"type": "hotel", "title": "Noor's cousin", "city": "London", "startDate": "2027-02-07", "endDate": "2027-02-08", "travelers": ["n"]}"#
        #expect(try london(#""bookings": [\#(hotel), \#(alone)]"#)?.hasSuffix("""
        SAT 6 FEB · LONDON
        • Stay at The Hoxton, 2 nights

        SUN 7 FEB · LONDON
        • Stay at Noor's cousin, 1 night

        """) == true)
        // A check-in on the plan says it already.
        #expect(try london(#""bookings": [\#(hotel)], "items": [{"title": "Check in, The Hoxton", "kind": "stay", "booking": "h", "day": "2027-02-06", "start": "15:00"}]"#)?
            .hasSuffix("SAT 6 FEB · LONDON\n• 3:00 pm  Check in, The Hoxton\n") == true)
    }

    @Test func putsPeopleWhoLandTogetherOnOneLine() throws {
        func flight(_ id: String, _ who: String) -> String {
            #"{"id": "\#(id)", "type": "flight", "title": "BA 1", "travelers": ["\#(who)"], "startDate": "2027-02-05", "startTime": "18:00", "startTz": "America/New_York", "endDate": "2027-02-06", "endTime": "06:20", "endTz": "Europe/London"}"#
        }
        func lands(_ id: String, _ title: String) -> String {
            #"{"title": "\#(title)", "kind": "transit", "booking": "\#(id)", "role": "lands", "day": "2027-02-06", "start": "06:20"}"#
        }
        let one = try london(#""bookings": [\#(flight("a", "s"))], "items": [\#(lands("a", "Sam lands at Heathrow"))]"#)
        #expect(one?.hasSuffix("\n• 6:20 am  Sam lands at Heathrow\n") == true)
        let both = try london(#""bookings": [\#(flight("a", "s")), \#(flight("b", "n"))], "items": [\#(lands("a", "Sam lands at Heathrow")), \#(lands("b", "Noor lands at Heathrow"))]"#)
        #expect(both?.hasSuffix("\n• 6:20 am  Land at Heathrow\n") == true)
    }

    @Test func givesATicketsOwnTime() throws {
        // 10:00 in Paris is 9:00 on the calendar, which shows the day in London's time.
        let out = try london(#"""
        "bookings": [{"id": "e", "type": "train", "title": "Eurostar", "startDate": "2027-02-07", "startTime": "10:00", "startTz": "Europe/Paris", "endDate": "2027-02-07", "endTime": "10:30", "endTz": "Europe/London"}],
        "items": [{"title": "Eurostar to London", "kind": "transit", "booking": "e", "role": "ride", "day": "2027-02-07", "start": "09:00"}]
        """#)
        #expect(out?.hasSuffix("\n• 10:00 am  Eurostar to London\n") == true)
    }

    @Test func hasNothingToSayAboutAnEmptyTrip() throws {
        #expect(try london(#""items": [{"title": "Maybe a musical"}]"#) == nil)
    }
}
