import SwiftUI

// Shared pieces for the custom-styled panes: the day list, event details, and the
// event editor. Flat rows on the pane's solid background, a fixed icon column on the
// left, and hairlines instead of grouped cards.

enum PaneMetrics {
    /// Side margin of every pane row.
    static let margin: CGFloat = 16
    /// Width of the icon column, so text in every row starts on the same line.
    static let iconWidth: CGFloat = 22
    /// Gap between the icon column and the row's content.
    static let iconGap: CGFloat = 12
    /// Where a row's text starts, for hairlines and captions that line up with it.
    static var textInset: CGFloat { margin + iconWidth + iconGap }
}

/// Dragging the pane by its header: the pane hands these to its content through the
/// environment, and the content marks its header with `.paneGrabArea()`.
struct PaneDragActions {
    var changed: (CGFloat) -> Void
    var ended: (CGFloat) -> Void
    /// When the pane last moved under a finger. A tap that lands as a drag ends, such as
    /// lifting off an event row after swiping the pane down, is ignored.
    var clock = PaneDragClock()

    var movedRecently: Bool { Date().timeIntervalSince(clock.lastMove) < 0.35 }
}

/// A plain box shared by every drag on the pane, so recording a move doesn't redraw
/// anything. It also locks each touch to one direction: the first 10pt of movement
/// decide down-and-up (resize or close) or sideways (back to the day), and every
/// gesture on the pane keeps to that for the rest of the touch.
final class PaneDragClock {
    var lastMove = Date.distantPast
    private(set) var axis: Axis?

    /// The touch's direction, deciding it once the finger has moved far enough.
    func axis(for translation: CGSize) -> Axis? {
        if let axis { return axis }
        guard hypot(translation.width, translation.height) >= 10 else { return nil }
        let decided: Axis = abs(translation.width) > abs(translation.height) ? .horizontal : .vertical
        axis = decided
        return decided
    }

    /// Called as a touch ends, so the next one decides afresh.
    func release() { axis = nil }
}

private struct PaneDragKey: EnvironmentKey {
    static let defaultValue: PaneDragActions? = nil
}

extension EnvironmentValues {
    var paneDrag: PaneDragActions? {
        get { self[PaneDragKey.self] }
        set { self[PaneDragKey.self] = newValue }
    }
}

private struct PaneGrabArea: ViewModifier {
    @Environment(\.paneDrag) private var drag
    /// Decided once per touch: whether it moves the pane up or down.
    @State private var movesPane: Bool?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .onChanged { value in
                        guard let drag else { return }
                        if movesPane == nil {
                            guard let axis = drag.clock.axis(for: value.translation) else { return }
                            movesPane = axis == .vertical
                        }
                        guard movesPane == true else { return }
                        drag.changed(value.translation.height)
                    }
                    .onEnded { value in
                        defer {
                            movesPane = nil
                            drag?.clock.release()
                        }
                        guard movesPane == true else { return }
                        drag?.ended(value.predictedEndTranslation.height)
                    }
            )
    }
}

extension View {
    /// Swiping this area up or down resizes or closes the pane it's in.
    func paneGrabArea() -> some View {
        modifier(PaneGrabArea())
    }
}

/// An icon in the left column, then the row's content.
struct PaneRow<Content: View>: View {
    let icon: String?
    var iconColor: Color = .dimmedText
    var alignment: VerticalAlignment = .firstTextBaseline
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: alignment, spacing: PaneMetrics.iconGap) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(iconColor)
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(width: PaneMetrics.iconWidth)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, PaneMetrics.margin)
    }
}

/// A hairline that starts where row text starts.
struct PaneHairline: View {
    var inset: CGFloat = PaneMetrics.textInset

    var body: some View {
        Rectangle()
            .fill(Color.gridLine)
            .frame(height: 1 / 3)
            .padding(.leading, inset)
    }
}

/// A small dimmed note under a row, lined up with the row's text.
struct PaneCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Color.dimmedText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, PaneMetrics.textInset)
            .padding(.trailing, PaneMetrics.margin)
    }
}

/// A trailing value with a small chevron, for rows that open another page or a menu.
struct PaneValue: View {
    let text: String
    var chevron = "chevron.right"

    var body: some View {
        HStack(spacing: 5) {
            Text(text)
                .foregroundStyle(Color.dimmedText)
                .lineLimit(1)
            Image(systemName: chevron)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.faded(.label, by: 0.65))
        }
    }
}

/// Text buttons with no fill or border: they dim while pressed.
struct PanePlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.45 : 1)
            .contentShape(Rectangle())
    }
}

/// Swiping down anywhere on a pane's scrolling content resizes or closes the pane, once
/// the content is scrolled to its top. A drag that starts while the content is scrolled
/// down, or that starts upward or sideways, just scrolls.
private struct PaneScrollSwipeDown: ViewModifier {
    @Environment(\.paneDrag) private var drag
    /// How far the content is scrolled from its top; negative while it's pulled past it.
    @State private var offset: CGFloat = 0
    /// Decided once per drag: whether this drag moves the pane.
    @State private var movesPane: Bool?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, new in
                offset = new
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { value in
                        if movesPane == nil {
                            guard let axis = drag?.clock.axis(for: value.translation) else { return }
                            movesPane = axis == .vertical && offset <= 1 && value.translation.height > 0
                        }
                        guard movesPane == true else { return }
                        drag?.changed(paneTravel(value.translation.height))
                    }
                    .onEnded { value in
                        defer {
                            movesPane = nil
                            drag?.clock.release()
                        }
                        guard movesPane == true else { return }
                        drag?.ended(paneTravel(value.predictedEndTranslation.height))
                    }
            )
    }

    /// The finger's travel less what the content's own bounce already shows, so the
    /// content under the finger moves with it, not twice as far.
    private func paneTravel(_ translation: CGFloat) -> CGFloat {
        max(translation + min(offset, 0), 0)
    }
}

extension View {
    /// Apply to a pane's ScrollView: swiping down from its top resizes or closes the pane.
    func paneScrollSwipeDown() -> some View {
        modifier(PaneScrollSwipeDown())
    }
}
