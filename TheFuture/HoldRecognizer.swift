import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A UIKit long-press recognizer for SwiftUI, like `PinchRecognizer`. It recognizes
/// alongside the scroll view's pan and the other gestures, and fails as soon as the
/// finger moves, so a scroll or a sideways swipe never turns into a hold. It also fails
/// once a second finger is down anywhere, even on another view, so a pinch isn't a hold.
struct HoldRecognizer: UIGestureRecognizerRepresentable {
    var duration: TimeInterval = 0.5
    /// Called once, when the hold is recognized, with the touch point in the view's own space.
    var onBegan: (CGPoint) -> Void
    /// Called when the finger lifts after a recognized hold.
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> SingleTouchLongPress {
        let recognizer = SingleTouchLongPress()
        recognizer.minimumPressDuration = duration
        recognizer.numberOfTouchesRequired = 1
        recognizer.allowableMovement = 10
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: SingleTouchLongPress, context: Context) {
        switch recognizer.state {
        case .began:
            onBegan(context.converter.localLocation)
        case .ended, .cancelled:
            onEnded()
        default:
            break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// A long press that gives up while more than one finger is on the screen. Each week row
/// has its own recognizer, so a pinch with a finger on each of two rows would otherwise
/// look like a one-finger hold to both of them. The event's `allTouches` covers the whole
/// window, so it sees the other finger.
final class SingleTouchLongPress: UILongPressGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        failIfMultiTouch(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        failIfMultiTouch(event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        failIfMultiTouch(event)
        super.touchesEnded(touches, with: event)
    }

    private func failIfMultiTouch(_ event: UIEvent) {
        guard state == .possible else { return }
        let down = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0
        if down > 1 { state = .failed }
    }
}
