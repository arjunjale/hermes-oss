import Foundation

/// Your flights laid end to end in the order you took them, for playing back and scrubbing through.
/// Times are in seconds at normal speed.
public struct FlightReplay: Sendable {
    public struct Moment: Equatable, Sendable {
        /// The flight in the air, or that has just landed.
        public var index: Int
        /// How far along it is, from 0 to 1.
        public var part: Double
        public var landed: Bool { part >= 1 }
    }

    /// A year's stretch of it.
    public struct Chapter: Equatable, Sendable {
        public var year: Int
        public var from: Double
        public var to: Double
    }

    public let flights: [LoggedFlight]
    public let ends: [(from: Spot, to: Spot)]
    public let kms: [Double]
    /// How long each is in the air. After that it waits a moment on the ground.
    public let lengths: [Double]
    public let starts: [Double]
    public let total: Double
    public let chapters: [Chapter]

    /// On the ground between flights.
    public static let rest = 0.5

    private let kmBefore: [Double]
    /// How many flights have to have landed before an airport has been seen; 0 for where the first one leaves.
    private let seen: [String: Double]

    /// Only some years, or all of them if none are given. Nil if there's nothing to play.
    public init?(log: FlightLog, years: Set<Int> = [], now: Date = Date()) {
        flights = log.inOrder.filter { f in
            log.flown(f, now: now) && log.airport(f.from) != nil && log.airport(f.to) != nil
                && (years.isEmpty || Int(f.date.prefix(4)).map(years.contains) == true)
        }
        guard !flights.isEmpty else { return nil }
        ends = flights.map { (log.airport($0.from)!.spot, log.airport($0.to)!.spot) }
        kms = flights.map(log.km)
        lengths = kms.map(Self.length)
        var at = 0.0, km = 0.0, starts: [Double] = [], before: [Double] = [], seen: [String: Double] = [:], chapters: [Chapter] = []
        for (i, f) in flights.enumerated() {
            starts.append(at); before.append(km)
            // It's seen leaving from the moment that flight is on, and landing once it's down.
            seen[f.from] = min(seen[f.from] ?? .infinity, Double(i))
            seen[f.to] = min(seen[f.to] ?? .infinity, Double(i) + 0.5)
            let end = at + lengths[i] + Self.rest, year = Int(f.date.prefix(4)) ?? 0
            if chapters.last?.year == year { chapters[chapters.count - 1].to = end } else { chapters.append(Chapter(year: year, from: at, to: end)) }
            at = end; km += kms[i]
        }
        self.starts = starts; self.seen = seen; self.chapters = chapters
        kmBefore = before
        total = at
    }

    /// Slow enough to follow: a couple of seconds for a short hop, up to five across the world.
    static func length(km: Double) -> Double { 2.4 + min(2.6, km / 4200) }

    public func at(_ time: Double) -> Moment {
        let t = min(total, max(0, time))
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= t { low = mid } else { high = mid - 1 }
        }
        return Moment(index: low, part: min(1, (t - starts[low]) / lengths[low]))
    }

    /// The airports you'd been to by then.
    public func airports(at m: Moment) -> Set<String> {
        let by = Double(m.index) + (m.landed ? 0.5 : 0)
        return Set(seen.filter { $0.value <= by }.keys)
    }

    public func km(at m: Moment) -> Double { kmBefore[m.index] + kms[m.index] * m.part }

    /// Where the next flight starts, or the end after the last one.
    public func next(after time: Double) -> Double {
        let i = at(time).index + 1
        return i < starts.count ? starts[i] : total
    }

    /// The start of this flight, or of the one before if it has only just begun.
    public func previous(before time: Double) -> Double {
        let i = at(time).index
        return time - starts[i] > 0.8 ? starts[i] : starts[max(0, i - 1)]
    }
}
