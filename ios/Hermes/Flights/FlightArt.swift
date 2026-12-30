import SwiftUI
import HermesCore

// Drawn by hand, with nothing downloaded: the world as its own airports, flights as arcs over it,
// banknote line-work, and passport stamps.

extension Color {
    /// The one color for amounts in charts.
    static let chart = Color.dynamic(light: 0x2A78D6, dark: 0x3987E5)
    /// Behind the lists: a little lighter than black in the dark, so the panel stands out from the sky.
    static let panel = Color.dynamic(light: 0xFFFFFF, dark: 0x131316)

    private static let inks: [(UInt32, UInt32)] = [(0x2F4B9A, 0x8FA8F2), (0x9A2F45, 0xF08FA3), (0x2C6E49, 0x7FCB9E), (0x6B3FA0, 0xBE9BEE), (0xA8541C, 0xEDA675), (0x116B78, 0x74C5D1)]

    /// Stamp ink: always the same for the same thing.
    static func stampInk(_ id: String) -> Color {
        let h = steadyHash(id)
        let i = inks[Int((h ^ (h >> 15)) % UInt32(inks.count))]
        return .dynamic(light: i.0, dark: i.1)
    }
}

/// The same number for the same text on every launch, unlike `hashValue`.
func steadyHash(_ s: String) -> UInt32 { s.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }

/// Where flights go, as pairs of places.
struct Arcs: Equatable {
    var ways: [(Spot, Spot)]
    var ends: [Spot]

    init(_ flights: [LoggedFlight], _ log: FlightLog) {
        var routes: Set<Route> = [], codes: Set<String> = []
        for f in flights { routes.insert(f.route); codes.formUnion([f.from, f.to]) }
        ways = routes.sorted { $0.id < $1.id }.compactMap { r in
            guard let a = log.airport(r.a), let b = log.airport(r.b) else { return nil }
            return (a.spot, b.spot)
        }
        ends = codes.sorted().compactMap { log.airport($0)?.spot }
    }

