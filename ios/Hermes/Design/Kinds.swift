import SwiftUI
import HermesCore

// The design system (docs/DECISIONS.md D7): the chrome stays quiet and native; color is
// reserved for plans. Each category has a label, an SF Symbol and a color. The colors are
// the web app's oklch tokens converted to sRGB, light and dark.

extension Kind {
    var label: String {
        switch self {
        case .sights: "Sights"
        case .culture: "Culture"
        case .nature: "Outdoors"
        case .food: "Food"
        case .nightlife: "Nightlife"
        case .shopping: "Shopping"
        case .transit: "Transit"
        case .stay: "Stay"
        case .note: "Note"
        }
    }

    var symbol: String {
        switch self {
        case .sights: "camera.fill"
        case .culture: "building.columns.fill"
        case .nature: "tree.fill"
        case .food: "fork.knife"
        case .nightlife: "wineglass.fill"
        case .shopping: "bag.fill"
        case .transit: "tram.fill"
        case .stay: "bed.double.fill"
        case .note: "note.text"
        }
    }

    var color: Color {
        switch self {
        case .sights: .dynamic(light: 0x2279DC, dark: 0x2D74CA)
        case .culture: .dynamic(light: 0x7652CB, dark: 0x7254BE)
        case .nature: .dynamic(light: 0x249057, dark: 0x21834F)
        case .food: .dynamic(light: 0xDC631E, dark: 0xC65D26)
        case .nightlife: .dynamic(light: 0xCE3871, dark: 0xBF3D6D)
        case .shopping: .dynamic(light: 0x008C99, dark: 0x00828D)
        case .transit: .dynamic(light: 0x303339, dark: 0x3F4249)
        case .stay: .dynamic(light: 0x766653, dark: 0x665849)
        case .note: .dynamic(light: 0xA1A1AA, dark: 0x52525B)
        }
    }

    /// Experiences first, logistics last (the order of the web's category picker).
    static let ordered: [Kind] = [.sights, .culture, .nature, .food, .nightlife, .shopping, .transit, .stay, .note]
}

extension BookingType {
    var label: String {
        switch self {
        case .flight: "Flight"
        case .hotel: "Hotel"
        case .train: "Train"
        case .car: "Car"
        case .ticket: "Ticket"
        case .restaurant: "Restaurant"
        }
    }

    var symbol: String {
        switch self {
        case .flight: "airplane"
        case .hotel: "bed.double.fill"
        case .train: "tram.fill"
        case .car: "car.fill"
        case .ticket: "ticket.fill"
        case .restaurant: "fork.knife"
        }
    }
}

extension LegMode {
    /// Capitalized, for pickers ("Metro/bus"); `label` (HermesCore) is lowercase.
    var title: String {
        switch self {
        case .walk: "Walk"
        case .transit: "Metro/bus"
        case .train: "Train"
        case .drive: "Drive"
        case .taxi: "Taxi"
        case .flight: "Flight"
        }
    }

    var symbol: String {
        switch self {
        case .walk: "figure.walk"
        case .transit: "bus.fill"
        case .train: "tram.fill"
        case .drive: "car.fill"
        case .taxi: "car.side.fill"
        case .flight: "airplane"
        }
    }
}

/// The icon for a plan: its booking's type if it has one, else its category's.
func symbolFor(_ item: Item, booking: Booking?) -> String {
    if let booking, item.kind == .transit || item.kind == .stay { return booking.type.symbol }
    return item.kind.symbol
}

extension Color {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        let light = UIColor(hex: light), dark = UIColor(hex: dark)
        // @Sendable: SwiftUI also asks for colors off the main thread (as the app leaves the screen).
        return Color(uiColor: UIColor { @Sendable in $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// "#3b6cf6" (member colors come from the server like this).
    init(hexString: String) {
        let s = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        self.init(uiColor: UIColor(hex: UInt32(s, radix: 16) ?? 0x888888))
    }

    static let warning = Color.red
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// A member's initial in their color.
struct Avatar: View {
    let member: Member
    var size: CGFloat = 24
    var ringed = false

    var body: some View {
        Text(String(member.name.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(hexString: member.color), in: Circle())
            .overlay { if ringed { Circle().strokeBorder(.background, lineWidth: 2) } }
            .accessibilityLabel(member.name)
    }
}

struct AvatarStack: View {
    let members: [Member]
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(members) { Avatar(member: $0, size: size, ringed: true) }
        }
    }
}

/// A small icon in a category's color, as used in lists.
struct KindBadge: View {
    let kind: Kind
    var symbol: String?
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol ?? kind.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(kind == .note ? Color.secondary : .white)
            .frame(width: size, height: size)
            .background {
                if kind == .note {
                    RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        .foregroundStyle(.secondary)
                } else {
                    RoundedRectangle(cornerRadius: size * 0.28).fill(kind.color)
                }
            }
    }
}
