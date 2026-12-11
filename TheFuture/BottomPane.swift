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
    @ViewBuilder let content: Content

    @State private var dragY: CGFloat = 0

    static func mediumHeight(screen: CGFloat) -> CGFloat { (screen / 2).rounded() }

    private var medium: CGFloat { Self.mediumHeight(screen: screenHeight) }
    private var large: CGFloat { max(screenHeight - topInset - 8, medium) }
    private var restingHeight: CGFloat { height == .large ? large : medium }
    /// Follows the finger while the grabber is dragged; can't grow past large.
    private var shownHeight: CGFloat { min(max(restingHeight - dragY, 0), large) }

    var body: some View {
        VStack(spacing: 0) {
            grabber
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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

    /// Drag the grabber strip up for the full height, down for half, or further down to close.
    private var grabber: some View {
        Capsule()
            .fill(Color.faded(.label, by: 0.7))
            .frame(width: 36, height: 5)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
            // A tall strip, so it's easy to catch with a thumb and swipe down.
            .frame(height: 36, alignment: .top)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { dragY = $0.translation.height }
                    .onEnded { value in
                        let projected = restingHeight - value.predictedEndTranslation.height
                        withAnimation(.snappy) {
                            dragY = 0
                            if projected < medium * 0.55 {
                                onClose()
                            } else {
                                height = projected > (medium + large) / 2 ? .large : .medium
                            }
                        }
                    }
            )
            .accessibilityLabel("Pane size")
            .accessibilityHint("Drag up to expand, down to close")
    }
}