    static func == (a: Arcs, b: Arcs) -> Bool {
        a.ends == b.ends && a.ways.count == b.ways.count && zip(a.ways, b.ways).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

/// The world flat, in dots, with your flights over it.
struct DotMap: View {
    let arcs: Arcs
    var land: Color
    var line: Color
    var end: Color
    var width: CGFloat = 1

    var body: some View {
        Canvas { c, size in
            // From 72° north to 56° south, where people fly.
            func at(_ s: Spot) -> CGPoint { CGPoint(x: (s.lon + 180) / 360 * size.width, y: (76 - s.lat) / 134 * size.height) }
            let r = max(0.5, size.width / 620)
            var dots = Path()
            for a in airports where a.lat < 76 && a.lat > -56 { let p = at(a.spot); dots.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
            c.fill(dots, with: .color(land))
            var lines = Path()
            for (a, b) in arcs.ways {
                let n = min(64, max(8, Int(distanceKm(a, b) / 200)))
                var before: CGPoint?
                for i in 0...n {
                    let p = at(along(a, b, Double(i) / Double(n)))
                    // Off one edge and on at the other.
                    if let q = before, abs(q.x - p.x) < size.width / 2 { lines.addLine(to: p) } else { lines.move(to: p) }
                    before = p
                }
            }
            c.stroke(lines, with: .color(line), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            let e = r * 2.2
            var ends = Path()
            for s in arcs.ends { let p = at(s); ends.addEllipse(in: CGRect(x: p.x - e, y: p.y - e, width: e * 2, height: e * 2)) }
            c.fill(ends, with: .color(end))
        }
        .aspectRatio(360 / 134, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The world as a ball, seen from above a place.
struct BallMap: View {
    let arcs: Arcs
    var over: Spot
    var land: Color
    var grid: Color
    var line: Color
    var end: Color
    var width: CGFloat = 1.6
    var glow: CGFloat = 0

    var body: some View {
        Canvas { c, size in
            let r = min(size.width, size.height) / 2 - 2, mid = CGPoint(x: size.width / 2, y: size.height / 2)
            let p0 = over.lat * .pi / 180
            func at(_ s: Spot) -> CGPoint? {
                let p = s.lat * .pi / 180, l = (s.lon - over.lon) * .pi / 180
                guard sin(p0) * sin(p) + cos(p0) * cos(p) * cos(l) > 0 else { return nil }
                return CGPoint(x: mid.x + r * cos(p) * sin(l), y: mid.y - r * (cos(p0) * sin(p) - sin(p0) * cos(p) * cos(l)))
            }
            func trace(_ into: inout Path, _ spots: [Spot]) {
                var on = false
                for s in spots {
                    if let p = at(s) { if on { into.addLine(to: p) } else { into.move(to: p) }; on = true } else { on = false }
                }
            }
            var lines = Path()
            for lat in stride(from: -60.0, through: 60, by: 30) { trace(&lines, stride(from: -180.0, through: 180, by: 5).map { Spot(lat: lat, lon: $0) }) }
            for lon in stride(from: -180.0, to: 180, by: 30) { trace(&lines, stride(from: -90.0, through: 90, by: 5).map { Spot(lat: $0, lon: lon) }) }
            lines.addEllipse(in: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2))
            c.stroke(lines, with: .color(grid), lineWidth: 0.7)
            let d = max(0.6, r / 190)
            var dots = Path()
            for a in airports { if let p = at(a.spot) { dots.addEllipse(in: CGRect(x: p.x - d, y: p.y - d, width: d * 2, height: d * 2)) } }
            c.fill(dots, with: .color(land))
            var ways = Path()
            for (a, b) in arcs.ways {
                let n = min(72, max(8, Int(distanceKm(a, b) / 150)))
                trace(&ways, (0...n).map { along(a, b, Double($0) / Double(n)) })
            }
            if glow > 0 {
                var g = c
                g.addFilter(.blur(radius: glow))
                g.stroke(ways, with: .color(line), style: StrokeStyle(lineWidth: width * 2.4, lineCap: .round))
            }
            c.stroke(ways, with: .color(line), style: StrokeStyle(lineWidth: width, lineCap: .round))
            let e = width * 1.7
            var ends = Path()
            for s in arcs.ends { if let p = at(s) { ends.addEllipse(in: CGRect(x: p.x - e, y: p.y - e, width: e * 2, height: e * 2)) } }
            c.fill(ends, with: .color(end))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The fine woven lines printed on banknotes and passports.
struct Guilloche: View {
    var ink: Color
    var bands = 3

    var body: some View {
        Canvas { c, size in
            for b in 0..<bands {
                let mid = size.height * (Double(b) + 0.5) / Double(bands), tall = size.height / Double(bands) * 0.62
                for k in 0..<16 {
                    let shift = Double(k) / 16 * 2 * .pi
                    var p = Path()
                    for i in 0...160 {
                        let x = Double(i) / 160, a = x * 2 * .pi
                        let y = mid + tall * sin(a * (2 + Double(b % 2)) + shift) * (0.45 + 0.55 * sin(a * 1.5 + shift * 0.5 + Double(b)))
                        let q = CGPoint(x: x * size.width, y: y)
                        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                    }
                    c.stroke(p, with: .color(ink), lineWidth: 0.45)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The round figure in the corner of a banknote.
struct Rosette: View {
    var ink: Color
    var petals = 12

    var body: some View {
        Canvas { c, size in
            let r = min(size.width, size.height) / 2, mid = CGPoint(x: size.width / 2, y: size.height / 2)
            for k in 0..<14 {
                let f = 0.35 + 0.62 * Double(k) / 13
                var p = Path()
                for i in 0...360 {
                    let a = Double(i) * .pi / 180
                    let q = r * f * (0.78 + 0.22 * cos(a * Double(petals) + Double(k) * 0.45))
                    let at = CGPoint(x: mid.x + q * cos(a), y: mid.y + q * sin(a))
                    if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                }
                c.stroke(p, with: .color(ink), lineWidth: 0.6)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Stamps

/// The stamp for the first time you landed in a country.
struct CountryStamp: View {
    let country: CountryVisits
    var size: CGFloat = 104

    var body: some View {
        let h = steadyHash(country.code), ink = Color.stampInk(country.code)
        let name = countryName(country.code).uppercased()
        ZStack {
            outline.stroke(ink, lineWidth: size * 0.022)
            outline.inset(by: size * 0.045).stroke(ink.opacity(0.7), lineWidth: size * 0.008)
            VStack(spacing: size * 0.015) {
                Text(name)
                    .font(.system(size: size * 0.115, weight: .heavy, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
                Text(Fmt.stampDate(country.first))
                    .font(.system(size: size * 0.105, weight: .bold, design: .monospaced))
                HStack(spacing: size * 0.03) {
                    Image(systemName: "airplane.arrival").font(.system(size: size * 0.09, weight: .bold))
                    Text(country.firstAirport).font(.system(size: size * 0.115, weight: .heavy, design: .monospaced))
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, size * 0.13)
        }
        .frame(width: size, height: size * 0.82)
        .opacity(0.88)
        .rotationEffect(.degrees(Double(h % 17) - 8))
        .accessibilityElement()
        .accessibilityLabel("\(countryName(country.code)), first in \(Fmt.monthYear(country.first)) at \(country.firstAirport)")
    }

    private var outline: StampOutline { StampOutline(kind: Int(steadyHash(country.code) >> 4) % 5) }
}

/// The shapes stamps come in: an oval, a box, a pill, and cut corners.
nonisolated struct StampOutline: InsettableShape {
    var kind: Int
    var by: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: by, dy: by)
        switch kind {
        case 0: return Path(ellipseIn: r)
        case 1: return Path(roundedRect: r, cornerRadius: r.width * 0.1)
        case 2: return polygon(8, r)
        case 3: return Path(roundedRect: r, cornerRadius: r.height / 2)
        default: return polygon(6, r)
        }
    }

    func inset(by n: CGFloat) -> StampOutline { StampOutline(kind: kind, by: by + n) }

    /// Stretched to fit, flat on top.
    private func polygon(_ sides: Int, _ r: CGRect) -> Path {
        var p = Path()
        let k = 1 / cos(.pi / Double(sides))
        for i in 0..<sides {
            let a = (Double(i) + 0.5) / Double(sides) * 2 * .pi - .pi / 2
            let q = CGPoint(x: r.midX + r.width / 2 * min(1, max(-1, k * cos(a))), y: r.midY + r.height / 2 * min(1, max(-1, k * sin(a))))
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }
}
