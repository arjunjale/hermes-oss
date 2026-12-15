import SwiftUI
import HermesSync

/// Connecting and signing in to a Hermes server, in a sheet that closes once you're in.
struct ServerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch (model.server, model.serverPhase) {
                case (nil, _), (_, .none): ServerSetupView()
                case (_, .signIn): AccessSignInGate()
                case (_, .ready): ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: model.serverPhase) { _, phase in
            if phase == .ready { dismiss() }
        }
    }
}
