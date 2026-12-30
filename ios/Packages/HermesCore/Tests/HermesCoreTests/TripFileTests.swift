// Trip files (TripFile.swift): export, the forgiving import, and the guide Claude follows.
import Foundation
import Testing
@testable import HermesCore

/// The message a trip file fails with ("" when it reads).
private func failure(_ text: String) -> String {
    do {
        _ = try TripFile.read(text: text)
        return ""
    } catch {
        return error.localizedDescription
    }
}

/// A trip file around these sections, with a 3-day trip in Paris.
private func file(_ sections: String, trip: String = #""name": "Paris", "startDate": "2027-06-01", "endDate": "2027-06-03", "tz": "Europe/Paris""#) -> String {
    "{\"trip\": {\(trip)}\(sections.isEmpty ? "" : ", " + sections)}"
}

private func plan(_ s: TripState, _ title: String) throws -> Item {
    try #require(s.items.values.first { $0.title == title }, "no plan \(title)")
}

private func bookingNamed(_ s: TripState, _ title: String) throws -> Booking {
    try #require(s.bookings.values.first { $0.title == title }, "no booking \(title)")
}

@Suite struct TripFileWriteTests {
    @Test func roundTripsTheDemo() throws {
        let s = try makeMock()
        var expected = s
        for k in expected.legs.keys { expected.legs[k]?.simulated = nil }
        let back = try TripFile.read(TripFile.write(s, includePrivate: true), tripID: s.trip.id)
        #expect(back.notes == [])
        #expect(back.state.trip == expected.trip)
        #expect(back.state.members == expected.members)
        #expect(back.state.places == expected.places)
        for (id, b) in expected.bookings { #expect(back.state.bookings[id] == b, "booking \(id)") }
        for (id, i) in expected.items { #expect(back.state.items[id] == i, "item \(id)") }
        #expect(back.state.legs == expected.legs)
        #expect(back.state == expected)
    }

    @Test func aFreshTripIDWhenNoneIsGiven() throws {
        let s = try makeMock()
        let a = try TripFile.read(TripFile.write(s, includePrivate: true)).state
        let b = try TripFile.read(TripFile.write(s, includePrivate: true)).state
        #expect(!a.trip.id.isEmpty && a.trip.id != s.trip.id && a.trip.id != b.trip.id)
        var same = a
        same.trip.id = s.trip.id
        #expect(same.items == s.items)
    }

    @Test func withoutPrivateBlanksCodesAndDetails() throws {
        let s = try makeMock()
        let back = try TripFile.read(TripFile.write(s, includePrivate: false), tripID: s.trip.id)
        var expected = s
        for k in expected.legs.keys { expected.legs[k]?.simulated = nil }
        for k in expected.bookings.keys {
            expected.bookings[k]?.confirmation = ""
            expected.bookings[k]?.details = nil
        }
        #expect(back.state.bookings.values.allSatisfy { $0.confirmation.isEmpty && $0.details == nil })
        #expect(back.state == expected)
        #expect(back.notes == [])
    }

    @Test func writesWhatTheServerImports() throws {
        var s = try makeMock()
        s.items["i1"]?.attachments = [Attachment(id: "abc", name: "ticket.pdf", mime: "application/pdf", size: 10,
                                                 addedBy: "m1", addedAt: "2027-01-01T00:00:00Z")]
        s.items["i5"]?.link = "https://example.com/a/b"
        s.bookings["b-nh7"]?.isPrivate = true
        s.facts["i5~m1"] = Fact(item: "i5", member: "m1", rows: ["Table": "4"])
        let data = TripFile.write(s, includePrivate: true)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\n  \"bookings\" : {"), "pretty-printed")
        #expect(text.contains("https://example.com/a/b"), "slashes unescaped")
        let order = ["\"bookings\"", "\"facts\"", "\"items\"", "\"legs\"", "\"members\"", "\"places\"", "\"trip\""]
            .map { text.range(of: $0)?.lowerBound }
        #expect(order.compactMap { $0 } == order.compactMap { $0 }.sorted() && !order.contains(nil), "keys sorted")
        #expect(!text.contains("simulated") && !text.contains("attachments") && !text.contains("\"private\""))

        // Every field is one the server lets an import set (server/validate.go allowedFields), plus id.
        let allowed: [String: Set<String>] = [
            "trip": ["name", "startDate", "endDate", "tz", "settings", "dayZones"],
            "member": ["name", "color"],
            "place": ["name", "lat", "lng", "city", "area", "address", "gid", "hours", "tz"],
            "item": ["kind", "title", "notes", "day", "startMin", "durationMin", "orderKey", "placeId", "bookingId", "locked",
                     "status", "city", "votes", "createdBy", "link", "costCents", "currency", "attachments", "padBefore",
                     "padAfter", "role"],
            "booking": ["type", "title", "provider", "confirmation", "startDate", "startTime", "startTz", "endDate", "endTime",
                        "endTz", "city", "placeId", "costCents", "currency", "cancelBy", "travelers", "details", "segments"],
            "leg": ["mode", "minutes", "source", "note", "simulated", "inputsHash"],
            "fact": ["item", "member", "rows"],
        ]
        let raw = try JSONDecoder().decode([String: JSONValue].self, from: data)
        #expect(Set(raw.keys) == ["trip", "members", "places", "bookings", "items", "legs", "facts"])
        func fields(_ v: JSONValue?, _ kind: String) {
            for k in (v?.object ?? [:]).keys where k != "id" {
                #expect(allowed[kind]?.contains(k) == true, "\(kind).\(k)")
            }
        }
        fields(raw["trip"], "trip")
        let members = try #require(raw["members"]?.array)
        #expect(members.allSatisfy { $0.object?["id"]?.string?.isEmpty == false }, "members carry ids")
        for m in members { fields(m, "member") }
        for (section, kind) in [("places", "place"), ("bookings", "booking"), ("items", "item"), ("legs", "leg"), ("facts", "fact")] {
            let map = try #require(raw[section]?.object, "\(section) is a map")
            for (id, v) in map {
                fields(v, kind)
                #expect(v.object?["id"]?.string == id, "\(section) keyed by id")
            }
        }
    }
}

