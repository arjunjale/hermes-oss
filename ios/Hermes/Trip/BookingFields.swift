import SwiftUI
import HermesCore
import HermesSync

// The parts a hotel's form and a flight's form share.

/// Who a booking is for: tap a face to add or remove them.
struct TravelerPicker: View {
    let store: TripStore
    @Binding var travelers: Set<String>

    var body: some View {
        HStack(spacing: 10) {
            ForEach(store.state.members) { m in
                let on = travelers.contains(m.id)
                Button {
                    if on { travelers.remove(m.id) } else { travelers.insert(m.id) }
                } label: {
                    Avatar(member: m, size: 32).opacity(on ? 1 : 0.3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(m.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct CodeField: View {
    @Binding var code: String

    var body: some View {
        LabeledContent("Confirmation") {
            TextField("Code", text: $code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
        }
    }
}

struct CostField: View {
    @Binding var cost: String
    @Binding var currency: String

    var body: some View {
        LabeledContent("Cost") {
            HStack {
                TextField("Total", text: $cost).keyboardType(.decimalPad)
                Menu(currency) { ForEach(popularCurrencies, id: \.self) { c in Button(c) { currency = c } } }
                    .fixedSize()
            }
        }
    }

    static func text(_ b: Booking, currency: String) -> String {
        guard let c = b.costCents else { return "" }
        let cur = b.currency ?? currency
        return String(format: noMinor(cur) ? "%.0f" : "%.2f", fromStored(c, cur))
    }

    static func amount(_ cost: String) -> Double? { Double(cost.replacingOccurrences(of: ",", with: ".")) }
}

/// Fills a form in from a confirmation you've copied. It's read on the phone.
struct PasteConfirmation: View {
    /// Fills the form in, and says how it went.
    let fill: (String) -> (found: Bool, note: String)

    @State private var note: String?
    @State private var found = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Have a confirmation?")
                Group {
                    if let note {
                        Text("\(Image(systemName: found ? "checkmark.circle.fill" : "exclamationmark.circle.fill")) ").foregroundStyle(found ? .green : .red) + Text(note)
                    } else {
                        Text("Copy the email, then paste it here.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            PasteButton(payloadType: String.self) { strings in
                Task { @MainActor in
                    withAnimation { (found, note) = fill(strings.joined(separator: "\n")) }
                }
            }
            .tint(.underWhite)
            .buttonBorderShape(.capsule)
        }
    }
}

/// The + button: a plan, a hotel or a flight.
struct AddButton: View {
    let store: TripStore
    let ui: TripUI
    /// The day on screen, when there's one.
    var day: String?

    var body: some View {
        if store.can.editBookings {
            Menu {
                Button { ui.composer = ComposerSeed(day: day) } label: { Label("Plan", systemImage: "calendar.badge.plus") }
                Button { ui.stay = .new(night) } label: { Label("Hotel", systemImage: "bed.double") }
                Button { ui.flight = .new(day) } label: { Label("Flight", systemImage: "airplane") }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Add")
        } else {
            Button { ui.composer = ComposerSeed(day: day) } label: { Image(systemName: "plus") }
                .accessibilityLabel("New plan")
        }
    }

    /// The night on screen if it has no hotel, else the first that hasn't.
    private var night: String {
        let free = freeNights(store.state, viewer: store.memberId)
        if let day, free.contains(where: { $0.from <= day && day < $0.to }) { return day }
        return free.first?.from ?? day ?? store.state.trip.startDate
    }
}
