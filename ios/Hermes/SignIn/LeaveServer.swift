import SwiftUI
import HermesSync

/// Signing out of a server, or forgetting it. If its trips are saved on this phone, asks whether
/// to keep them.
enum LeaveServer: Identifiable {
    case signOut, forget
    var id: Self { self }
}

extension View {
    func leaveServerDialog(_ leaving: Binding<LeaveServer?>) -> some View { modifier(LeaveServerDialog(leaving: leaving)) }
}

private struct LeaveServerDialog: ViewModifier {
    @Binding var leaving: LeaveServer?
    @Environment(AppModel.self) private var model

    private var asking: Bool { leaving != nil && model.savedServerTrips > 0 }
    private var trips: String { model.savedServerTrips == 1 ? "the trip" : "all \(model.savedServerTrips) trips" }

    func body(content: Content) -> some View {
        content
            .onChange(of: leaving) { _, l in
                if let l, model.savedServerTrips == 0 { go(l, keep: false) }
            }
            .alert("Keep your trips?", isPresented: Binding(get: { asking }, set: { if !$0 { leaving = nil } }), presenting: leaving) { l in
                Button("Keep copies on this phone") { go(l, keep: true) }
                Button("Remove from this phone", role: .destructive) { go(l, keep: false) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This phone has \(trips) from \(model.server?.host ?? "the server"). Copies stay here as your own trips; they stop following the live ones."
                    + (model.unsentChanges ? " Some of your changes haven't reached the server: removing loses them." : ""))
            }
    }

    private func go(_ l: LeaveServer, keep: Bool) {
        switch l {
        case .signOut: model.signOut(keep: keep)
        case .forget: model.forgetServer(keep: keep)
        }
        leaving = nil
    }
}
