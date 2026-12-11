import SwiftUI

/// How tall the bottom pane stands.
enum PaneHeight {
    case medium, large
}

/// The bottom pane: full width, solid, and attached to the screen's sides and bottom
/// at every height, unlike the system sheet, which floats inset on glass at half height.
/// It covers only its own area, so the month above stays scrollable and tappable.
struct BottomPane<Content: View>: View {
    @Binding var height: PaneHeight
    let screenHeight: CGFloat
    let topInset: CGFloat
    let onClose: () -> Void
    /// Shared with the pane's sideways swipe, so one touch moves it only one way.
    let dragClock: PaneDragClock
    @ViewBuilder let content: Content

    @State private var dragY: CGFloat = 0

    static func mediumHeight(screen: CGFloat) -> CGFloat { (screen / 2).rounded() }

    private var medium: CGFloat { Self.mediumHeight(screen: screenHeight) }
    private var large: CGFloat { max(screenHeight - topInset - 8, medium) }
    private var restingHeight: CGFloat { height == .large ? large : medium }
    /// Follows the finger while the grabber is dragged; can't grow past large.
    private var shownHeight: CGFloat { min(max(restingHeight - dragY, 0), large) }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // The content's header is the handle: swipe it up for the full height, down for
            // half, or further down to close. No strip of its own.
            .environment(\.paneDrag, PaneDragActions(
                changed: {
                    dragY = $0
                    dragClock.lastMove = Date()
                },
                ended: {
                    dragClock.lastMove = Date()
                    settle(predictedTranslation: $0)
                },
                clock: dragClock
            ))
            // A small grabber drawn over the header's top edge, taking no room.
            .overlay(alignment: .top) {
                Capsule()
                    .fill(Color.faded(.label, by: 0.78))
                    .frame(width: 32, height: 4)
                    .padding(.top, 5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .frame(height: shownHeight, alignment: .top)
            .background(Color.paneBackground)
            .clipShape(shape)
            // The shadow sits outside the clip, so the pane's edge reads against a white month.
            .background(shape.fill(Color.paneBackground).shadow(color: .black.opacity(0.18), radius: 8, y: -1))
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14, style: .continuous)
    }

    /// Where a header drag lands: full height, half, or closed.
    private func settle(predictedTranslation: CGFloat) {
        let projected = restingHeight - predictedTranslation
        if projected < medium * 0.55 {
            // The pane's container animates the close, from where the finger left it.
            onClose()
            return
        }
        withAnimation(.snappy) {
            dragY = 0
            height = projected > (medium + large) / 2 ? .large : .medium
        }
    }
}
