import Foundation
import Testing
@testable import HermesCore

@Suite struct DecodeTests {
    /// A real GET /api/t/{slug}/state answer (the demo trip, seen by the site owner).
    static func fixture() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "state", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func decodesServerState() throws {
        let state = try JSONDecoder().decode(TripState.self, from: Self.fixture())
        #expect(state.trip.name == "Japan, spring break")
        #expect(state.members.count == 4)
        #expect(state.items.count > 50)
        #expect(state.items["i1"]?.bookingId == "b-jl1")
        #expect(state.items["i1"]?.locked == true)
        #expect(state.legs["i3>i4"]?.mode == .train)
        #expect(state.bookings["b-ghibli"]?.isPrivate == true)
        #expect(state.trip.settings?["dayStart"]?.int == 6)
    }

    @Test func roundTripsEntitiesWithoutInventingFields() throws {
        let state = try JSONDecoder().decode(TripState.self, from: Self.fixture())
        let raw = try JSONDecoder().decode([String: JSONValue].self, from: Self.fixture())
        // Every field we encode for an item was in the server's JSON (no defaults leak into patches).
        for (id, item) in state.items {
            let ours = JSONCoding.object(item)
            let theirs = try #require(raw["items"]?.object?[id]?.object)
            for (k, v) in ours where !(v.array?.isEmpty ?? false) {
                #expect(theirs[k] == v, "item \(id) field \(k)")
            }
        }
    }

    @Test func toleratesUnknownEnumValues() throws {
        let json = #"{"id":"x","kind":"spaceflight","title":"Moon","durationMin":30,"orderKey":"a","locked":false,"status":"maybe","votes":[],"createdBy":"m1"}"#
        let item = try JSONDecoder().decode(Item.self, from: Data(json.utf8))
        #expect(item.kind == .note)
        #expect(item.status == .planned)
    }
}
