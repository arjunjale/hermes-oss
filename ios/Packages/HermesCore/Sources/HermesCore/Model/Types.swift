import Foundation

// The trip model, field for field the JSON the Hermes server stores and sends
// (design/src/types.ts is the source of truth). Decoding is lenient: a missing or
// mistyped field takes its default instead of failing the whole trip. Unknown fields are
// dropped here but kept on the server, because edits are sent as field patches of only
// what changed (see HermesSync's diff).

// MARK: - Enums (unknown values fall back instead of failing)

/// Color = what you do; neutral = how you get there.
public enum Kind: String, Codable, CaseIterable, Sendable, Hashable {
    case sights, culture, nature, food, nightlife, shopping, transit, stay, note

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Kind(rawValue: raw) ?? .note
    }
}

public enum BookingType: String, Codable, CaseIterable, Sendable, Hashable {
    case flight, hotel, train, car, ticket, restaurant

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = BookingType(rawValue: raw) ?? .ticket
    }
}

public enum ItemStatus: String, Codable, Sendable, Hashable {
    case idea, planned, booked

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ItemStatus(rawValue: raw) ?? .planned
    }
}

/// For a flight or train: which card this is (a long journey has a departs and a lands card).
public enum ItemRole: String, Codable, Sendable, Hashable {
    case departs, lands, ride

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ItemRole(rawValue: raw) ?? .ride
    }
}

public enum LegMode: String, Codable, CaseIterable, Sendable, Hashable {
    case walk, transit, train, drive, taxi, flight

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LegMode(rawValue: raw) ?? .transit
    }
}

public enum LegSource: String, Codable, Sendable, Hashable {
    case google, ai, manual

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LegSource(rawValue: raw) ?? .manual
    }
}

// MARK: - Entities

public struct Trip: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var startDate: String // YYYY-MM-DD (local to trip)
    public var endDate: String
    /// The trip's home zone: days with no hotel or setting of their own use it.
    public var tz: String
    /// A day's zone set by hand (trip admins), by date. Otherwise a day takes its hotel's zone.
    public var dayZones: [String: String]?
    /// Trip settings (trip admins). Every key is optional; see Settings for the defaults.
    public var settings: JSONObject?

    public init(id: String, name: String, startDate: String, endDate: String, tz: String,
                dayZones: [String: String]? = nil, settings: JSONObject? = nil) {
        self.id = id; self.name = name; self.startDate = startDate; self.endDate = endDate
        self.tz = tz; self.dayZones = dayZones; self.settings = settings
    }
}

extension Trip {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        name = c.value(.name, "")
        startDate = c.value(.startDate, "")
        endDate = c.value(.endDate, "")
        tz = c.value(.tz, "UTC")
        dayZones = c.optional(.dayZones)
        settings = c.optional(.settings)
    }
}

public struct Member: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var color: String

    public init(id: String, name: String, color: String) {
        self.id = id; self.name = name; self.color = color
    }
}

extension Member {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        name = c.value(.name, "")
        color = c.value(.color, "#888888")
    }
}

public struct Place: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var lat: Double? // missing until geocoded (typed-in places)
    public var lng: Double?
    public var city: String
    public var area: String?
    public var address: String?
    public var gid: String? // Google place id, when it came from a suggestion
    /// Opening hours by weekday (0 = Sunday): each a list of [open, close] minute pairs.
    public var hours: [[[Int]]]?
    public var tz: String? // the place's IANA time zone, when Google gave it

    public init(id: String, name: String, lat: Double? = nil, lng: Double? = nil, city: String = "", area: String? = nil,
                address: String? = nil, gid: String? = nil, hours: [[[Int]]]? = nil, tz: String? = nil) {
        self.id = id; self.name = name; self.lat = lat; self.lng = lng; self.city = city; self.area = area
        self.address = address; self.gid = gid; self.hours = hours; self.tz = tz
    }
}

extension Place {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        name = c.value(.name, "")
        lat = c.optional(.lat)
        lng = c.optional(.lng)
        city = c.value(.city, "")
        area = c.optional(.area)
        address = c.optional(.address)
        gid = c.optional(.gid)
        hours = c.optional(.hours)
        tz = c.optional(.tz)
    }
}

public struct Segment: Codable, Hashable, Sendable {
    public var number: String
    public var from: String
    public var to: String
    public var depDate: String
    public var depTime: String // HH:MM local, "" if unknown
    public var fromTz: String
    public var arrDate: String
    public var arrTime: String
    public var toTz: String

    public init(number: String, from: String, to: String, depDate: String, depTime: String, fromTz: String,
                arrDate: String, arrTime: String, toTz: String) {
        self.number = number; self.from = from; self.to = to; self.depDate = depDate; self.depTime = depTime
        self.fromTz = fromTz; self.arrDate = arrDate; self.arrTime = arrTime; self.toTz = toTz
    }
}

extension Segment {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = c.value(.number, "")
        from = c.value(.from, "")
        to = c.value(.to, "")
        depDate = c.value(.depDate, "")
        depTime = c.value(.depTime, "")
        fromTz = c.value(.fromTz, "UTC")
        arrDate = c.value(.arrDate, "")
        arrTime = c.value(.arrTime, "")
        toTz = c.value(.toTz, "UTC")
    }
}

