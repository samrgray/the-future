import SwiftUI

/// The month's latest scroll offset, and whether a finger is on it. A reference type,
/// so updating it while scrolling doesn't redraw the month.
final class ScrollOffset {
    var y: CGFloat = 0
    var touching = false
}

/// Snaps the month so a week row's top edge lands at the top. Flicks travel nearly as
/// far as a plain scroll view's, with a slight pull back so they don't slide a week past.
/// (Build 139 kept only a quarter of the travel, which felt far too abrupt.)
/// Rows aren't all the same height (a week holding a 1st has the month's label gap on
/// top), so the snap points come from the laid-out rows, not from a fixed row height.
struct WeekSnapBehavior: ScrollTargetBehavior {
    let offset: ScrollOffset
    let rowFrames: RowFrames
    let weeks: [Date]
    let rowHeight: CGFloat
    let monthGap: CGFloat

    /// How much of the system's projected travel a flick keeps, up to `softTravel`.
    private static let shortFactor: CGFloat = 0.85
    /// Projected travel past this keeps more, so a hard fling still covers months.
    private static let softTravel: CGFloat = 1500
    private static let longFactor: CGFloat = 1.0
    /// A row only counts as reached once the damped travel gets this far into it.
    private static let reachShare: CGFloat = 0.6

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let start = offset.y
        // The proposed target is where momentum would stop. (context.originalTarget is where
        // the gesture began, not where it would end: reading that was what pulled builds
        // 139 and 149 back a week and killed long flicks.)
        let projectedY = target.rect.minY
        let travel = projectedY - start
        let tops = rowTops(from: start)
        guard tops.count > 1, let first = tops.first, let last = tops.last else { return }

        // Leave programmatic scrolls (today, fit month, lifting a day above the pane) alone:
        // they pick their own spot, which needn't be a row edge.
        let isFling = abs(context.velocity.dy) > 0.0001
        guard isFling || offset.touching else { return }

        // A gentle release: settle on whichever row edge is closest.
        if abs(travel) < rowHeight * 0.25 {
            if let nearest = nearest(to: projectedY, in: tops) { target.rect.origin.y = nearest }
            return
        }

        let direction: CGFloat = travel > 0 ? 1 : -1
        let distance = abs(travel)
        let damped = min(distance, Self.softTravel) * Self.shortFactor
            + max(distance - Self.softTravel, 0) * Self.longFactor
        let goal = start + direction * damped

        // Always move at least to the next row edge in the flick's direction.
        let ahead = tops.filter { direction > 0 ? $0 > start + 1 : $0 < start - 1 }
        guard let next = direction > 0 ? ahead.min() : ahead.max() else { return }

        // The farthest row edge the damped travel has reached most of the way into.
        var landing = next
        var previous = next
        for top in direction > 0 ? ahead.sorted() : ahead.sorted(by: >) where top != next {
            let rowSpan = abs(top - previous)
            let reachedInto = direction * (goal - previous)
            guard reachedInto >= rowSpan * Self.reachShare else { break }
            landing = top
            previous = top
        }
        target.rect.origin.y = min(max(landing, first), last)
    }

    private func nearest(to y: CGFloat, in tops: [CGFloat]) -> CGFloat? {
        tops.min { abs($0 - y) < abs($1 - y) }
    }

    /// Row top edges, in the scroll view's content coordinates, for the rows near the
    /// current offset. Laid-out rows give their real heights; rows further away are
    /// estimated from the row height and the month gap.
    private func rowTops(from start: CGFloat, span: Int = 120) -> [CGFloat] {
        let frames = rowFrames.byWeek
        guard !frames.isEmpty else { return [] }
        // Anchor on the laid-out row closest to the viewport's top edge.
        guard let anchor = frames.min(by: { abs($0.value.minY) < abs($1.value.minY) }),
              let anchorIndex = weeks.firstIndex(of: anchor.key) else { return [] }
        let anchorTop = start + anchor.value.minY

        var tops = [anchorTop]
        var y = anchorTop
        for i in anchorIndex..<min(anchorIndex + span, weeks.count - 1) {
            y += height(of: weeks[i])
            tops.append(y)
        }
        y = anchorTop
        for i in stride(from: anchorIndex - 1, through: max(anchorIndex - span, 0), by: -1) {
            y -= height(of: weeks[i])
            tops.insert(y, at: 0)
        }
        return tops
    }

    private func height(of week: Date) -> CGFloat {
        if let frame = rowFrames.byWeek[week] { return frame.height }
        let cal = Calendar.current
        // The week holds a 1st when its last day is within the first week of a month.
        let lastDay = cal.date(byAdding: .day, value: 6, to: week) ?? week
        let holdsFirst = cal.component(.day, from: lastDay) <= 7
        return rowHeight + (holdsFirst ? monthGap : 0)
    }
}
