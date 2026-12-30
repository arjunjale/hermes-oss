import SwiftUI
import UIKit
import HermesCore

// Holding and dragging on the calendar. One recognizer covers the whole board, so a drag can
// carry on while the calendar scrolls, or turns to another day, under your finger.

/// Something being drawn out, moved or resized on the calendar, snapped to where it would land.
struct BoardDrag: Equatable {
    enum Kind: Equatable {
        /// Marking time for a new plan, from the minute held.
        case create(from: Int)
        /// `grab`: how far below its start your finger took hold, in minutes.
        case move(grab: Int)
        case start, end
    }

    /// The plan being dragged; nil for time marked for a new one.
    var item: String?
    var kind: Kind
    var origin: TimeSlot
    var slot: TimeSlot
    /// Picked up by this touch, rather than already showing its handles.
    var fresh: Bool
    var from: CGPoint
    /// How far down the visible part of the calendar it started.
    var fromView: CGFloat
    var moved = false
}

/// Turns minutes into heights and back, for the hours the calendar shows.
struct BoardScale: Equatable {
    var open: Int
    var close: Int
    var hourHeight: CGFloat
    var compact: Bool

    var height: CGFloat { CGFloat(close - open) / 60 * hourHeight }
    var rules: SlotRules { SlotRules(open: open, close: close) }

    func y(_ minute: Int) -> CGFloat { CGFloat(minute - open) / 60 * hourHeight }
    func minute(at y: CGFloat) -> Int { open + Int((y / hourHeight * 60).rounded()) }
    func height(of duration: Int) -> CGFloat { max(compact ? 22 : 20, CGFloat(duration) / 60 * hourHeight - 2) }

    /// Where a plan sits in a column `width` wide.
    func rect(_ p: Placed, width: CGFloat) -> CGRect {
        let lane = width / CGFloat(max(1, p.lanes))
        return CGRect(x: CGFloat(p.lane) * lane + 1, y: y(p.item.startMin ?? open), width: max(20, lane - 3), height: height(of: p.item.durationMin))
    }

    /// Where a slot sits when it has the whole column.
    func rect(_ s: TimeSlot, width: CGFloat) -> CGRect {
        CGRect(x: 2, y: y(s.start), width: max(20, width - 4), height: height(of: s.duration))
    }
}

/// What the scroll view is doing. Kept out of SwiftUI's sight: it changes on every frame of a
/// scroll, and nothing is drawn from it.
final class BoardScroll {
    var y: CGFloat = 0
    var viewport: CGFloat = 0
    var content: CGFloat = 0
    /// How far a drag's scrolling at the top or bottom has got up to speed, 0 to 1.
    var push: Double = 0
    /// How long a drag has rested at the side of the calendar.
    var edge: TimeInterval = 0
    /// When the last hold ended: the tap that a long hold can also count as is ignored.
    var heldAt = Date.distantPast
}

/// How far the days are pushed sideways: by your finger, or on their way in. On its own, so
/// following your finger only moves the days and doesn't draw them again.
@Observable
final class BoardSlide {
    var x: CGFloat = 0
}

struct Slid: ViewModifier {
    let slide: BoardSlide
    func body(content: Content) -> some View { content.offset(x: slide.x) }
}

struct BoardHold: UIGestureRecognizerRepresentable {
    enum Response { case ignore, wait, now }
    /// A finger, on the board and in the part of it you can see.
    struct Touch { var board: CGPoint; var view: CGPoint }
    enum Event { case began(Touch), moved(Touch), tick(Touch, TimeInterval), ended, cancelled }

    /// Whether to take a touch that lands here: after a hold, or at once (something already
    /// picked up). Until it's taken the calendar scrolls as usual.
    let respond: (CGPoint) -> Response
    let on: (Event) -> Void

    static let viewport = "board-viewport"

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(self, converter) }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let r = UILongPressGestureRecognizer()
        r.minimumPressDuration = Coordinator.hold
        r.delegate = context.coordinator
        return r
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.parent = self
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let c = context.coordinator
        switch recognizer.state {
        case .began:
            on(.began(c.touch))
            c.startTicking()
        case .changed: on(.moved(c.touch))
        case .ended:
            c.stopTicking()
            on(.ended)
        case .cancelled, .failed:
            c.stopTicking()
            on(.cancelled)
        default: break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        static let hold: TimeInterval = 0.3

        var parent: BoardHold
        private let converter: CoordinateSpaceConverter
        private var link: CADisplayLink?

        init(_ parent: BoardHold, _ converter: CoordinateSpaceConverter) {
            self.parent = parent
            self.converter = converter
        }

        var touch: Touch {
            Touch(board: converter.localLocation, view: converter.location(in: .named(BoardHold.viewport)))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let press = g as? UILongPressGestureRecognizer else { return true }
            switch parent.respond(converter.convert(globalPoint: touch.location(in: nil))) {
            case .ignore: return false
            case .wait: press.minimumPressDuration = Self.hold
            case .now: press.minimumPressDuration = 0
            }
            return true
        }

        /// A still finger sends nothing, but the calendar may need to keep moving under it.
        func startTicking() {
            stopTicking()
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }

        func stopTicking() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ l: CADisplayLink) {
            parent.on(.tick(touch, l.targetTimestamp - l.timestamp))
        }
    }
}