public struct Booking: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var type: BookingType
    public var title: String
    public var provider: String
    /// Only the booking's travelers receive it; for everyone else the server leaves it out.
    public var confirmation: String
    public var startDate: String // YYYY-MM-DD
    public var startTime: String? // HH:MM local
    public var startTz: String
    public var endDate: String
    public var endTime: String?
    public var endTz: String
    public var city: String?
    public var placeId: String?
    public var costCents: Int?
    public var currency: String?
    public var cancelBy: String?
    /// Member ids on this booking; only they see the confirmation code.
    public var travelers: [String]
    public var details: [String: String]?
    /// Flights and trains with connections: every leg in order, local times with their own zones.
    public var segments: [Segment]?
    /// Set by the server when private fields were stripped for this viewer.
    public var isPrivate: Bool?

    enum CodingKeys: String, CodingKey {
        case id, type, title, provider, confirmation, startDate, startTime, startTz, endDate, endTime, endTz
        case city, placeId, costCents, currency, cancelBy, travelers, details, segments
        case isPrivate = "private"
    }

    public init(id: String, type: BookingType, title: String, provider: String = "", confirmation: String = "",
                startDate: String, startTime: String? = nil, startTz: String, endDate: String, endTime: String? = nil,
                endTz: String, city: String? = nil, placeId: String? = nil, costCents: Int? = nil, currency: String? = nil,
                cancelBy: String? = nil, travelers: [String] = [], details: [String: String]? = nil,
                segments: [Segment]? = nil, isPrivate: Bool? = nil) {
        self.id = id; self.type = type; self.title = title; self.provider = provider; self.confirmation = confirmation
        self.startDate = startDate; self.startTime = startTime; self.startTz = startTz
        self.endDate = endDate; self.endTime = endTime; self.endTz = endTz
        self.city = city; self.placeId = placeId; self.costCents = costCents; self.currency = currency
        self.cancelBy = cancelBy; self.travelers = travelers; self.details = details; self.segments = segments
        self.isPrivate = isPrivate
    }
}

extension Booking {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        type = c.value(.type, .ticket)
        title = c.value(.title, "")
        provider = c.value(.provider, "")
        confirmation = c.value(.confirmation, "")
        startDate = c.value(.startDate, "")
        startTime = c.optional(.startTime)
        startTz = c.value(.startTz, "UTC")
        endDate = c.value(.endDate, "")
        endTime = c.optional(.endTime)
        endTz = c.value(.endTz, "UTC")
        city = c.optional(.city)
        placeId = c.optional(.placeId)
        costCents = c.optional(.costCents)
        currency = c.optional(.currency)
        cancelBy = c.optional(.cancelBy)
        travelers = c.value(.travelers, [])
        details = c.optional(.details)
        segments = c.optional(.segments)
        isPrivate = c.optional(.isPrivate)
    }
}

public struct Attachment: Codable, Hashable, Sendable, Identifiable {
    /// The file's sha256 on the server (its object key).
    public var id: String
    public var name: String
    public var mime: String
    public var size: Int
    public var width: Int? // images only
    public var height: Int?
    public var addedBy: String
    public var addedAt: String // ISO

    public init(id: String, name: String, mime: String, size: Int, width: Int? = nil, height: Int? = nil,
                addedBy: String, addedAt: String) {
        self.id = id; self.name = name; self.mime = mime; self.size = size; self.width = width; self.height = height
        self.addedBy = addedBy; self.addedAt = addedAt
    }
}

extension Attachment {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        name = c.value(.name, "file")
        mime = c.value(.mime, "application/octet-stream")
        size = c.value(.size, 0)
        width = c.optional(.width)
        height = c.optional(.height)
        addedBy = c.value(.addedBy, "")
        addedAt = c.value(.addedAt, "")
    }
}

public struct Item: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: Kind
    public var title: String
    public var notes: String?
    /// nil = Unplanned.
    public var day: String?
    /// Minutes from local midnight; nil = Unplanned.
    public var startMin: Int?
    public var durationMin: Int
    public var orderKey: String // shelf order
    public var placeId: String?
    public var bookingId: String?
    public var locked: Bool
    public var status: ItemStatus
    public var city: String?
    public var votes: [String] // member ids
    public var createdBy: String
    public var link: String?
    public var costCents: Int? // minor units; zero-decimal currencies (JPY) are stored whole
    public var currency: String?
    public var attachments: [Attachment]?
    /// For a flight or train: which card this is (a long journey has a departs and a lands card).
    public var role: ItemRole?
    public var padBefore: Int? // minutes; nil = default for the category / booking type
    public var padAfter: Int?

    public init(id: String, kind: Kind, title: String, notes: String? = nil, day: String? = nil, startMin: Int? = nil,
                durationMin: Int = 60, orderKey: String = "", placeId: String? = nil, bookingId: String? = nil,
                locked: Bool = false, status: ItemStatus = .idea, city: String? = nil, votes: [String] = [],
                createdBy: String = "", link: String? = nil, costCents: Int? = nil, currency: String? = nil,
                attachments: [Attachment]? = nil, role: ItemRole? = nil, padBefore: Int? = nil, padAfter: Int? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.notes = notes; self.day = day; self.startMin = startMin
        self.durationMin = durationMin; self.orderKey = orderKey; self.placeId = placeId; self.bookingId = bookingId
        self.locked = locked; self.status = status; self.city = city; self.votes = votes; self.createdBy = createdBy
        self.link = link; self.costCents = costCents; self.currency = currency; self.attachments = attachments
        self.role = role; self.padBefore = padBefore; self.padAfter = padAfter
    }

    /// Scheduled = has both a day and a start time (D16).
    public var isScheduled: Bool { day != nil && startMin != nil }
    public var endMin: Int? { startMin.map { $0 + durationMin } }
}