@Suite struct TripFileReadTests {
    @Test func keepsAccentsAndOtherScripts() throws {
        let text = #"Sure! ```json {"trip": {"name": "Lisboa e Kyōto", "startDate": "2027-05-14", "endDate": "2027-05-15", "tz": "Europe/Lisbon"},"#
            + #" "members": ["José", "Zoë"], "items": [{"title": "Castelo de São Jorge", "day": "2027-05-14", "start": "11:00","#
            + #" "place": {"name": "Castelo de São Jorge", "city": "Lisboa"}, "votes": ["josé"]}, {"title": "清水寺 🍵"}]} ```"#
        for out in [try TripFile.read(text: text), try TripFile.read(Data(text.utf8))] {
            #expect(out.state.trip.name == "Lisboa e Kyōto")
            #expect(out.state.members.map(\.name) == ["José", "Zoë"])
            let castle = try #require(out.state.items.values.first { $0.title.hasPrefix("Castelo") })
            #expect(castle.title == "Castelo de São Jorge")
            #expect(out.state.places[castle.placeId ?? ""]?.name == "Castelo de São Jorge")
            #expect(castle.votes == [out.state.members[0].id])
            #expect(out.state.items.values.contains { $0.title == "清水寺 🍵" })
        }
    }

    @Test func readsAChatReplyInItsFriendlyForms() throws {
        let reply = """
        Here's your trip! I put the shrine first because it gets busy.

        ```json
        {
          // Kyoto in spring
          "trip": {"name": "Kyoto", "startDate": "2027-04-01", "endDate": "2027-04-03", "tz": "Asia/Tokyo"},
          "members": ["Sam Lee", {"name": "Maya", "color": "#ABC"}],
          "items": [
            {"title": "Fushimi Inari", "kind": "shrine", "day": "2027-04-01", "start": "7:30 am", "duration": "2h 30m",
             "place": {"name": "Fushimi Inari Taisha", "city": "Kyoto"}, "votes": ["sam", "MAYA"]},
            {"title": "Ramen", "kind": "dinner", "dayNumber": 2, "time": "9:05 pm", "end": "10:30 pm",
             "place": "Ichiran", "city": "Kyoto", "cost": "¥2,400"},
            {"title": "Late karaoke", "kind": "nightlife", "day": "2027-04-02", "start": "23:00", "end": "01:00"},
            {"title": "Back to the shrine", "day": "2027-04-03", "start": "08:00", "duration": 45,
             "place": {"name": "fushimi inari taisha", "city": "kyoto"}},
            {"title": "Kaiseki", "kind": "food", "duration": "1.5h", "city": "Kyoto"},
          ],
        }
        ```
        Have fun!
        """
        let r = try TripFile.read(text: reply)
        let s = r.state
        #expect(r.notes == [])
        #expect(s.members.map(\.id) == ["m1", "m2"])
        #expect(s.members.map(\.color) == ["#3b6cf6", "#aabbcc"])

        let inari = try plan(s, "Fushimi Inari")
        #expect(inari.kind == .culture && inari.day == "2027-04-01" && inari.startMin == 450 && inari.durationMin == 150)
        #expect(inari.status == .planned && inari.votes == ["m1", "m2"] && inari.orderKey == "0001" && inari.id == "i1")

        let ramen = try plan(s, "Ramen")
        #expect(ramen.kind == .food && ramen.day == "2027-04-02" && ramen.startMin == 21 * 60 + 5 && ramen.durationMin == 85)
        #expect(ramen.costCents == 2400 && ramen.currency == "JPY")
        #expect(s.places[ramen.placeId ?? ""]?.name == "Ichiran" && s.places[ramen.placeId ?? ""]?.city == "Kyoto")

        #expect(try plan(s, "Late karaoke").durationMin == 120, "an end before the start runs past midnight")
        let back = try plan(s, "Back to the shrine")
        #expect(back.kind == .sights && back.durationMin == 45)
        #expect(back.placeId == inari.placeId, "the same place by name and city")
        #expect(s.places.count == 2)

        let idea = try plan(s, "Kaiseki")
        #expect(idea.status == .idea && idea.day == nil && idea.startMin == nil && idea.durationMin == 90)
        #expect(s.items.values.map(\.orderKey).sorted() == ["0001", "0002", "0003", "0004", "0005"])
    }

