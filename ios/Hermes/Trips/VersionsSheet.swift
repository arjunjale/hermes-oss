import SwiftUI
import HermesCore
import HermesSync

/// The same trip is on this phone and on the server, and they don't match: which one is up to
/// date? The other is updated to it, and one trip is left.
struct VersionsSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("timeFormat") private var timeFormat = "12h"
    @State private var choice: Side?
    @State private var showAll = false
    @State private var busy = false
    @State private var error: String?

    private enum Side { case phone, server }

    private var host: String { model.server?.host ?? "the server" }

    var body: some View {
        NavigationStack {
            Group {
                if let v = model.twoVersions.first(where: { $0.id == id }) {
                    form(v)
                } else {
                    Color.clear.onAppear { if !busy { dismiss() } } // settled some other way
                }
            }
            .navigationTitle("Two versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("Use it") { use() }.disabled(choice == nil) }
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func form(_ v: TwoVersions) -> some View {
        let c = v.comparison
        return Form {
            Section {
                option(.phone, "The one on this phone", "iphone", detail: "Changed \(v.saved.modified.formatted(date: .abbreviated, time: .shortened)) · \(count(v.saved.state))")
                    .disabled(!c.canSend)
                    .opacity(c.canSend ? 1 : 0.45)
                option(.server, "The one on \(host)", "person.2.wave.2", detail: count(v.server.state))
            } header: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(c.canSend ? "Which one is up to date?" : "Keep just one?").font(.title2.bold())
                    Text(intro(v)).font(.subheadline)
                }
                .foregroundStyle(.primary)
                .textCase(nil)
                .padding(.bottom, 8)
            } footer: {
                if let error { Text(error).foregroundStyle(.red) } else { Text(outcome(v)) }
            }
            Section("What's different") {
                ForEach(showAll ? c.differences : Array(c.differences.prefix(6))) { d in row(d, v) }
                if !showAll, c.differences.count > 6 {
                    Button("Show all \(c.differences.count)") { showAll = true }
                }
                ForEach(c.peopleOnlyHere, id: \.self) { name in
                    line(name, "Only in this phone's copy. People join \(host) by invitation.", "person")
                }
            }
            Section {
                Button("They're different trips, keep both") {
                    model.keepBoth(v)
                    dismiss()
                }
            }
        }
        .disabled(busy)
        .onAppear { if !c.canSend { choice = .server } }
    }

    private func option(_ side: Side, _ title: String, _ symbol: String, detail: String) -> some View {
        Button { choice = side; error = nil } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 26).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: choice == side ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(choice == side ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice == side ? .isSelected : [])
    }

    private func count(_ s: TripState) -> String {
        let plans = s.items.values.count(where: \.isScheduled), ideas = s.items.count - plans
        return "\(plans) \(plans == 1 ? "plan" : "plans")" + (ideas == 0 ? "" : ", \(ideas) \(ideas == 1 ? "idea" : "ideas")")
    }

    private func intro(_ v: TwoVersions) -> String {
        let c = v.comparison, name = v.saved.state.trip.name
        if c.canSend { return "\(name) is on this phone and on \(host), and they don't match. Both become the one you pick, and you keep one trip." }
        if c.differences.allSatisfy(\.onlyCodes), c.peopleOnlyHere.isEmpty {
            return "\(name) is on this phone and on \(host). The plans match, but this phone has codes for other people's bookings, and \(host) only shows those to them."
        }
        return "\(name) is on this phone and on \(host), and they don't match. "
            + (v.server.me.can.edit ? "What's different isn't yours to change on \(host)" : "You can only view the one on \(host)")
            + ", so this phone's can't replace it."
    }

    /// What picking it does, before you do.
    private func outcome(_ v: TwoVersions) -> String {
        let c = v.comparison
        switch choice {
        case nil:
            return ""
        case .server:
            return "This phone's copy goes, with anything that's only in it."
        case .phone:
            let blocked = Set(c.blocked.map(\.id))
            let will = c.differences.filter { !blocked.contains($0.id) }
            func n(_ side: CopyComparison.Difference.Side, _ verb: String) -> String? {
                let k = will.count { $0.side == side }
                return k == 0 ? nil : "\(verb) \(k)"
            }
            let bits = [n(.phoneOnly, "adds"), n(.both, "changes"), n(.serverOnly, "removes")].compactMap { $0 }
            var out = bits.isEmpty ? "Nothing changes on \(host)."
                : "Changes the trip for everyone on \(host): \(ListFormatter.localizedString(byJoining: bits)). Undo in the trip's menu takes it back until you close Hermes."
            let stays = c.blocked.filter { !$0.onlyCodes }.map(\.title)
            if !stays.isEmpty {
                let names = stays.count > 3 ? stays.prefix(3) + ["\(stays.count - 3) more"] : stays[...]
                out += " What isn't yours to change there stays: \(ListFormatter.localizedString(byJoining: Array(names)))."
            }
            if c.differences.contains(where: \.hiddenCodes) { out += " Codes for other people's bookings go with this phone's copy." }
            return out
        }
    }

    // MARK: Differences

    @ViewBuilder private func row(_ d: CopyComparison.Difference, _ v: TwoVersions) -> some View {
        switch d.side {
        case .phoneOnly:
            line(d.title, ["Only on this phone", d.phone.map { when($0) }].compactMap { $0 }.joined(separator: " · "), "iphone")
        case .serverOnly:
            let by = d.server.flatMap { v.server.state.member($0.createdBy) }?.name
            line(d.title, ["Only on \(host)", d.server.map { when($0) }, by.map { "added by \($0)" }].compactMap { $0 }.joined(separator: " · "), "person.2.wave.2")
        case .both:
            let longer = d.phone?.durationMin != d.server?.durationMin
            let moved = d.moved ? "This phone: \(when(d.phone!, length: longer))\n\(host): \(when(d.server!, length: longer))" : nil
            let fields = d.fields.isEmpty ? nil : "Different \(ListFormatter.localizedString(byJoining: d.fields))"
            let codes = d.hiddenCodes ? "This phone has its codes; \(host) hides them from you" : nil
            line(d.title, [moved, fields, codes].compactMap { $0 }.joined(separator: "\n"), d.onlyCodes ? "lock" : "arrow.left.arrow.right")
        }
    }

    private func line(_ title: String, _ detail: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).font(.footnote).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func when(_ i: Item, length: Bool = false) -> String {
        guard let day = i.day, let start = i.startMin else { return "no day yet" }
        return "\(Fmt.day(day)), \(Fmt.time(start, twelveHour: timeFormat != "24h"))" + (length ? " for \(Fmt.duration(i.durationMin))" : "")
    }

    // MARK: Settling it

    private func use() {
        guard let choice, let v = model.twoVersions.first(where: { $0.id == id }) else { return }
        busy = true
        error = nil
        Task {
            do {
                if choice == .phone { try await model.keepPhones(v) } else { try await model.keepServers(v) }
                dismiss()
            } catch {
                if error is CopiesChanged { self.choice = nil } // what it would do is another thing now
                self.error = error.localizedDescription
            }
            busy = false
            if !model.twoVersions.contains(where: { $0.id == id }) { dismiss() }
        }
    }
}
