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
        let kept = Set(before.flights.map(\.id))
        let gone = log.flights.filter { !kept.contains($0.id) }.compactMap(\.ref)
        log = before
        log.dismissed.formUnion(gone)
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

    /// Flights booked in your trips, kept the same as they are there.
    public func follow(_ trips: [(state: TripState, me: String)]) {
        change { $0.follow(trips: trips) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
