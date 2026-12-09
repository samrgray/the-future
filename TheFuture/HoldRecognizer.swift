import SwiftUI
import UIKit

/// A UIKit long-press recognizer for SwiftUI, like `PinchRecognizer`. It recognizes
/// alongside the scroll view's pan and the other gestures, and fails as soon as the
/// finger moves, so a scroll or a sideways swipe never turns into a hold.
struct HoldRecognizer: UIGestureRecognizerRepresentable {
    var duration: TimeInterval = 0.5
    /// Called once, when the hold is recognized, with the touch point in the view's own space.
    var onBegan: (CGPoint) -> Void
    /// Called when the finger lifts after a recognized hold.
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = duration
        recognizer.numberOfTouchesRequired = 1
        recognizer.allowableMovement = 10
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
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
