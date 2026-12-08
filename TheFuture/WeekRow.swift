import SwiftUI

enum RowMetrics {
    static let header: CGFloat = 22
    static let laneHeight: CGFloat = 15
    static let laneGap: CGFloat = 2
    static let minRowHeight: CGFloat = 48
    static let maxRowHeight: CGFloat = 640
}

/// Places a week's events into horizontal lanes. Multi-day events become bars
/// across their days; anything that doesn't fit becomes a "+N more" per day.
struct WeekLayout {
    struct Segment: Identifiable {
        let event: CalendarEvent
        let startCol: Int
        let endCol: Int
        let isBar: Bool
        var lane = 0

        var id: String { event.id }
        var span: Int { endCol - startCol + 1 }
        var columns: ClosedRange<Int> { startCol...endCol }
    }

    struct Overflow: Identifiable {
        let col: Int
        let lane: Int
        let count: Int
        var id: Int { col }
    }

    let visible: [Segment]
    let overflow: [Overflow]

    init(events: [CalendarEvent], weekStart: Date, height: CGFloat, calendar cal: Calendar) {
        var segments = events.map { e in
            let s = min(6, max(0, cal.dayCount(from: weekStart, to: e.start)))
            let end = min(6, max(s, cal.dayCount(from: weekStart, to: e.lastMoment)))
            return Segment(event: e, startCol: s, endCol: end, isBar: e.isAllDay || e.spansMultipleDays(in: cal))
        }

        segments.sort { a, b in
            if a.startCol != b.startCol { return a.startCol < b.startCol }
            if a.isBar != b.isBar { return a.isBar }
            if a.span != b.span { return a.span > b.span }
            if a.event.start != b.event.start { return a.event.start < b.event.start }
            return a.event.title < b.event.title
        }

        // Greedy lane assignment.
        var occupied: [[Bool]] = []
        for i in segments.indices {
            let cols = segments[i].columns
            var lane = 0
            while lane < occupied.count, cols.contains(where: { occupied[lane][$0] }) { lane += 1 }
            if lane == occupied.count { occupied.append(Array(repeating: false, count: 7)) }
            for c in cols { occupied[lane][c] = true }
            segments[i].lane = lane
        }

        let available = height - RowMetrics.header - 2
        let maxLanes = max(1, Int((available + RowMetrics.laneGap) / (RowMetrics.laneHeight + RowMetrics.laneGap)))

        var perDay = [Int](repeating: 0, count: 7)
        for s in segments { for c in s.columns { perDay[c] += 1 } }
        let overflowing = Set((0..<7).filter { perDay[$0] > maxLanes })

        // In overflowing days the last lane is given to the "+N more" label.
        let shown = segments.filter { s in
            if s.lane >= maxLanes { return false }
            if s.lane == maxLanes - 1 { return !s.columns.contains(where: overflowing.contains) }
            return true
        }

        var shownPerDay = [Int](repeating: 0, count: 7)
        for s in shown { for c in s.columns { shownPerDay[c] += 1 } }

        visible = shown
        overflow = overflowing.sorted().map {
            Overflow(col: $0, lane: maxLanes - 1, count: perDay[$0] - shownPerDay[$0])
        }
    }
}

struct WeekRow: View {
    let weekStart: Date
    let events: [CalendarEvent]
    let height: CGFloat
    let colors: (CalendarEvent) -> (background: Color, foreground: Color)
    let onSelect: (CalendarEvent) -> Void
    let onShowDay: (Date) -> Void

    private let cal = Calendar.current

    var body: some View {
        GeometryReader { geo in
            let colWidth = geo.size.width / 7
            let layout = WeekLayout(events: events, weekStart: weekStart, height: height, calendar: cal)

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        dayBackground(i)
                            .frame(width: colWidth)
                            .contentShape(Rectangle())
                            .onTapGesture { onShowDay(day(i)) }
                    }
                }

                Path { p in
                    p.move(to: .zero)
                    p.addLine(to: CGPoint(x: geo.size.width, y: 0))
                    for i in 1..<7 {
                        let x = (CGFloat(i) * colWidth).rounded()
                        p.move(to: CGPoint(x: x, y: 0))
                        p.addLine(to: CGPoint(x: x, y: height))
                    }
                }
                .stroke(Color.gridLine, lineWidth: 0.5)
                .allowsHitTesting(false)

                ForEach(0..<7, id: \.self) { i in
                    dayLabel(i)
                        .frame(width: colWidth, height: RowMetrics.header)
                        .offset(x: CGFloat(i) * colWidth)
                        .allowsHitTesting(false)
                }

                ForEach(layout.visible) { segment in
                    chip(segment)
                        .frame(width: CGFloat(segment.span) * colWidth - 3, height: RowMetrics.laneHeight)
                        .offset(x: CGFloat(segment.startCol) * colWidth + 1.5, y: laneY(segment.lane))
                }

                ForEach(layout.overflow) { more in
                    Text("+\(more.count) more")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.dimmedText)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .frame(width: colWidth - 3, height: RowMetrics.laneHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { onShowDay(day(more.col)) }
                        .offset(x: CGFloat(more.col) * colWidth + 1.5, y: laneY(more.lane))
                }
            }
        }
        .frame(height: height)
        .clipped()
    }

    private func laneY(_ lane: Int) -> CGFloat {
        RowMetrics.header + CGFloat(lane) * (RowMetrics.laneHeight + RowMetrics.laneGap)
    }

    private func day(_ i: Int) -> Date {
        cal.date(byAdding: .day, value: i, to: weekStart) ?? weekStart
    }

    private func dayBackground(_ i: Int) -> Color {
        cal.component(.month, from: day(i)) % 2 == 0 ? Color(uiColor: .systemBackground) : .alternateMonth
    }

    private func dayLabel(_ i: Int) -> some View {
        let date = day(i)
        let number = cal.component(.day, from: date)
        let isToday = cal.isDateInToday(date)
        let text = number == 1 ? date.formatted(.dateTime.month(.abbreviated).day()) : "\(number)"

        return Text(text)
            .font(.system(size: 12, weight: isToday || number == 1 ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(isToday ? Color.white : Color.primary)
            .padding(.horizontal, isToday ? 6 : 0)
            .frame(minWidth: 20, minHeight: 18)
            .background {
                if isToday { Capsule().fill(Color.accentColor) }
            }
    }

    @ViewBuilder
    private func chip(_ segment: WeekLayout.Segment) -> some View {
        let event = segment.event
        let palette = colors(event)
        let bg = palette.background
        let fg = palette.foreground

        Group {
            if segment.isBar {
                Text(event.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(event.selfDeclined ? Color.dimmedText : fg)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(event.selfDeclined ? Color.faded(bg, by: 0.6) : bg)
                    )
            } else {
                HStack(spacing: 3) {
                    Capsule()
                        .fill(event.selfDeclined ? Color.faded(bg, by: 0.6) : bg)
                        .frame(width: 3)
                        .padding(.vertical, 2)
                    Text(event.title)
                        .font(.system(size: 10))
                        .foregroundStyle(event.selfDeclined ? Color.dimmedText : Color.primary)
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .lineLimit(1)
        .strikethrough(event.selfDeclined)
        .contentShape(Rectangle())
        .onTapGesture { onSelect(event) }
    }
}
