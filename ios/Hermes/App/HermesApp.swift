import SwiftUI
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

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("theme") private var theme = "system"
    @State private var grace = UIBackgroundTaskIdentifier.invalid

    /// Light or dark by choice; nil follows the device.
    private var scheme: ColorScheme? { theme == "light" ? .light : theme == "dark" ? .dark : nil }

    var body: some View {
        // Trips live on this phone; a server is optional (Settings), so the list is home.
        TripListView()
            .onOpenURL { model.importFile($0) } // a trip file shared to Hermes
            .preferredColorScheme(scheme)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: Task { await returned() }
                case .background: left()
                default: break
                }
            }
            // A locked phone can't serve a computer that's in the middle of editing.
            .onChange(of: model.link.isOn && model.link.computers > 0) { _, busy in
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
    }

    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }
}
