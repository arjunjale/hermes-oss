import SwiftUI
import HermesCore

/// The replay's controls: where it is, a timeline to drag through, how fast, and which years.
///
/// The time changes on every frame, so only the small views that show it read it. The menus would close if they were redrawn.
struct ReplayBar: View {
    let replay: Replay
    /// Room for the numbers beside the flight.
    let wide: Bool
    let close: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: wide ? 6 : 8) {
            HStack(alignment: .top, spacing: 12) {
                ReplayFlight(replay: replay)
                Spacer(minLength: 0)
                if wide { ReplayNumbers(replay: replay).frame(maxWidth: 300) }
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.16), in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .accessibilityLabel("Stop playing")
                .padding(.trailing, -7)
                .padding(.top, -7)
            }
            if !wide { ReplayNumbers(replay: replay) }
            ReplayTimeline(replay: replay)
            HStack(spacing: 8) {
                ReplaySpeed(replay: replay).frame(maxWidth: .infinity, alignment: .leading)
                ReplayButtons(replay: replay)
                ReplayYears(replay: replay).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .environment(\.colorScheme, .dark)
        // It can play for minutes without being touched.
        .onChange(of: replay.running, initial: true) { model.playing = replay.running }
        .onDisappear { model.playing = false }
    }
}

private struct ReplayFlight: View {
    let replay: Replay

    var body: some View {
        let f = replay.flight
        VStack(alignment: .leading, spacing: 1) {
            Text("\(f.from) → \(f.to)").font(.title3.bold().monospaced())
            Text(Fmt.monthYear(f.date)).font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

private struct ReplayNumbers: View {
    let replay: Replay
    @AppStorage(Dist.key) private var unit = Dist.standard

    var body: some View {
        let m = replay.line.at(replay.time), airports = replay.line.airports(at: m).count
        HStack {
            number(m.index + 1, m.index == 0 ? "flight" : "flights")
            number(airports, airports == 1 ? "airport" : "airports")
            number(Int(unit.from(km: replay.line.km(at: m))), unit.long)
        }
    }

    private func number(_ n: Int, _ what: String) -> some View {
        VStack(spacing: 0) {
            Text(n.formatted()).font(.title3.weight(.semibold).monospacedDigit())
            Text(what).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Drag anywhere along it. Each year is its own stretch, as long as its flights take.
private struct ReplayTimeline: View {
    let replay: Replay
    @GestureState private var held = false

    var body: some View {
        let line = replay.line, at = replay.time / line.total
        Canvas { g, size in
            let w = size.width - Self.inset * 2, tall: CGFloat = held ? 9 : 5, y: CGFloat = 13
            func x(_ t: Double) -> CGFloat { Self.inset + w * t / line.total }
            var free: CGFloat = -100
            for (i, c) in line.chapters.enumerated() {
                let from = x(c.from) + (i == 0 ? 0 : 1), to = max(from + 1, x(c.to) - (i == line.chapters.count - 1 ? 0 : 1))
                let box = CGRect(x: from, y: y - tall / 2, width: to - from, height: tall)
                var part = g
                part.clip(to: Path(roundedRect: box, cornerRadius: min(tall, box.width) / 2))
                part.fill(Path(box), with: .color(.white.opacity(0.28)))
                part.fill(Path(CGRect(x: from, y: box.minY, width: max(0, x(replay.time) - from), height: tall)), with: .color(.white))
                // The years that fit.
                let year = g.resolve(Text(String(c.year)).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.65))), wide = year.measure(in: size).width
                if from > free, from + wide <= size.width {
                    g.draw(year, at: CGPoint(x: from, y: y + 9), anchor: .topLeading)
                    free = from + wide + 8
                }
            }
            let r: CGFloat = held ? 11 : 7.5
            g.fill(Path(ellipseIn: CGRect(x: Self.inset + w * at - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white))
        }
        .overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle().inset(by: -8))
                    .gesture(DragGesture(minimumDistance: 0)
                        .updating($held) { _, h, _ in h = true }
                        .onChanged { replay.go(to: ($0.location.x - Self.inset) / max(1, geo.size.width - Self.inset * 2) * replay.line.total) })
            }
        }
        .frame(height: 36)
        .animation(.snappy(duration: 0.2), value: held)
        .onChange(of: held) { replay.scrubbing = held }
        .sensoryFeedback(.selection, trigger: replay.index) { _, _ in replay.scrubbing }
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue("Flight \(replay.index + 1) of \(replay.line.flights.count)")
        .accessibilityAdjustableAction { $0 == .increment ? replay.next() : replay.previous() }
    }

    private static let inset: CGFloat = 8
}

private struct ReplayButtons: View {
    let replay: Replay

    var body: some View {
        HStack(spacing: 6) {
            button("backward.end.fill", "Flight before", size: 17) { replay.previous() }
            button(replay.done ? "arrow.counterclockwise" : replay.paused ? "play.fill" : "pause.fill",
                   replay.done ? "Play again" : replay.paused ? "Play" : "Pause", size: 21) {
                if replay.done { replay.paused = false; replay.go(to: 0) } else { replay.paused.toggle() }
            }
            button("forward.end.fill", "Next flight", size: 17) { replay.next() }
                .disabled(replay.done)
                .opacity(replay.done ? 0.35 : 1)
        }
    }

    private func button(_ symbol: String, _ label: String, size: CGFloat, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 48, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

private struct ReplaySpeed: View {
    let replay: Replay
    @AppStorage("replaySpeed") private var speed = 1.0

    var body: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { speed }, set: { speed = $0; replay.speed = $0 })) {
                ForEach(Replay.speeds, id: \.self) { Text(name($0)).tag($0) }
            }
        } label: { ReplayChip(text: name(speed)) }
            .accessibilityLabel("Speed, \(name(speed))")
    }

    private func name(_ s: Double) -> String { "\(s.formatted())×" }
}

/// All of them, or as many as you like.
private struct ReplayYears: View {
    let replay: Replay

    var body: some View {
        let all = replay.log.years()
        if all.count > 1 {
            Menu {
                Toggle("All years", isOn: Binding(get: { replay.years.isEmpty }, set: { _ in replay.pick(nil) }))
                Divider()
                ForEach(all, id: \.self) { y in
                    Toggle(String(y), isOn: Binding(get: { replay.years.contains(y) }, set: { _ in replay.pick(y) }))
                }
            } label: { ReplayChip(text: name, more: true) }
                // So several can be picked in one go.
                .menuActionDismissBehavior(.disabled)
                .accessibilityLabel("Years, \(name)")
        }
    }

    private var name: String {
        switch replay.years.count {
        case 0: "All years"
        case 1, 2: replay.years.sorted().map(String.init).joined(separator: ", ")
        default: "\(replay.years.count) years"
        }
    }
}

private struct ReplayChip: View {
    let text: String
    var more = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.subheadline.weight(.semibold).monospacedDigit())
            if more { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background(.white.opacity(0.16), in: .capsule)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
