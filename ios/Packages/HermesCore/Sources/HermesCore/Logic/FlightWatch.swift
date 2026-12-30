import Foundation

// Noticing a flight from where the phone is: at one airport, then at another too far off to have got there
// any other way. A phone says where it is only now and then, and not at all in the air, so this goes by the
// gap. It keeps the last airport and the last place, never a history of where you've been.

/// Where the phone was at one moment.
public struct Sighting: Codable, Hashable, Sendable {
    /// Milliseconds since 1970.
    public var ms: Int
    public var lat: Double
    public var lon: Double
    /// How far off it may be, in metres.
    public var within: Double
    /// Metres a second, if the phone could tell.
    public var speed: Double?

    public init(ms: Int, lat: Double, lon: Double, within: Double = 100, speed: Double? = nil) {
        self.ms = ms; self.lat = lat; self.lon = lon; self.within = within; self.speed = speed
    }

    var spot: Spot { Spot(lat: lat, lon: lon) }
}

/// A flight the phone seems to have been on.
public struct NoticedFlight: Hashable, Sendable {
    public var from: String
    public var to: String
    /// About when it left, worked back from when it landed.
    public var left: Int
    public var landed: Int
    /// The phone was seen at both airports, and there was no other way to get there in the time.
    public var sure: Bool

    /// As an entry for the log. The times are left out: they'd be a guess, and the real ones may turn up later.
    public var flight: LoggedFlight {
        LoggedFlight(id: "phone-\(from)-\(to)-\(landed / 60_000)", from: from, to: to, date: msToZoned(left, airport(code: from)?.tz ?? "UTC").date, source: .phone, ref: "phone:\(from):\(to):\(landed / 60_000)")
    }
}

public struct FlightWatch: Codable, Hashable, Sendable {
    private struct Stay: Codable, Hashable, Sendable {
        var code: String
        var first: Int
        var last: Int
    }

    private struct Landing: Codable, Hashable, Sendable {
        var from: String
        var to: String
        /// When you were last at the airport it left from.
        var after: Int
        var landed: Int
        var sure: Bool
        /// On the ground for certain, not passing over on the way down to another.
        var down: Bool
    }

    private var last: Sighting?
    /// The last airport you were at, until you've been away from it on the ground for a while.
    private var at: Stay?
    /// The one before, if this one may only have been flown over.
    private var before: Stay?
    /// When you were first seen away from it.
    private var left: Int?
    private var flying = false
    private var landing: Landing?

    public init() {}

    /// When the phone was last seen.
    public var seen: Int? { last?.ms }
    /// Whether it's come down, or nearly, and isn't sure yet where.
    public var isLanding: Bool { landing != nil }

    private static let minute = 60_000
    private static let hour = 60 * minute

    // MARK: Taking one in

    /// Takes in where the phone is now. Returns flights that have clearly landed.
    public mutating func see(_ s: Sighting) -> [NoticedFlight] {
        guard s.within <= 10_000, s.within >= 0 else { return [] }
        guard let prev = last else {
            last = s
            if let here = Self.airportAt(s) { at = Stay(code: here.code, first: s.ms, last: s.ms) }
            return []
        }
        guard s.ms > prev.ms else { return [] }
        let step = Self.speed(prev, s)
        // Faster than any airliner: the phone got it wrong. (Wi-Fi in a plane can say it's where it was last week.)
        if step > 400, distanceKm(prev.spot, s.spot) > 50 { return [] }
        defer { last = s }

        let here = Self.airportAt(s)
        // Seen going faster than any train, or no faster than on a road.
        let inAir = (s.speed ?? 0) > 97, onGround = s.speed.map { $0 < 45 } ?? false

        if let l = landing {
            if inAir {
                // Only passing over.
                landing = nil; flying = true
                return []
            }
            let to = airport(code: l.to)!, on = distanceKm(to.spot, s.spot)
            if !l.down, on >= 80, Double(s.ms - l.landed) / Double(Self.minute) < on / 14 + 25 {
                // Too far on to have landed and left again.
                landing = nil; flying = true
                return move(prev, s, step, here, inAir, onGround).map { [$0] } ?? []
            }
            if let here, here.code != l.to {
                // Lower and lower over one airport, then on the ground at the next.
                if !l.down, s.ms - l.landed < 30 * Self.minute, distanceKm(here.spot, to.spot) < 120, here.code != l.from {
                    landing!.to = here.code
                    landing!.landed = s.ms
                    landing!.down = onGround
                    return settle(now: s.ms).map { [$0] } ?? []
                }
            } else if onGround || s.ms - l.landed >= 5 * Self.minute {
                landing!.down = true
            }
            // It may already be at the end of the next one.
            return [settle(now: .max), move(prev, s, step, here, inAir, onGround)].compactMap { $0 }
        }
        return move(prev, s, step, here, inAir, onGround).map { [$0] } ?? []
    }