    @Test func findsTheOutermostObjectInProse() throws {
        let r = try TripFile.read(text: "Sure: " + file("") + " Enjoy.")
        #expect(r.state.trip.name == "Paris")
    }

    @Test func readsAFileWithAByteOrderMark() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(file("").utf8)
        #expect(try TripFile.read(data, tripID: "t9").state.trip.id == "t9")
    }

    @Test func cleansIdsAndRemapsEveryReference() throws {
        let r = try TripFile.read(text: file(#"""
        "members": {"sam lee!": {"name": "Sam"}, "m1": {"name": "Ana"}},
        "places": {"le louvre": {"name": "Louvre", "city": "Paris"}},
        "bookings": [{"id": "tix #1", "type": "tour", "title": "Louvre tickets", "placeId": "le louvre",
                      "travelers": ["sam lee!"], "startDate": "2027-06-01"}],
        "items": {
          "a plan": {"title": "Louvre", "day": "2027-06-01", "start": "10:00", "bookingId": "tix #1",
                     "placeId": "le louvre", "createdBy": "sam lee!", "votes": ["sam lee!", "m1"]},
          "lunch": {"title": "Lunch", "kind": "food", "day": "2027-06-01", "start": "13:00"}
        },
        "legs": {"a plan>lunch": {"mode": "metro", "minutes": "15m"}},
        "facts": {"a plan~sam lee!": {"rows": {"Seat": 12}}}
        """#))
        let s = r.state
        #expect(r.notes.count == 1)
        #expect(r.notes.first?.hasPrefix("Changed 4 ids to use only letters, digits, - and _") == true)
        #expect(s.members.map(\.id) == ["sam-lee", "m1"])
        #expect(s.places.keys.sorted() == ["le-louvre"])
        let b = try #require(s.bookings["tix-1"])
        #expect(b.type == .ticket && b.placeId == "le-louvre" && b.travelers == ["sam-lee"])
        #expect(b.startDate == "2027-06-01" && b.endDate == "2027-06-01" && b.startTz == "Europe/Paris")
        let louvre = try #require(s.items["a-plan"])
        #expect(louvre.bookingId == "tix-1" && louvre.placeId == "le-louvre" && louvre.createdBy == "sam-lee")
        #expect(louvre.votes == ["sam-lee", "m1"] && louvre.status == .booked && louvre.kind == .sights)
        #expect(s.legs["a-plan>lunch"] == Leg(id: "a-plan>lunch", mode: .transit, minutes: 15, source: .manual))
        #expect(s.facts["a-plan~sam-lee"]?.rows == ["Seat": "12"])
    }

    @Test func keepsGivenIdsAndMakesRepeatsUnique() throws {
        let r = try TripFile.read(text: file(#"""
        "items": [{"title": "A"}, {"id": "i1", "title": "B"}, {"id": "x", "title": "C"}, {"id": "x", "title": "D"}],
        "legs": [{"from": "x", "to": "B", "minutes": 5}]
        """#))
        let s = r.state
        #expect(s.items["i1"]?.title == "B" && s.items["i2"]?.title == "A")
        #expect(s.items["x"]?.title == "C" && s.items["x-2"]?.title == "D")
        #expect(r.notes == ["Two plans had the id \"x\", so the second is now \"x-2\"."])
        #expect(s.legs["x>i1"]?.minutes == 5, "a leg may name its plans by id or title")
    }

    @Test func infersTheTripsTimeZone() throws {
        let fromPlace = try TripFile.read(text: file(#""places": [{"name": "Hotel Roma", "city": "Rome", "tz": "Europe/Rome"}]"#,
                                                     trip: #""name": "R", "startDate": "2027-06-01", "endDate": "2027-06-02""#))
        #expect(fromPlace.state.trip.tz == "Europe/Rome")
        #expect(fromPlace.notes == ["The trip had no time zone, so it's Europe/Rome, from the place \"Hotel Roma\"."])

        let fromFlight = try TripFile.read(text: file(#""bookings": [{"type": "flight", "title": "In", "endTz": "Asia/Tokyo", "startTz": "America/Los_Angeles", "startDate": "2027-06-01"}]"#,
                                                      trip: #""name": "R", "startDate": "2027-06-01", "endDate": "2027-06-02", "tz": "Mars/Base""#))
        #expect(fromFlight.state.trip.tz == "Asia/Tokyo")
        #expect(fromFlight.notes.first?.hasPrefix("The trip's time zone \"Mars/Base\" isn't one Hermes knows, so it's Asia/Tokyo") == true)

        let none = try TripFile.read(text: file("", trip: #""name": "R", "startDate": "2027-06-01", "endDate": "2027-06-02""#))
        #expect(none.state.trip.tz == localZone())
        #expect(none.notes.first?.contains("this device's") == true)

        let abbr = try TripFile.read(text: file("", trip: #""name": "R", "startDate": "2027-06-01", "endDate": "2027-06-02", "tz": "JST""#))
        #expect(abbr.state.trip.tz == "Asia/Tokyo" && abbr.notes == ["The trip's time zone \"JST\" was read as Asia/Tokyo."])
        let cased = try TripFile.read(text: file("", trip: #""name": "R", "startDate": "2027-06-01", "endDate": "2027-06-02", "tz": "asia/tokyo""#))
        #expect(cased.state.trip.tz == "Asia/Tokyo" && cased.notes == [])
    }

    @Test func blankTextCountsAsMissing() throws {
        let r = try TripFile.read(text: file(#"""
        "bookings": [{"type": "ticket", "title": "Louvre", "startDate": "2027-06-01", "startTime": "", "startTz": " ",
                      "cancelBy": "", "currency": "", "confirmation": "", "placeId": ""}],
        "items": [{"title": "Louvre", "booking": "Louvre", "day": "2027-06-01", "start": "10:00", "link": "", "notes": ""}]
        """#, trip: #""name": "P", "startDate": "2027-06-01", "endDate": "2027-06-02", "timezone": "Europe/Paris""#))
        #expect(r.notes == [])
        let b = try bookingNamed(r.state, "Louvre")
        #expect(b.startTime == nil && b.startTz == "Europe/Paris" && b.cancelBy == nil && b.confirmation == "")
        #expect(try plan(r.state, "Louvre").link == nil)
    }

    @Test func readsTheServersStateAnswer() throws {
        // GET /api/t/{slug}/state: the trip's sections, plus who's asking. Nothing is lost.
        let url = try #require(Bundle.module.url(forResource: "state", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        let r = try TripFile.read(data)
        let decoded = try JSONDecoder().decode(TripState.self, from: data)
        #expect(r.notes == ["Ignored fields Hermes doesn't use in the file: \"me\", \"seq\", \"site\", \"slug\"."])
        #expect(r.state.items == decoded.items && r.state.places == decoded.places && r.state.members == decoded.members)
        #expect(r.state.trip.settings == decoded.trip.settings)
    }

    @Test func keepsValidDayZonesAndSettings() throws {
        let r = try TripFile.read(text: file("", trip: #"""
        "name": "R", "startDate": "2027-06-01", "endDate": "2027-06-03", "tz": "Europe/Paris",
        "dayZones": {"2027-06-02": "Europe/London", "2027-06-03": "Nowhere/Land", "June 4": "Europe/Paris"},
        "settings": {"currency": "EUR", "dayStart": 7}
        """#))
        #expect(r.state.trip.dayZones == ["2027-06-02": "Europe/London"])
        #expect(r.state.trip.settings == ["currency": "EUR", "dayStart": 7])
        #expect(r.notes.count == 1 && r.notes[0].hasPrefix("Left out 2 of the trip's day time zones"))
    }

    @Test func people() throws {
        let r = try TripFile.read(text: file(#"""
        "members": [{"name": "Sam", "color": "blue"}, {"color": "#123456"}, {"name": "Maya", "id": "maya"}],
        "items": [{"title": "Dinner", "votes": ["Sam", "Bob", "everyone"], "createdBy": "maya"}]
        """#))
        let s = r.state
        #expect(s.members == [Member(id: "m1", name: "Sam", color: "#3b6cf6"), Member(id: "maya", name: "Maya", color: "#d9622b")])
        #expect(try plan(s, "Dinner").votes == ["m1", "maya"])
        #expect(try plan(s, "Dinner").createdBy == "maya")
        #expect(r.notes == [
            "Person 2 has no name, so they were left out.",
            "Sam's color \"blue\" isn't written like #3b6cf6, so it's #3b6cf6.",
            "Plan \"Dinner\": \"Bob\" isn't one of the trip's people, so they were left off its votes.",
        ])
    }

    @Test func places() throws {
        let r = try TripFile.read(text: file(#"""
        "places": [
          {"name": "Good", "city": "Paris", "lat": 48.86, "lng": 2.34, "tz": "Europe/Paris",
           "hours": [[], [[540, 1080]], [[540, 1080]], [[540, 1080]], [[540, 1080]], [[540, 1500]], [[600, 1500]]]},
          {"name": "Bad", "lat": 120, "lng": 2, "tz": "Paris/France", "hours": [[1, 2]]},
          {"city": "Nowhere"}
        ]
        """#))
        let good = try #require(r.state.places.values.first { $0.name == "Good" })
        #expect(good.lat == 48.86 && good.lng == 2.34 && good.tz == "Europe/Paris" && good.hours?[5] == [[540, 1500]])
        let bad = try #require(r.state.places.values.first { $0.name == "Bad" })
        #expect(bad.lat == nil && bad.lng == nil && bad.tz == nil && bad.hours == nil && bad.city == "")
        #expect(r.notes.count == 4)
        #expect(r.notes.contains("Place 3 has no name, so it was left out."))
    }

    @Test func bookings() throws {
        let r = try TripFile.read(text: file(#"""
        "members": ["Sam", "Maya"],
        "bookings": [
          {"type": "Plane", "title": "AF 1", "travelers": "Sam",
           "segments": [{"number": "AF 1", "from": "JFK", "to": "CDG", "depDate": "2027-05-31", "depTime": "7:30 pm",
                         "fromTz": "America/New_York", "arrDate": "2027-06-01", "arrTime": "8:45", "toTz": "Europe/Paris"}]},
          {"type": "airbnb", "provider": "Airbnb", "startDate": "2027-06-01", "startTime": "4pm", "place": {"name": "Flat", "city": "Paris"}},
          {"type": "rail", "title": "Eurostar", "startDate": "2027-06-03", "startTime": "9:05", "endTime": "10:30 am", "endTz": "Europe/London"},
          {"type": "rental", "title": "Car", "cost": 12.5, "currency": "usd"},
          {"type": "dinner", "title": "Le Train Bleu", "startDate": "2027-06-02", "costCents": 15000, "currency": "EUR",
           "confirmation": 4417, "details": {"Table": 12, "Terrace": true, "": "x"}},
          {"type": "event", "title": "Opera", "startDate": "2027-06-02", "cost": 1500, "currency": "JPY", "startTz": "Opera/House"},
          {"type": "spaceflight", "title": "Moon"}
        ]
        """#))
        let s = r.state
        let af = try bookingNamed(s, "AF 1")
        #expect(af.type == .flight && af.travelers == ["m1"])
        #expect(af.startDate == "2027-05-31" && af.startTime == "19:30" && af.startTz == "America/New_York")
        #expect(af.endDate == "2027-06-01" && af.endTime == "08:45" && af.endTz == "Europe/Paris")
        #expect(af.segments?.first?.depTime == "19:30" && af.segments?.first?.arrTime == "08:45")

        let flat = try bookingNamed(s, "Airbnb")
        #expect(flat.type == .hotel && flat.startDate == "2027-06-01" && flat.endDate == "2027-06-02" && flat.startTime == "16:00")
        #expect(flat.city == "Paris" && s.places[flat.placeId ?? ""]?.name == "Flat")

        let train = try bookingNamed(s, "Eurostar")
        #expect(train.type == .train && train.startTime == "09:05" && train.endTime == "10:30")
        #expect(train.startTz == "Europe/Paris" && train.endTz == "Europe/London" && train.endDate == "2027-06-03")

        let car = try bookingNamed(s, "Car")
        #expect(car.type == .car && car.costCents == 1250 && car.currency == "USD" && car.startDate == "2027-06-01")
        let dinner = try bookingNamed(s, "Le Train Bleu")
        #expect(dinner.type == .restaurant && dinner.costCents == 15000 && dinner.confirmation == "4417")
        #expect(dinner.details == ["Table": "12", "Terrace": "true"])
        let opera = try bookingNamed(s, "Opera")
        #expect(opera.type == .ticket && opera.costCents == 1500 && opera.currency == "JPY" && opera.startTz == "Europe/Paris")
        #expect(try bookingNamed(s, "Moon").type == .ticket)

        #expect(r.notes == [
            "Booking \"Airbnb\" had no title, so it's named after its provider.",
            "Booking \"Airbnb\" had no check-out date, so it's for one night.",
            "Booking \"Eurostar\" had no time zone for its departure, so it's Europe/Paris.",
            "Booking \"Car\" had no date, so it's on the trip's first day.",
            "Booking \"Le Train Bleu\": some of its details were shortened or left out (each needs a label and a value).",
            "Booking \"Opera\": its start time zone \"Opera/House\" isn't a time zone Hermes knows (like Europe/Paris), so it was left out.",
            "Booking \"Moon\": type \"spaceflight\" isn't one Hermes knows, so it's a ticket.",
            "Booking \"Moon\" had no date, so it's on the trip's first day.",
        ])
    }

    @Test func plans() throws {
        let r = try TripFile.read(text: file(#"""
        "bookings": [{"id": "h", "type": "hotel", "title": "Hotel", "startDate": "2027-06-01", "endDate": "2027-06-03"}],
        "items": [
          {"title": "Day only", "day": "2027-06-01"},
          {"title": "Time only", "start": "10:00"},
          {"title": "Outside", "day": "2027-07-01", "start": "10:00"},
          {"title": "Short", "day": "2027-06-01", "start": "10:00", "duration": "2m"},
          {"title": "Long", "day": "2027-06-01", "start": "10:00", "duration": "30h"},
          {"title": "Odd kind", "kind": "spaceflight", "day": "2027-06-01", "start": "11:00"},
          {"title": "Check in", "booking": "Hotel", "day": "2027-06-01", "start": "15:00", "status": "idea"},
          {"title": "Booked anyway", "day": "2027-06-02", "start": "09:00", "status": "booked", "padBefore": 30, "locked": true},
          {"title": "Unplanned", "status": "planned", "link": "example.com/x", "role": "arrives",
           "attachments": [{"id": "a", "name": "x.pdf"}]},
          {"title": "Bad link", "link": "ftp://example.com", "day": "2027-06-02", "startMin": 600, "durationMin": 30},
          {"kind": "food"}
        ]
        """#))
        let s = r.state
        for t in ["Day only", "Time only"] {
            let p = try plan(s, t)
            #expect(p.day == nil && p.startMin == nil && p.status == .idea, "\(t)")
        }
        #expect(try plan(s, "Outside").day == "2027-07-01")
        #expect(try plan(s, "Short").durationMin == 5)
        #expect(try plan(s, "Long").durationMin == 1440)
        #expect(try plan(s, "Odd kind").kind == .sights)
        let checkIn = try plan(s, "Check in")
        #expect(checkIn.kind == .stay && checkIn.bookingId == "h" && checkIn.status == .booked)
        let booked = try plan(s, "Booked anyway")
        #expect(booked.status == .booked && booked.padBefore == 30 && booked.locked)
        let unplanned = try plan(s, "Unplanned")
        #expect(unplanned.status == .idea && unplanned.link == "https://example.com/x" && unplanned.role == nil)
        #expect(unplanned.attachments == nil)
        let bad = try plan(s, "Bad link")
        #expect(bad.link == nil && bad.startMin == 600 && bad.durationMin == 30)
        #expect(s.items.count == 10)
        #expect(r.notes == [
            "Plan 11 has no title, so it was left out.",
            "Plan \"Day only\" has a day but no start time, so it's an idea for now (a plan goes on the calendar with both).",
            "Plan \"Time only\" has a start time but no day, so it's an idea for now.",
            "Plan \"Outside\" is on 2027-07-01, outside the trip's dates; it's kept, under \"Not in trip\".",
            "Plan \"Short\": 2 minutes is too short for a plan, so it's 5 minutes.",
            "Plan \"Long\": 1800 minutes is too long for a plan, so it's 24 hours.",
            "Plan \"Odd kind\": kind \"spaceflight\" isn't one Hermes knows, so it's sights.",
            "Plan \"Check in\": status \"idea\" doesn't fit a plan with a booking, so it's booked.",
            "Plan \"Unplanned\": status \"planned\" needs a day and a start time, so it's an idea.",
            "Plan \"Unplanned\": role \"arrives\" isn't departs, lands or ride, so it was left out.",
            "Plan \"Bad link\": its link \"ftp://example.com\" isn't a web address (http or https), so it was left out.",
            "Left out 1 attached file: a trip file doesn't carry the files themselves.",
        ])
    }

    @Test func aBookingWrittenInsideItsPlan() throws {
        let r = try TripFile.read(text: file(#"""
        "members": ["Sam", "Maya", "Leo"],
        "items": [{"title": "Late dinner", "kind": "food", "day": "2027-06-02", "start": "22:30", "duration": "2h",
                   "place": {"name": "Bistro", "city": "Paris"},
                   "booking": {"provider": "TheFork", "travelers": ["Maya", "Leo"], "cost": "€80"}}]
        """#))
        let dinner = try plan(r.state, "Late dinner")
        let b = try #require(r.state.bookings[dinner.bookingId ?? ""])
        #expect(r.notes == [])
        #expect(b.type == .restaurant && b.title == "Late dinner" && b.placeId == dinner.placeId)
        #expect(b.startDate == "2027-06-02" && b.startTime == "22:30" && b.endDate == "2027-06-03" && b.endTime == "00:30")
        #expect(b.travelers == ["m2", "m3"] && b.costCents == 8000 && b.currency == "EUR")
        #expect(dinner.status == .booked)
    }

    @Test func travelTimes() throws {
        let r = try TripFile.read(text: file(#"""
        "items": [{"id": "a", "title": "A"}, {"id": "b", "title": "B"}, {"id": "c", "title": "C"}],
        "legs": {
          "a>b": {"mode": "subway", "minutes": 20, "source": "google", "simulated": true, "note": "Line 1"},
          "b>c": {"mode": "car", "minutes": 0},
          "x>c": {"mode": "walk", "minutes": 5},
          "c>a": {"mode": "hoverboard", "minutes": "1h", "source": "magic"},
          "a>c": 12
        }
        """#))
        #expect(r.state.legs["a>b"] == Leg(id: "a>b", mode: .transit, minutes: 20, source: .google, note: "Line 1"))
        #expect(r.state.legs["c>a"] == Leg(id: "c>a", mode: .transit, minutes: 60, source: .manual))
        #expect(r.state.legs["a>c"]?.minutes == 12)
        #expect(r.state.legs.count == 3)
        #expect(r.notes == [
            "The travel time from \"b\" to \"c\" was left out: it needs \"minutes\", more than 0 and at most a day.",
            "The travel time from \"x\" to \"c\" was left out: it needs two different plans from this file.",
            "The travel time from \"c\" to \"a\": mode \"hoverboard\" isn't one Hermes knows, so it's transit.",
            "The travel time from \"c\" to \"a\": source \"magic\" isn't google, ai or manual, so it's manual.",
        ])
    }

    @Test func facts() throws {
        let r = try TripFile.read(text: file(#"""
        "members": ["Sam"],
        "items": [{"id": "f", "title": "Flight"}],
        "facts": [{"item": "f", "member": "Sam", "rows": {"Gate": "B12", "Seat": 31}},
                  {"item": "nope", "member": "Sam", "rows": {"Gate": "1"}},
                  {"item": "f", "member": "Bob", "rows": {"Gate": "1"}}]
        """#))
        #expect(r.state.facts == ["f~m1": Fact(item: "f", member: "m1", rows: ["Gate": "B12", "Seat": "31"])])
        #expect(r.notes == ["Left out a fact for \"nope\", which isn't a plan in this file.",
                            "Left out a fact by \"Bob\", who isn't one of the trip's people."])
    }

    @Test func mentionsFieldsItDoesntUse() throws {
        let r = try TripFile.read(text: file(#""version": 2, "items": [{"title": "A", "rating": 5, "stars": 4}, {"title": "B", "rating": 1}]"#))
        #expect(r.notes == ["Ignored fields Hermes doesn't use in the file: \"version\".",
                            "Ignored fields Hermes doesn't use in plans: \"rating\", \"stars\"."])
    }

    @Test func keepsAtMostTwentyNotes() throws {
        let people = (1...30).map { _ in ##"{"color": "#000000"}"## }.joined(separator: ", ")
        let r = try TripFile.read(text: file("\"members\": [\(people)]"))
        #expect(r.notes.count == 21)
        #expect(r.notes.last == "…and 10 more.")
    }
}

@Suite struct TripFileErrorTests {
    @Test func explainsWhatIsntATripFile() {
        #expect(failure("Just some words about Paris.") == "This isn't a trip file: there's no JSON in it (a trip file starts with { and ends with }).")
        #expect(failure(#"{"members": []}"#) == "This isn't a trip file: there's no \"trip\" section.")
        #expect(failure(#"["a"]"#).hasPrefix("This isn't a trip file"))
        #expect(failure(#"{"trip": "Paris"}"#).contains("\"trip\" section should be"))
    }

    @Test func needsANameAndRealDates() {
        #expect(failure(file("", trip: #""startDate": "2027-06-01", "endDate": "2027-06-02""#))
                == "The trip has no name. Add \"name\" to its \"trip\" section.")
        #expect(failure(file("", trip: #""name": "P", "endDate": "2027-06-02""#))
                == "The trip has no start date. Add \"startDate\": \"YYYY-MM-DD\" to its \"trip\" section.")
        #expect(failure(file("", trip: #""name": "P", "startDate": "2027-02-30", "endDate": "2027-03-02""#))
                == "The trip's start date, \"2027-02-30\", isn't a real date written like 2027-03-20.")
        #expect(failure(file("", trip: #""name": "P", "startDate": "2027-06-05", "endDate": "2027-06-01""#))
                == "The trip ends (2027-06-01) before it starts (2027-06-05).")
        #expect(failure(file("", trip: #""name": "P", "startDate": "2027-01-01", "endDate": "2027-12-31""#))
                == "The trip is 365 days long; Hermes plans trips of up to 120 days.")
        #expect(failure(file("", trip: #""name": "P", "startDate": "2027-01-01", "endDate": "2027-04-30""#)) == "")
    }

    @Test func pointsAtTheLineOfAJSONMistake() {
        let missingComma = """
        {
          "trip": {"name": "T", "startDate": "2027-01-01", "endDate": "2027-01-02"}
          "members": []
        }
        """
        #expect(failure(missingComma) == "This trip file isn't valid JSON: on line 2, a comma (or a closing }) is missing before “\"members\": []”.")
        let cut = "```json\n{\"trip\": {\"name\": \"T\",\n \"startDate\": \"2027-01-01\""
        #expect(failure(cut) == "This trip file isn't valid JSON: it ends before every { and [ is closed. Was the end cut off?")
        let curly = "{\"trip\": {“name”: \"T\"}}"
        #expect(failure(curly).hasSuffix("It has curly quotes (“ ”) where JSON needs straight ones (\")."))
        #expect(failure("intro\n\n```json\n{\"trip\": {\"name\": nope}}\n```").contains("on line 4,"))
    }

    @Test func refusesEmptyAndBinaryData() {
        #expect(throws: TripFileError("The file is empty.")) { try TripFile.read(Data()) }
        #expect(throws: TripFileError("This file isn't text, so it can't be a trip file.")) {
            try TripFile.read(Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00]))
        }
    }
}

@Suite struct TripFileGuideTests {
    /// ios/Hermes/Resources/TripFileGuide.md, which the app copies for people to give their Claude.
    static func guide() throws -> String {
        let ios = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // HermesCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // HermesCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // ios
        return try String(contentsOf: ios.appending(path: "Hermes/Resources/TripFileGuide.md"), encoding: .utf8)
    }

    @Test func theGuidesExampleImportsWithoutAFix() throws {
        let md = try Self.guide()
        let blocks = md.components(separatedBy: "\n```json\n")
        #expect(blocks.count == 2, "the guide has exactly one ```json block, its example")
        let example = try #require(blocks.last?.components(separatedBy: "\n```").first)
        let r = try TripFile.read(text: example)
        #expect(r.notes == [])

        // It shows what the guide says it does.
        let s = r.state
        #expect(s.members.count == 3 && s.items.count == 11 && s.legs.count == 1)
        #expect(s.items.values.filter { $0.status == .idea }.count == 2)
        let flight = try #require(s.bookings["out"])
        #expect(flight.type == .flight && flight.startTime == "08:10" && flight.endTz == "Europe/Lisbon")
        let ride = try plan(s, "Fly to Lisbon")
        let slots = journeySlots(segsFromBooking(flight), s, days: tripDays(s.trip))
        #expect(slots == [Slot(day: ride.day ?? "", start: ride.startMin ?? -1, dur: ride.durationMin, how: ride.role ?? .lands)])
        #expect(s.bookings["hotel"]?.city == "Lisbon")
        #expect(cityFor(s, day: "2027-05-15") == "Lisbon")
        #expect(s.items.values.contains { $0.costCents != nil })
    }

    @Test func theGuideStaysCompact() throws {
        #expect(try Self.guide().split(separator: "\n", omittingEmptySubsequences: false).count <= 170)
    }
}

@Suite struct SummaryTests {
    @Test func summarizesTheDemo() throws {
        let s = try makeMock()
        let t = summarize(s, slug: "japan")
        #expect(t.slug == "japan" && t.id == "japan" && t.name == s.trip.name && t.tz == "Asia/Tokyo")
        #expect(t.startDate == "2027-03-20" && t.endDate == "2027-04-04")
        #expect(!t.archived && t.role == "admin")
        #expect(t.plans == 62 && t.unplanned == 7)
        #expect(t.people.map(\.name) == ["Sam", "Maya", "Leo", "Priya"] && t.people.first?.color == "#3b6cf6")
        #expect(Array(t.route.prefix(3)) == ["Tokyo", "Hakone", "Kyoto"])
        #expect(t.kinds.values.reduce(0, +) == 62 && t.kinds["transit"] == 10)
        #expect(t.days.values.flatMap(\.values).reduce(0, +) == 55)
        #expect(t.days["2027-03-20"] == ["transit": 3, "stay": 1, "food": 1])
    }

    @Test func aCityNeedsTwoPlansAndRepeatsCollapse() {
        let trip = Trip(id: "t", name: "T", startDate: "2027-01-01", endDate: "2027-01-03", tz: "UTC")
        func at(_ id: String, _ day: String, _ start: Int, _ city: String, kind: Kind = .sights) -> Item {
            Item(id: id, kind: kind, title: id, day: day, startMin: start, status: .planned, city: city)
        }
        let s = TripState(trip: trip, items: [
            "a": at("a", "2027-01-01", 600, "Rome"), "b": at("b", "2027-01-01", 700, "Rome"),
            "c": at("c", "2027-01-02", 600, "Ostia"), // only one plan
            "d": at("d", "2027-01-02", 700, "Florence"), "e": at("e", "2027-01-03", 500, "Florence"),
            "f": at("f", "2027-01-03", 900, "Rome"),
            "g": at("g", "2027-01-03", 950, "Pisa", kind: .transit), "h": at("h", "2027-01-03", 960, "Pisa", kind: .note),
        ])
        #expect(summarize(s, slug: "t").route == ["Rome", "Florence", "Rome"])
    }
}