extension Item {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        kind = c.value(.kind, .note)
        title = c.value(.title, "")
        notes = c.optional(.notes)
        day = c.optional(.day)
        startMin = c.optional(.startMin)
        durationMin = c.value(.durationMin, 60)
        orderKey = c.value(.orderKey, "")
        placeId = c.optional(.placeId)
        bookingId = c.optional(.bookingId)
        locked = c.value(.locked, false)
        status = c.value(.status, .planned)
        city = c.optional(.city)
        votes = c.value(.votes, [])
        createdBy = c.value(.createdBy, "")
        link = c.optional(.link)
        costCents = c.optional(.costCents)
        currency = c.optional(.currency)
        attachments = c.optional(.attachments)
        role = c.optional(.role)
        padBefore = c.optional(.padBefore)
        padAfter = c.optional(.padAfter)
    }
}

/// How to get from one plan to the next. No leg = straight-line estimate.
public struct Leg: Codable, Hashable, Sendable, Identifiable {
    /// `"<fromItemId>>\(toItemId)"`, the same as its key in TripState.legs.
    public var id: String
    public var mode: LegMode
    public var minutes: Int
    public var source: LegSource
    public var note: String?
    public var simulated: Bool? // prototype only: produced by the fake AI answer

    public init(id: String, mode: LegMode, minutes: Int, source: LegSource, note: String? = nil, simulated: Bool? = nil) {
        self.id = id; self.mode = mode; self.minutes = minutes; self.source = source; self.note = note
        self.simulated = simulated
    }
}

extension Leg {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "")
        mode = c.value(.mode, .transit)
        minutes = c.value(.minutes, 0)
        source = c.value(.source, .manual)
        note = c.optional(.note)
        simulated = c.optional(.simulated)
    }
}

/// Public rows each person keeps on a plan, keyed `"<itemId>~<memberId>"`.
/// Everyone sees them; only that person edits.
public struct Fact: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var item: String
    public var member: String
    public var rows: [String: String]

    public init(item: String, member: String, rows: [String: String]) {
        self.id = "\(item)~\(member)"; self.item = item; self.member = member; self.rows = rows
    }
}

extension Fact {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = c.value(.item, "")
        member = c.value(.member, "")
        rows = c.value(.rows, [:])
        id = c.value(.id, "\(item)~\(member)")
    }
}

// MARK: - The whole trip

public struct TripState: Codable, Hashable, Sendable {
    public var trip: Trip
    public var members: [Member]
    public var places: [String: Place]
    public var bookings: [String: Booking]
    public var items: [String: Item]
    /// Keyed `"<fromItemId>><toItemId>"`.
    public var legs: [String: Leg]
    /// Keyed `"<itemId>~<memberId>"`.
    public var facts: [String: Fact]

    public init(trip: Trip, members: [Member] = [], places: [String: Place] = [:], bookings: [String: Booking] = [:],
                items: [String: Item] = [:], legs: [String: Leg] = [:], facts: [String: Fact] = [:]) {
        self.trip = trip; self.members = members; self.places = places; self.bookings = bookings
        self.items = items; self.legs = legs; self.facts = facts
    }

    public func member(_ id: String) -> Member? { members.first { $0.id == id } }
}

extension TripState {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trip = try c.decode(Trip.self, forKey: .trip)
        members = c.value(.members, [])
        places = c.value(.places, [:])
        bookings = c.value(.bookings, [:])
        items = c.value(.items, [:])
        legs = c.value(.legs, [:])
        facts = c.value(.facts, [:])
        // Older data may lack ids inside entities; the key is the id.
        for (k, v) in places where v.id.isEmpty { places[k]?.id = k }
        for (k, v) in bookings where v.id.isEmpty { bookings[k]?.id = k }
        for (k, v) in items where v.id.isEmpty { items[k]?.id = k }
        for (k, v) in legs where v.id.isEmpty { legs[k]?.id = k }
    }
}

// MARK: - Lenient decoding helpers

extension KeyedDecodingContainer {
    /// The value at `key`, or `fallback` when it's missing, null or the wrong type.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }

    /// The value at `key`, or nil when it's missing, null or the wrong type.
    func optional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
