import SwiftUI
import EventKit
import UIKit
import HermesSync

@main
struct HermesApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

enum AppTab: String { case trips, flights }

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("theme") private var theme = "system"
    @State private var grace = UIBackgroundTaskIdentifier.invalid
    @AppStorage("tab") private var tab = AppTab.trips

    /// Light or dark by choice; nil follows the device.
    private var scheme: ColorScheme? { theme == "light" ? .light : theme == "dark" ? .dark : nil }

    var body: some View {
        // Trips live on this phone; a server is optional (Settings), so the list is home.
        TabView(selection: $tab) {
            Tab("Trips", systemImage: "suitcase", value: AppTab.trips) { TripListView() }
            Tab("Flights", systemImage: "globe.americas", value: AppTab.flights) { FlightsScreen(showing: tab == .flights) }
        }
            // What an opened file had in it is shown on its own screen.
            .onChange(of: model.openedFlights) { if model.openedFlights != nil { tab = .flights } }
            .onChange(of: model.imported?.id) { if model.imported != nil { tab = .trips } }
            .onChange(of: model.openRequest, initial: false) { if model.openRequest != nil { tab = .trips } }
            .onChange(of: model.importError) { if model.importError != nil { tab = .trips } }
            .task {
                await model.checkCalendar(after: 0)
                model.airportWatch.look()
            }
            // A flight put in the calendar while Hermes is open.
            .task {
                // iOS only says so to an app that has the calendar open.
                let store = EKEventStore()
                defer { withExtendedLifetime(store) {} }
                for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in }) {
                    // One edit can say so several times.
                    try? await Task.sleep(for: .seconds(2))
                    await model.checkCalendar(after: 0)
                }
            }
            .onOpenURL { model.importFile($0) } // a trip file shared to Hermes
            .preferredColorScheme(scheme)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: Task { await returned() }
                case .background: left()
                default: break
                }
            }
            // A locked phone can't serve a computer that's in the middle of editing, or play your flights.
            .onChange(of: (model.link.isOn && model.link.computers > 0) || model.playing) { _, busy in
                UIApplication.shared.isIdleTimerDisabled = busy
            }
    }

    /// Glancing at another app doesn't cut off a linked computer: iOS gives the app about half a
    /// minute more. After that the computer waits until Hermes is open again.
    private func left() {
        guard model.link.isOn, grace == .invalid else { return }
        grace = UIApplication.shared.beginBackgroundTask(withName: "Computer link") {
            Task {
                await model.link.pause()
                endGrace()
            }
        }
    }

    private func returned() async {
        endGrace()
        await model.link.resume()
        await model.checkCalendar()
        model.airportWatch.look()
    }

    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }
}