    /// The flight that's just landed, once there's been time to be sure of the airport.
    public mutating func settle(now: Int) -> NoticedFlight? {
        guard let l = landing, l.down || now - l.landed >= 20 * Self.minute else { return nil }
        landing = nil; flying = false; before = nil; left = nil
        at = Stay(code: l.to, first: l.landed, last: l.landed)
        let usual = usualMinutes(km: distanceKm(airport(code: l.from)!.spot, airport(code: l.to)!.spot))
        return NoticedFlight(from: l.from, to: l.to, left: max(l.after, l.landed - usual * Self.minute), landed: l.landed, sure: l.sure)
    }

    private mutating func move(_ prev: Sighting, _ s: Sighting, _ step: Double, _ here: Airport?, _ inAir: Bool, _ onGround: Bool) -> NoticedFlight? {
        if inAir {
            if at == nil, let a = Self.near(prev, 60) { at = Stay(code: a.code, first: prev.ms, last: prev.ms) }
            flying = at != nil
            return nil
        }
        if let here, here.code == at?.code {
            at!.last = s.ms
            left = nil; flying = false
            return nil
        }
        if let from = origin(prev, s, step) {
            let a = airport(code: from.code)!
            if let here {
                if distanceKm(a.spot, here.spot) >= 80 {
                    landing = Landing(from: a.code, to: here.code, after: from.last, landed: s.ms, sure: from.sure, down: onGround)
                    return settle(now: s.ms)
                }
            } else if flying && step < 97 || onGround, let to = Self.near(s, 60), distanceKm(a.spot, to.spot) >= 80 {
                // The phone came back on after the airport, on the way into town.
                landing = Landing(from: a.code, to: to.code, after: from.last, landed: s.ms, sure: false, down: true)
                return settle(now: s.ms)
            } else if step >= 97 || jump(a, s) >= 150 && (step >= 45 || jump(a, s) >= 300) {
                // Still on its way, or down somewhere: the next one tells.
                if at == nil { at = Stay(code: a.code, first: from.last, last: from.last) }
                flying = true
                return nil
            }
        }

        // On the ground.
        flying = false
        if let here {
            if let a = at, let was = airport(code: a.code), distanceKm(was.spot, here.spot) < 80 { before = a } else { before = nil }
            at = Stay(code: here.code, first: s.ms, last: s.ms)
            left = nil
        } else if at != nil {
            left = left ?? s.ms
            if s.ms - left! > 45 * Self.minute { at = nil; before = nil; left = nil }
        }
        return nil
    }

    // MARK: Whether you flew, and from where

