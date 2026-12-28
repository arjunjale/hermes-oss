import Foundation
import Observation
import HermesCore

/// Your flight log, on this phone: one file under Application Support/Hermes/Flights, saved after every
/// change. Nothing in it leaves the device unless you share it.
@MainActor @Observable
public final class FlightBook {
    public private(set) var log: FlightLog
    /// What the last change did, for offering to undo it.
    public private(set) var undoTitle: String?
    /// Goes up with each change that can be undone, as two can have the same title.
    public private(set) var undoCount = 0

    @ObservationIgnored private var before: FlightLog?
    @ObservationIgnored private var stats: [Int: FlightStats] = [:]
    @ObservationIgnored private var statsFor: (log: FlightLog, day: Int)?
    @ObservationIgnored private var tripsFor: (log: FlightLog, names: [String: String], trips: [FlightTrip])?
    @ObservationIgnored private let file: URL

    public init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appending(path: "Hermes/Flights", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "log.json")
        log = FlightLog()
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            log = try JSONDecoder().decode(FlightLog.self, from: data)
        } catch {
            // A file that can't be read is kept beside the new one, never written over.
            try? FileManager.default.moveItem(at: file, to: folder.appending(path: "log-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    /// Changes the log and saves it. With a title, it can be undone.
    public func change(_ title: String? = nil, _ body: (inout FlightLog) -> Void) {
        var new = log
        body(&new)
        guard new != log else { return }
        if let title {
            before = log; undoTitle = title; undoCount += 1
        } else if var b = before {
            // What's changed since stays when the one before it is undone.
            body(&b)
            before = b
        }
        log = new
        save()
    }

    public func undo() {
        guard let before else { return }
        // What the undone change brought in was turned down, so it isn't offered as new again.
        let kept = Set(before.flights.map(\.id)), said = log.said
        let gone = log.flights.filter { !kept.contains($0.id) }.compactMap(\.ref)
        log = before
        log.dismissed.formUnion(gone)
        // Nor does what the calendar changed come round again.
        log.said = said
        clearUndo()
        save()
    }

    public func clearUndo() { before = nil; undoTitle = nil }

    /// What it adds up to, for all time or a year. Worked out once until something changes.
    public func stats(year: Int? = nil) -> FlightStats {
        // A flight counts from when it leaves, so yesterday's sums don't hold today.
        let hour = Int(Date().timeIntervalSince1970 / 3600)
        if statsFor?.log != log || statsFor?.day != hour { stats = [:]; statsFor = (log, hour) }
        if let s = stats[year ?? 0] { return s }
        let s = log.stats(year: year)
        stats[year ?? 0] = s
        return s
    }

    /// Your flights as trips, oldest first. `names` has your Hermes trips' names by id.
    public func trips(names: [String: String]) -> [FlightTrip] {
        if let t = tripsFor, t.names == names, t.log == log { return t.trips }
        let trips = log.trips(names: names)
        tripsFor = (log, names, trips)
        return trips
    }

    /// Flights booked in your trips, kept the same as they are there.
    public func follow(_ trips: [(state: TripState, me: String)]) {
        change { $0.follow(trips: trips) }
    }

    /// Calls a trip something else; blank for what it would be called anyway.
    public func rename(_ trip: FlightTrip, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        change { l in
            for f in trip.flights { l.tripNames[f.id] = nil }
            if !name.isEmpty { l.tripNames[trip.id] = name }
        }
    }

    /// Has a trip start with this flight, or carry on through it from the one before.
    public func startTrip(at flight: String, _ starts: Bool, _ title: String) { change(title) { $0.tripStarts[flight] = starts } }

    /// The flights in your calendar, new ones added and those still ahead kept the same as there. Returns what it did, if anything.
    @discardableResult
    public func follow(calendar found: [FoundFlight], calendars: Set<String>, from: String, to: String) -> String? {
        var new = log
        let title = new.follow(calendar: found, calendars: calendars, from: from, to: to).title
        if let title { change(title) { $0 = new } } else {
            // Nothing to see, so what can be undone is still the last thing you did.
            let was = Dictionary(uniqueKeysWithValues: log.flights.map { ($0.id, $0.ref) })
            let refs = new.flights.filter { was[$0.id] != $0.ref }
            change { l in
                l.said = new.said
                for f in refs { if let i = l.flights.firstIndex(where: { $0.id == f.id }) { l.flights[i].ref = f.ref } }
            }
        }
        return title
    }

    /// Adds a flight the phone noticed, unless it's there already.
    public func notice(_ n: NoticedFlight) { change { $0.notice(n) } }

    /// You've looked at a flight the phone noticed.
    public func looked(at id: String) { change { $0.noticed[id] = nil } }

    private func save() {
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
