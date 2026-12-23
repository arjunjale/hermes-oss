import SwiftUI

// Controls shared across screens.

extension View {
    /// The main button on a screen: filled with the accent color. The accent is near-black in
    /// light mode and near-white in dark, so the label takes the opposite; the system's
    /// `.borderedProminent` always writes in white.
    func prominentButton() -> some View { modifier(ProminentButton()) }
}

private struct ProminentButton: ViewModifier {
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .foregroundStyle(enabled ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(.secondary))
    }
}

extension Color {
    /// Switches that are on. Their knob is white, so the near-white dark accent won't do.
    static let switchOn = Color.green

    /// The accent, for system controls that always write on it in white (the paste button).
    static let underWhite = Color.dynamic(light: 0x18181B, dark: 0x52525B)
}

extension View {
    /// Space either side of a list's boxes in a pane. A list gets its side margins only where it
    /// touches the edge of the screen, so one that meets another pane would run right up to it.
    /// Keeping the list off every edge makes this the only margin.
    func paneMargins() -> some View {
        padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// The bar above a pane of the trip screen: what it is, and its button.
struct PaneBar<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            trailing
        }
        .padding(.leading)
        .padding(.trailing, 6)
        .frame(minHeight: PaneButton.size)
        .background(.bar)
    }
}

/// An icon button in a pane's bar.
struct PaneButton: View {
    static let size: CGFloat = 44

    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: Self.size, height: Self.size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .hoverEffect()
    }
}

/// Gives the calendar or the list the whole screen, or puts the two back side by side.
struct FullScreenButton: View {
    @Bindable var ui: TripUI
    let pane: TripUI.Pane

    var body: some View {
        let on = ui.full == pane
        PaneButton(symbol: on ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                   label: on ? "Show the calendar and the list" : "\(pane.name) full screen") {
            withAnimation(.snappy) { ui.toggleFull(pane) }
        }
    }
}
