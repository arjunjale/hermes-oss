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

    var body: some View {
        Group {
            if let demo = model.demo {
                TripScreen(store: demo, onClose: { model.closeDemo() })
            } else {
                switch model.phase {
                case .setup: ServerSetupView()
                case .signIn: AccessSignInGate()
                case .ready: TripListView()
                }
            }
        }
        .animation(.default, value: model.phase)
    }
}
