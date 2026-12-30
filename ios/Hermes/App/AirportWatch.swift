import CoreLocation
import Observation
import UIKit
import HermesCore

/// Notices when the phone has gone from one airport to another. iOS says when it's moved a fair way, going by cell
/// towers and Wi-Fi rather than GPS, and starts Hermes for it if need be. Off unless you turn it on. Only the last
/// place and airport are kept, in one file on this phone.
@Observable
final class AirportWatch: NSObject {
    /// What keeps it from noticing flights, for a line under its switch.
    enum Trouble {
        /// Location is off for Hermes.
        case refused
        /// It may only look while Hermes is open.
        case onlyInUse
        /// It's told about where, not where.
        case vague
        /// iOS may not start Hermes for it.
        case noRefresh
    }

    private(set) var isOn = UserDefaults.standard.bool(forKey: AirportWatch.key)
    private var status = CLAuthorizationStatus.notDetermined
    private var vague = false
    private var noRefresh = false

    /// What to do with a flight.
    @ObservationIgnored var noticed: (NoticedFlight) -> Void = { _ in }
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var watch: FlightWatch
    @ObservationIgnored private var asking = false
    @ObservationIgnored private let file = URL.applicationSupportDirectory.appending(path: "Hermes/Flights/whereabouts.json")

    private static let key = "noticesFlights"

    override init() {
        watch = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(FlightWatch.self, from: $0) } ?? FlightWatch()
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        readStatus()
        // Started by iOS for a new place, it has to ask again to be told.
        start()
    }

    var trouble: Trouble? {
        guard isOn else { return nil }
        switch status {
        case .denied, .restricted: return .refused
        case .authorizedWhenInUse: return .onlyInUse
        case .authorizedAlways: return vague ? .vague : noRefresh ? .noRefresh : nil
        default: return nil
        }
    }

    func turn(on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.key)
        guard on else {
            manager.stopMonitoringSignificantLocationChanges()
            manager.stopMonitoringVisits()
            watch = FlightWatch()
            try? FileManager.default.removeItem(at: file)
            return
        }
        asking = true
        ask()
        start()
    }

    /// Hermes was opened: looks where the phone is, if it hasn't for a while, and lets a landing settle.
    func look() {
        readStatus()
        guard isOn, status == .authorizedAlways else { return }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        if let f = watch.settle(now: now) { save(); noticed(f) }
        if now - (watch.seen ?? 0) > 5 * 60_000 || watch.isLanding { manager.requestLocation() }
    }

    /// iOS wants it asked for in two steps: while using Hermes, then always.
    private func ask() {
        guard asking else { return }
        switch status {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: asking = false; manager.requestAlwaysAuthorization()
        default: asking = false
        }
    }

    private func start() {
        guard isOn, status == .authorizedAlways else { return }
        manager.startMonitoringSignificantLocationChanges()
        manager.startMonitoringVisits()
    }

    private func readStatus() {
        if status != manager.authorizationStatus { status = manager.authorizationStatus }
        if vague != (manager.accuracyAuthorization == .reducedAccuracy) { vague.toggle() }
        if noRefresh != (UIApplication.shared.backgroundRefreshStatus == .denied) { noRefresh.toggle() }
    }

    private func take(_ s: Sighting) {
        guard isOn, status == .authorizedAlways else { return }
        let before = watch
        let flights = watch.see(s)
        if watch != before { save() }
        flights.forEach(noticed)
        // Just landed, or on the way down over one airport to another: a proper look tells which.
        if watch.isLanding { manager.requestLocation() }
    }

    private func save() {
        try? JSONEncoder().encode(watch).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var url = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

extension AirportWatch: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        readStatus()
        ask()
        start()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations {
            take(Sighting(ms: Int(l.timestamp.timeIntervalSince1970 * 1000), lat: l.coordinate.latitude, lon: l.coordinate.longitude,
                          within: l.horizontalAccuracy, speed: l.speed >= 0 ? l.speed : nil))
        }
    }

    /// Somewhere the phone has stayed a while. It's said on arriving and again on leaving.
    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        for t in [visit.arrivalDate, visit.departureDate] where t != .distantPast && t != .distantFuture {
            take(Sighting(ms: Int(t.timeIntervalSince1970 * 1000), lat: visit.coordinate.latitude, lon: visit.coordinate.longitude,
                          within: visit.horizontalAccuracy, speed: 0))
        }
    }

    /// The next place comes in its own time.
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
