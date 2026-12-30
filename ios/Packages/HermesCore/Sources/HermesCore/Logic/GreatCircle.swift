import Foundation

// Flying distances and paths: the shortest way over a round Earth.

public struct Spot: Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

extension Airport {
    public var spot: Spot { Spot(lat: lat, lon: lon) }
}

public let earthRoundKm = 40_075.0
public let moonKm = 384_400.0
public let kmPerMile = 1.609344

public func distanceKm(_ a: Spot, _ b: Spot) -> Double {
    let p1 = a.lat * .pi / 180, p2 = b.lat * .pi / 180
    let dp = p2 - p1, dl = (b.lon - a.lon) * .pi / 180
    let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
    return 2 * 6371.0088 * asin(min(1, h.squareRoot()))
}

/// Part of the way along, from 0 to 1.
public func along(_ a: Spot, _ b: Spot, _ t: Double) -> Spot {
    let d = distanceKm(a, b) / 6371.0088
    guard d > 1e-9 else { return a }
    let p1 = a.lat * .pi / 180, l1 = a.lon * .pi / 180, p2 = b.lat * .pi / 180, l2 = b.lon * .pi / 180
    let f = sin((1 - t) * d) / sin(d), g = sin(t * d) / sin(d)
    let x = f * cos(p1) * cos(l1) + g * cos(p2) * cos(l2)
    let y = f * cos(p1) * sin(l1) + g * cos(p2) * sin(l2)
    let z = f * sin(p1) + g * sin(p2)
    return Spot(lat: atan2(z, (x * x + y * y).squareRoot()) * 180 / .pi, lon: atan2(y, x) * 180 / .pi)
}

/// The way a flight goes, for drawing. That's the shortest way, except that maps can't draw the poles themselves:
/// a way over the top bends just enough to miss them.
public struct FlightWay: Sendable {
    public let a: Spot
    public let b: Spot
    private var side = (x: 0.0, y: 0.0, z: 0.0)
    private var bend = 0.0
    public var bends: Bool { bend > 0 }

    public init(_ a: Spot, _ b: Spot, farthestNorth: Double = 82) {
        self.a = a; self.b = b
        func most(_ w: FlightWay) -> Spot { stride(from: 0.02, to: 1, by: 0.02).map { w.at($0) }.max { abs($0.lat) < abs($1.lat) } ?? a }
        let top = most(self)
        guard abs(top.lat) > farthestNorth, max(abs(a.lat), abs(b.lat)) < farthestNorth - 2 else { return }
        let p = Self.vector(a), q = Self.vector(b)
        var n = (x: p.y * q.z - p.z * q.y, y: p.z * q.x - p.x * q.z, z: p.x * q.y - p.y * q.x)
        let l = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        guard l > 1e-6 else { return }
        // Away from the pole it comes near.
        let s = (n.z > 0) == (top.lat > 0) ? -1 / l : 1 / l
        n = (n.x * s, n.y * s, n.z * s)
        side = n
        var low = 0.0, high = 0.5
        for _ in 0..<20 {
            bend = (low + high) / 2
            if abs(most(self).lat) > farthestNorth { low = bend } else { high = bend }
        }
        bend = high
    }

    private static func vector(_ s: Spot) -> (x: Double, y: Double, z: Double) {
        let p = s.lat * .pi / 180, l = s.lon * .pi / 180
        return (cos(p) * cos(l), cos(p) * sin(l), sin(p))
    }

    public func at(_ t: Double) -> Spot {
        let s = along(a, b, t)
        guard bend > 0 else { return s }
        let v = Self.vector(s), k = bend * sin(.pi * t)
        let x = v.x + side.x * k, y = v.y + side.y * k, z = v.z + side.z * k
        return Spot(lat: atan2(z, (x * x + y * y).squareRoot()) * 180 / .pi, lon: atan2(y, x) * 180 / .pi)
    }
}

/// The compass direction to set off in, in degrees from north.
public func bearing(_ a: Spot, _ b: Spot) -> Double {
    let p1 = a.lat * .pi / 180, p2 = b.lat * .pi / 180, dl = (b.lon - a.lon) * .pi / 180
    let deg = atan2(sin(dl) * cos(p2), cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)) * 180 / .pi
    return (deg + 360).truncatingRemainder(dividingBy: 360)
}

/// The middle of some places on the globe, for pointing a camera at them. Nil if they cancel out.
public func middle(_ spots: [Spot]) -> Spot? {
    var x = 0.0, y = 0.0, z = 0.0
    for s in spots {
        let p = s.lat * .pi / 180, l = s.lon * .pi / 180
        x += cos(p) * cos(l); y += cos(p) * sin(l); z += sin(p)
    }
    guard (x * x + y * y + z * z).squareRoot() > 1e-6 * Double(max(1, spots.count)) else { return nil }
    return Spot(lat: atan2(z, (x * x + y * y).squareRoot()) * 180 / .pi, lon: atan2(y, x) * 180 / .pi)
}

/// Gate to gate, when the times aren't known: about 840 km/h, and half an hour to get up and down.
public func usualMinutes(km: Double) -> Int { Int((35 + km / 14).rounded()) }

/// Whether the shortest way passes over the equator, the 180° line or the Arctic.
public func crossesEquator(_ a: Spot, _ b: Spot) -> Bool { (a.lat < 0) != (b.lat < 0) }

public func crossesDateLine(_ a: Spot, _ b: Spot) -> Bool { abs(a.lon - b.lon) > 180 }

public func overTheArctic(_ a: Spot, _ b: Spot) -> Bool {
    max(a.lat, b.lat) < 66.5 && stride(from: 0.05, to: 1, by: 0.05).contains { along(a, b, $0).lat > 66.56 }
}