    /// The airport a flight that's brought you here left from, or nil if you could have come by road or rail.
    private func origin(_ prev: Sighting, _ s: Sighting, _ step: Double) -> (code: String, last: Int, sure: Bool)? {
        let jump = distanceKm(prev.spot, s.spot), took = s.ms - prev.ms
        let usual = usualMinutes(km: jump) * Self.minute
        guard let a = at else {
            // Not seen at an airport at all: only a leap says so, and it's a guess where from.
            guard jump >= 150 && step >= 70 || jump >= 400 && took <= usual + 10 * Self.hour, let from = Self.near(prev, 60) else { return nil }
            return (from.code, prev.ms, false)
        }
        // Up in the air past one airport just after leaving another.
        var from = a
        if let b = before, a.last - a.first < 10 * Self.minute, a.first - b.last < 2 * Self.hour { from = b }
        if flying { return (from.code, from.last, true) }
        if left == nil {
            // Straight from the airport, with nothing seen on the way. A long wait there doesn't show; a night at its hotel may not either.
            let far = jump >= 300
            guard jump >= 60, took <= usual + (far ? 36 : 6) * Self.hour else { return nil }
            return (from.code, from.last, step >= 55 || far && took <= usual + 6 * Self.hour)
        }
        // Seen once more on the way up.
        guard jump >= 60, step >= 83 else { return nil }
        return (from.code, from.last, step >= 97)
    }

    private func jump(_ a: Airport, _ s: Sighting) -> Double { distanceKm(a.spot, s.spot) }

    /// Metres a second between two, allowing for how far off each may be.
    private static func speed(_ a: Sighting, _ b: Sighting) -> Double {
        max(0, distanceKm(a.spot, b.spot) * 1000 - a.within - b.within) / (Double(max(1, b.ms - a.ms)) / 1000)
    }

    /// The airport it's at: the terminals and runways are within a few kilometres of the middle.
    private static func airportAt(_ s: Sighting) -> Airport? {
        nearest(s.spot, 4 + min(s.within, 2000) / 1000, in: airports)
    }

    /// The airport it was most likely for, preferring one people fly to a lot.
    private static func near(_ s: Sighting, _ km: Double) -> Airport? {
        nearest(s.spot, km, in: bigAirports) ?? nearest(s.spot, km, in: airports)
    }

    private static func nearest(_ s: Spot, _ km: Double, in list: [Airport]) -> Airport? {
        // A degree of latitude is 111 km, which rules out most without the sums.
        list.lazy.filter { abs($0.lat - s.lat) * 111 <= km + 1 }.map { ($0, distanceKm($0.spot, s)) }.filter { $0.1 <= km }.min { $0.1 < $1.1 }?.0
    }
}

// MARK: - Into the log

extension FlightLog {
    /// Adds a flight the phone noticed, unless it's in the log already. Returns whether it was new.
    @discardableResult
    public mutating func notice(_ n: NoticedFlight) -> Bool {
        let f = n.flight
        if let r = f.ref, dismissed.contains(r) || flights.contains(where: { $0.ref == r }) { return false }
        if flights.contains(where: { sameFlight($0, f) }) || covers(f) { return false }
        flights.append(f)
        noticed[f.id] = n.sure
        return true
    }

    /// Whether flights that are there make up this one: the phone may have stayed off while you changed planes.
    private func covers(_ f: LoggedFlight) -> Bool {
        guard let day = epochDay(f.date) else { return false }
        let about = inOrder.filter { epochDay($0.date).map { abs($0 - day) <= 1 } ?? false }
        for (i, first) in about.enumerated() where nearby(first.from, f.from) {
            var at = first
            for next in about[(i + 1)...].prefix(3) {
                guard nearby(at.to, next.from) else { break }
                if nearby(next.to, f.to) { return true }
                at = next
            }
        }
        return false
    }

    /// Flights the phone noticed that you haven't looked at yet, newest first.
    public var unseen: [LoggedFlight] { inOrder.reversed().filter { noticed[$0.id] != nil } }
}

/// The same airport, or another of the same city's.
func nearby(_ a: String, _ b: String) -> Bool {
    if a == b { return true }
    guard let x = airport(code: a), let y = airport(code: b) else { return false }
    return distanceKm(x.spot, y.spot) < 100
}
