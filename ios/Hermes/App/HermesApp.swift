import SwiftUI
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
    @AppStorage("theme") private var theme = "system"

    /// Light or dark by choice; nil follows the device.
    private var scheme: ColorScheme? { theme == "light" ? .light : theme == "dark" ? .dark : nil }

    var body: some View {
        // Trips live on this phone; a server is optional (Settings), so the list is home.
        TripListView()
            .onOpenURL { model.importFile($0) } // a trip file shared to Hermes
            .preferredColorScheme(scheme)
    }
}
