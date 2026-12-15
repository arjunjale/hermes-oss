import Foundation

/// What this person may do on this trip right now (server: settings.go Caps).
public struct Caps: Codable, Hashable, Sendable {
    public var edit: Bool
    public var vote: Bool
    public var manageTrip: Bool
    public var managePeople: Bool
    public var invite: Bool
    public var seeAttachments: Bool
    public var download: Bool
    public var seeCosts: Bool
    public var askAI: Bool
    public var deleteOthers: Bool
    public var editBookings: Bool
    /// May paste text for the AI to read into a plan (the site owner, D29).
    public var readBookings: Bool
    /// Why editing is off: "paused" (site), "locked" (trip), or a viewer role.
    public var readOnlyReason: String?

    public init(edit: Bool = false, vote: Bool = false, manageTrip: Bool = false, managePeople: Bool = false,
                invite: Bool = false, seeAttachments: Bool = false, download: Bool = false, seeCosts: Bool = false,
                askAI: Bool = false, deleteOthers: Bool = false, editBookings: Bool = false, readBookings: Bool = false,
                readOnlyReason: String? = nil) {
        self.edit = edit; self.vote = vote; self.manageTrip = manageTrip; self.managePeople = managePeople
        self.invite = invite; self.seeAttachments = seeAttachments; self.download = download; self.seeCosts = seeCosts
        self.askAI = askAI; self.deleteOthers = deleteOthers; self.editBookings = editBookings
        self.readBookings = readBookings; self.readOnlyReason = readOnlyReason
    }

    /// Everything on (the offline demo trip).
    public static let demo = Caps(edit: true, vote: true, manageTrip: true, seeAttachments: true, download: true,
                                  seeCosts: true, askAI: false, deleteOthers: true, editBookings: true)
}

extension Caps {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        edit = c.value(.edit, false)
        vote = c.value(.vote, false)
        manageTrip = c.value(.manageTrip, false)
        managePeople = c.value(.managePeople, false)
        invite = c.value(.invite, false)
        seeAttachments = c.value(.seeAttachments, false)
        download = c.value(.download, false)
        seeCosts = c.value(.seeCosts, false)
        askAI = c.value(.askAI, false)
        deleteOthers = c.value(.deleteOthers, false)
        editBookings = c.value(.editBookings, false)
        readBookings = c.value(.readBookings, false)
        readOnlyReason = c.optional(.readOnlyReason)
    }
}

/// Who you are on a trip: `me` in GET /api/t/{slug}/state.
public struct TripMe: Codable, Hashable, Sendable {
    public var email: String
    /// Empty when you see the trip without being on it (the site owner).
    public var memberId: String
    public var role: String
    public var can: Caps

    public init(email: String, memberId: String, role: String, can: Caps) {
        self.email = email; self.memberId = memberId; self.role = role; self.can = can
    }
}

extension TripMe {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = c.value(.email, "")
        memberId = c.value(.memberId, "")
        role = c.value(.role, "viewer")
        can = c.value(.can, Caps())
    }
}

/// One trip in the trip list: an entry of `trips` in GET /api/me.
public struct TripSummary: Codable, Hashable, Sendable, Identifiable {
    public struct Person: Codable, Hashable, Sendable {
        public var name: String
        public var color: String
    }

    public var slug: String
    public var name: String
    public var startDate: String
    public var endDate: String
    public var tz: String
    public var archived: Bool
    public var role: String
    public var plans: Int
    public var unplanned: Int
    /// Cities in order of the nights spent there.
    public var route: [String]
    public var people: [Person]
    /// Plans per day by kind, for the little day strip.
    public var days: [String: [String: Int]]
    public var kinds: [String: Int]

    public var id: String { slug }

    public init(slug: String, name: String, startDate: String, endDate: String, tz: String, archived: Bool = false,
                role: String = "viewer", plans: Int = 0, unplanned: Int = 0, route: [String] = [], people: [Person] = [],
                days: [String: [String: Int]] = [:], kinds: [String: Int] = [:]) {
        self.slug = slug; self.name = name; self.startDate = startDate; self.endDate = endDate; self.tz = tz
        self.archived = archived; self.role = role; self.plans = plans; self.unplanned = unplanned; self.route = route
        self.people = people; self.days = days; self.kinds = kinds
    }
}

extension TripSummary {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = c.value(.slug, "")
        name = c.value(.name, "")
        startDate = c.value(.startDate, "")
        endDate = c.value(.endDate, "")
        tz = c.value(.tz, "UTC")
        archived = c.value(.archived, false)
        role = c.value(.role, "viewer")
        plans = c.value(.plans, 0)
        unplanned = c.value(.unplanned, 0)
        route = c.value(.route, [])
        people = c.value(.people, [])
        days = c.value(.days, [:])
        kinds = c.value(.kinds, [:])
    }
}

/// GET /api/me: who you are, your trips, the site's settings and your preferences.
public struct MeInfo: Codable, Hashable, Sendable {
    public var email: String
    public var owner: Bool
    public var name: String
    public var trips: [TripSummary]
    public var canCreateTrips: Bool
    public var logout: String
    public var site: JSONObject
    public var prefs: JSONObject
}

extension MeInfo {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = c.value(.email, "")
        owner = c.value(.owner, false)
        name = c.value(.name, "")
        trips = c.value(.trips, [])
        canCreateTrips = c.value(.canCreateTrips, false)
        logout = c.value(.logout, "/cdn-cgi/access/logout")
        site = c.value(.site, [:])
        prefs = c.value(.prefs, [:])
    }
}
