import SwiftUI

/// How the trip screen lays itself out, from the space it has and the hinge.
///
/// The Duo's outer screen is a narrow portrait phone screen; opened, its inner screen is wide
/// (landscape), folding down the middle like a book, each half about the outer screen's shape.
///
/// - compact: a phone-sized screen (the Duo closed, any iPhone, a narrow window). Today,
///   the itinerary and a one-day calendar, one at a time.
/// - open: a big flat screen (the Duo opened flat, an iPad). The itinerary beside a
///   multi-day calendar you drag plans around on, with the plan inspector at the side.
/// - halfOpen: the Duo part-way open, held like a book or standing like a tent. Nothing
///   straddles the fold: the calendar on one page, the selected plan (or the day's list) on
///   the other. The pages are side by side, or stacked if the phone is turned sideways.
enum Posture: Equatable {
    case compact, open
    /// `sideBySide`: the fold runs top to bottom (the screen is wider than tall).
    case halfOpen(sideBySide: Bool)
}

struct PostureReader<Content: View>: View {
    @ViewBuilder var content: (Posture, CGSize) -> Content
    @State private var halfOpen = false

    var body: some View {
        GeometryReader { geo in
            content(posture(for: geo.size), geo.size)
        }
        .onHingeChange { _, new in
            withAnimation(.smooth) { halfOpen = new.hinge?.status == .partiallyOpen }
        }
    }

    private func posture(for size: CGSize) -> Posture {
        if size.width < 600 && size.height < 900 { return .compact }
        if size.width < 600 { return halfOpen ? .halfOpen(sideBySide: false) : .compact }
        if halfOpen { return .halfOpen(sideBySide: size.width > size.height) }
        return .open
    }
}
