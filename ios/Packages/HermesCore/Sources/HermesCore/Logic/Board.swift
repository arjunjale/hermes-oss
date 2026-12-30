import Foundation

// Turning touches on the calendar into times. The board's drawing and gestures live in the
// app; these rules are here so they can be tested.

/// A stretch of time on one day of the trip.
public struct TimeSlot: Hashable, Sendable {
    public var day: String
    /// Minutes after midnight.
    public var start: Int
    public var duration: Int

    public var end: Int { start + duration }

    public init(day: String, start: Int, duration: Int) {
        self.day = day; self.start = start; self.duration = duration
    }
}

/// How the calendar rounds what you touch, inside the hours it shows.
public struct SlotRules: Hashable, Sendable {
    /// The first and last minute the calendar shows.
    public var open: Int
    public var close: Int
    public static let step = 15

    public init(open: Int, close: Int) {
        self.open = open; self.close = close
    }

    public func snap(_ minute: Int) -> Int {
        Int((Double(minute) / Double(Self.step)).rounded()) * Self.step
    }

    /// Touching an empty spot marks an hour from the half hour you touched.
    public func touched(day: String, minute: Int) -> TimeSlot {
        let start = Swift.max(open, Swift.min(close - 30, floorDiv(minute, 30) * 30))
        return TimeSlot(day: day, start: start, duration: Swift.min(60, close - start))
    }

    /// Holding an empty spot and dragging: from the half hour you held to where your finger is.
    /// Dragging up instead ends the plan at that half hour.
    public func stretched(day: String, from held: Int, to minute: Int) -> TimeSlot {
        let anchor = touched(day: day, minute: held).start
        let finger = Swift.max(open, Swift.min(close, snap(minute)))
        if finger >= anchor {
            return TimeSlot(day: day, start: anchor, duration: Swift.max(Self.step, finger - anchor))
        }
        return TimeSlot(day: day, start: finger, duration: anchor + 30 - finger)
    }

    /// A plan picked up and put down at `minute`. One that already runs past the end of the
    /// day (a night bus) may still start as late as you like.
    public func moved(_ s: TimeSlot, to day: String, start minute: Int) -> TimeSlot {
        let last = s.end > close ? close - Self.step : close - s.duration
        return TimeSlot(day: day, start: Swift.max(open, Swift.min(Swift.max(open, last), snap(minute))), duration: s.duration)
    }

    /// Its end dragged to `minute`; its start stays.
    public func ending(_ s: TimeSlot, at minute: Int) -> TimeSlot {
        let end = Swift.max(s.start + Self.step, Swift.min(Swift.max(close, s.end), snap(minute)))
        return TimeSlot(day: s.day, start: s.start, duration: end - s.start)
    }

    /// Its start dragged to `minute`; its end stays.
    public func starting(_ s: TimeSlot, at minute: Int) -> TimeSlot {
        let start = Swift.max(Swift.min(open, s.start), Swift.min(s.end - Self.step, snap(minute)))
        return TimeSlot(day: s.day, start: start, duration: s.end - start)
    }

    private func floorDiv(_ a: Int, _ b: Int) -> Int { Int((Double(a) / Double(b)).rounded(.down)) }
}

/// Every hotel for a night (check-in day up to, not including, check-out): a group can split up.
public func hotelsFor(_ state: TripState, night day: String) -> [Booking] {
    hotels(state).filter { $0.startDate <= day && day < $0.endDate }
}
