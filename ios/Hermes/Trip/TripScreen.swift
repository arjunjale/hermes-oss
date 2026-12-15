import SwiftUI
import HermesCore
import HermesSync

/// What you're looking at on a trip. Shared by every layout, so folding or unfolding the
/// phone keeps your place: the same day, the same selected plan.
@Observable
final class TripUI {
    enum Tab: Hashable { case today, itinerary, day }

    var selected: String?
    /// The day the calendar shows first (and the compact Day tab shows).
    var focusDay: String = ""
    /// Days the open calendar shows side by side.
    var span = 3
    var tab: Tab = .today
    var composer: ComposerSeed?
    var leg: LegTarget?
    /// The compact layout shows a selected plan as a sheet.
    var detailSheet = false
    var hourHeight: CGFloat = 56
    var unplannedOpen = true
    var askingAI = false
    /// Sharing and the trip's own settings, from the trip menu.
    var tripSheet: TripSheet?

    enum TripSheet: String, Identifiable {
        case sendCopy, shareLive, settings
        var id: String { rawValue }
    }

    func select(_ id: String?, sheet: Bool = false) {
        selected = id
        detailSheet = sheet && id != nil
    }
}

/// Where a new plan starts: a day and time from the board, or nothing (an idea).
struct ComposerSeed: Identifiable, Hashable {
    let id = UUID()
    var day: String?
    var startMin: Int?
    var durationMin: Int?
}

/// A connection between two plans, for the travel editor.
struct LegTarget: Identifiable, Hashable {
    var from: String
    var to: String
    var id: String { "\(from)>\(to)" }
}

struct TripScreen: View {
    let store: TripStore
    var onClose: (() -> Void)?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var model
    @State private var ui = TripUI()

    var body: some View {
        PostureReader { posture, size in
            Group {
                if !store.isLoaded {
                    loading
                } else {
                    switch posture {
                    case .compact:
                        CompactTripView(store: store, ui: ui, onClose: onClose)
                    case .open:
                        OpenTripView(store: store, ui: ui, width: size.width, onClose: onClose)
                    case .halfOpen(let sideBySide):
                        HalfOpenTripView(store: store, ui: ui, sideBySide: sideBySide, size: size, onClose: onClose)
                    }
                }
            }
            .animation(.smooth, value: posture)
        }
        .environment(\.timeFormat24, UserDefaults.standard.string(forKey: "timeFormat") == "24h")
        .sheet(item: $ui.composer) { seed in
            ComposerView(store: store, seed: seed) { id in
                ui.select(id)
            }
        }
        .sheet(item: $ui.leg) { target in
            LegEditor(store: store, target: target)
                .presentationDetents([.medium])
        }
        .sheet(item: $ui.tripSheet) { s in
            switch s {
            case .sendCopy: ShareCopySheet(state: store.state)
            case .settings: TripSettingsSheet(store: store)
            case .shareLive:
                PublishSheet(tripId: store.slug) { slug in
                    // The phone copy is gone: close it, and the list opens the live trip.
                    ui.tripSheet = nil
                    model.openRequest = .server(slug)
                }
            }
        }
        .overlay(alignment: .bottom) { ToastView(store: store) }
        .task {
            if ui.focusDay.isEmpty { ui.focusDay = initialDay }
            await store.start()
            if ui.focusDay.isEmpty || !store.state.trip.startDate.isEmpty && ui.focusDay < store.state.trip.startDate {
                ui.focusDay = initialDay
            }
        }
        .onChange(of: store.isLoaded) { if ui.focusDay.isEmpty { ui.focusDay = initialDay } }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await store.start() }
            case .background: store.stop()
            default: break
            }
        }
        .onDisappear { store.stop() }
    }

    /// Today if the trip is on, else its first day.
    private var initialDay: String {
        let t = store.state.trip
        guard !t.startDate.isEmpty else { return "" }
        let today = Fmt.now(in: t.tz).day
        return today >= t.startDate && today <= t.endDate ? today : t.startDate
    }

    private var loading: some View {
        VStack(spacing: 16) {
            ProgressView()
            if let toast = store.toast { Text(toast).foregroundStyle(.secondary) }
            Button("Close") { onClose?() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Environment

private struct TimeFormat24Key: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The person's clock preference (Account → Clock).
    var timeFormat24: Bool {
        get { self[TimeFormat24Key.self] }
        set { self[TimeFormat24Key.self] = newValue }
    }
}

// MARK: - Shared chrome

/// The trip's title, dates and who's here, for toolbars.
struct TripTitle: View {
    let store: TripStore

    var body: some View {
        VStack(spacing: 1) {
            Text(store.state.trip.name).font(.headline).lineLimit(1)
            HStack(spacing: 6) {
                ConnectionDot(store: store)
                Text(Fmt.range(store.state.trip.startDate, store.state.trip.endDate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ConnectionDot: View {
    let store: TripStore

    var body: some View {
        switch (store.mode, store.conn) {
        case (.demo, _):
            Text("Demo").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        case (.local, _):
            Image(systemName: "iphone")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityLabel("On this phone")
        case (_, .live):
            Circle().fill(.green).frame(width: 6, height: 6).accessibilityLabel("Live")
        case (_, .connecting):
            Circle().fill(.orange).frame(width: 6, height: 6).accessibilityLabel("Connecting")
        case (_, .offline):
            Label(store.pendingCount > 0 ? "Offline · \(store.pendingCount) to send" : "Offline", systemImage: "wifi.slash")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
        }
    }
}

/// Who's on the trip; people with the trip open right now are ringed.
struct OnlineAvatars: View {
    let store: TripStore

    var body: some View {
        HStack(spacing: -6) {
            ForEach(store.state.members) { m in
                Avatar(member: m, size: 24, ringed: true)
                    .opacity(store.online.contains(m.id) || m.id == store.memberId ? 1 : 0.45)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(store.online.count) here now")
    }
}

/// Undo, redo, and the less common trip actions.
struct TripMenu: View {
    let store: TripStore
    @Bindable var ui: TripUI

    var body: some View {
        Menu {
            Button { store.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!store.canUndo)
            Button { store.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .disabled(!store.canRedo)
            if store.can.askAI && store.mode == .server {
                Divider()
                Button { Task { await askAIForDay(store: store, ui: ui, day: ui.focusDay) } } label: {
                    Label("Ask AI for travel times on \(Fmt.shortDate(ui.focusDay))", systemImage: "sparkles")
                }
            }
            Divider()
            if store.mode == .local {
                Button { ui.tripSheet = .settings } label: { Label("Trip and people", systemImage: "person.2") }
            }
            Button { ui.tripSheet = .sendCopy } label: { Label("Send a copy…", systemImage: "square.and.arrow.up") }
            if store.mode == .local {
                Button { ui.tripSheet = .shareLive } label: { Label("Share live…", systemImage: "person.2.wave.2") }
            }
            if store.mode == .server {
                Button { Task { await store.reload() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
    }
}

struct ToastView: View {
    let store: TripStore

    var body: some View {
        if let toast = store.toast {
            Text(toast)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { store.show(nil) }
        }
    }
}
