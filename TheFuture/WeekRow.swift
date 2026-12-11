import SwiftUI

enum RowMetrics {
    static let header: CGFloat = 22
    /// Event text size in the month grid, set in the side menu.
    static let eventFontKey = "eventFontSize"
    static let defaultEventFont: Double = 10
    static let eventFontRange: ClosedRange<Double> = 8...16

    /// Height of one event lane, scaled with the event text size (15 at the default 10).
    static func laneHeight(for fontSize: CGFloat) -> CGFloat {
        (fontSize * 1.5).rounded()
    }
    static let laneGap: CGFloat = 2
    static let minRowHeight: CGFloat = 48
    static let maxRowHeight: CGFloat = 640

    /// Extra space above the week holding a month's 1st, where the month's name goes.
    static func monthGap(for rowHeight: CGFloat) -> CGFloat {
        // At least tall enough for the month's name, which nearly fills a day's width.
        min(max(rowHeight * 0.35, 34), 52).rounded()
    }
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

    init(events: [CalendarEvent], weekStart: Date, height: CGFloat, laneHeight: CGFloat, calendar cal: Calendar) {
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
        let maxLanes = max(1, Int((available + RowMetrics.laneGap) / (laneHeight + RowMetrics.laneGap)))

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
    let monthGap: CGFloat
    let colors: (CalendarEvent) -> (background: Color, foreground: Color)
    /// The event whose details pane is open; drawn in an active state.
    var activeEventID: String? = nil
    /// The day whose list is open in the pane; drawn with a white outline.
    var selectedDay: Date? = nil
    /// Daylight weather per column, drawn faintly behind the events. Empty for no forecast.
    var weather: [DayWeather?] = []
    let onSelect: (CalendarEvent) -> Void
    let onShowDay: (Date) -> Void
    /// A half-second hold anywhere in a day's column, events included.
    var onHoldDay: (Date) -> Void = { _ in }
    var onHoldEnded: () -> Void = {}

    @AppStorage(RowMetrics.eventFontKey) private var eventFont = RowMetrics.defaultEventFont
    @Environment(\.displayScale) private var displayScale
    private let cal = Calendar.current

    private var fontSize: CGFloat { CGFloat(eventFont) }
    private var laneHeight: CGFloat { RowMetrics.laneHeight(for: fontSize) }

    var body: some View {
        GeometryReader { geo in
            let colWidth = geo.size.width / 7
            let layout = WeekLayout(events: events, weekStart: weekStart, height: height, laneHeight: laneHeight, calendar: cal)
            let gap = topGap
            let stepX = (CGFloat(firstOfMonthCol ?? 0) * colWidth).rounded()

            ZStack(alignment: .topLeading) {
                // In a week holding a 1st, the new month's days sit lower by the gap. The old
                // month's days keep the top, with blank space below them, and the new month's
                // name goes in the blank space above its 1st.
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        dayBackground(i)
                            .frame(width: colWidth, height: height)
                            .contentShape(Rectangle())
                            .onTapGesture { onShowDay(day(i)) }
                            .offset(y: dropY(i))
                    }
                }
                .frame(height: gap + height, alignment: .top)

                // Tint the gap on both sides of the step, so the divide between months is clear.
                if let c = firstOfMonthCol {
                    ForEach(0..<7, id: \.self) { i in
                        Color.monthGap
                            .frame(width: colWidth, height: gap)
                            .offset(x: CGFloat(i) * colWidth, y: i < c ? height : 0)
                            .allowsHitTesting(false)
                    }
                }

                if !weather.isEmpty {
                    WeatherScene(
                        days: weather,
                        colWidth: colWidth,
                        height: height,
                        tops: (0..<7).map { dropY($0) }
                    )
                    .frame(width: geo.size.width, height: gap + height)
                }

                Path { p in
                    let c = firstOfMonthCol ?? 0
                    // Top edges: the old month's at 0, the new month's at the gap.
                    if c > 0 {
                        p.move(to: .zero)
                        p.addLine(to: CGPoint(x: stepX, y: 0))
                        // Close off the old month's last days above the blank space.
                        p.move(to: CGPoint(x: 0, y: height))
                        p.addLine(to: CGPoint(x: stepX, y: height))
                    }
                    p.move(to: CGPoint(x: stepX, y: gap))
                    p.addLine(to: CGPoint(x: geo.size.width, y: gap))
                    for i in 1..<7 {
                        let x = (CGFloat(i) * colWidth).rounded()
                        // The line between the months borders both, so it runs the full depth.
                        let top: CGFloat = i <= c ? 0 : gap
                        let bottom: CGFloat = i < c ? height : gap + height
                        p.move(to: CGPoint(x: x, y: top))
                        p.addLine(to: CGPoint(x: x, y: bottom))
                    }
                }
                .stroke(Color.gridLine, lineWidth: 0.5)
                .allowsHitTesting(false)

                if let col = firstOfMonthCol {
                    // Sized so the three letters nearly fill the day's width.
                    Text(day(col).formatted(.dateTime.month(.abbreviated)))
                        .font(.system(size: (colWidth * 0.42).rounded(), weight: .bold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        // Left-aligned with the day numbers below.
                        .frame(width: colWidth - 6, height: gap, alignment: .leading)
                        .offset(x: CGFloat(col) * colWidth + 4)
                        .allowsHitTesting(false)
                }

                // Today: a red header strip behind the date, under the day numbers.
                if let t = todayCol {
                    let x0 = (CGFloat(t) * colWidth).rounded()
                    let x1 = (CGFloat(t + 1) * colWidth).rounded()
                    Rectangle()
                        .fill(Color.today)
                        .frame(width: x1 - x0, height: RowMetrics.header)
                        .offset(x: x0, y: dropY(t))
                        .allowsHitTesting(false)
                }

                ForEach(0..<7, id: \.self) { i in
                    dayLabel(i)
                        .padding(.leading, 4)
                        .frame(width: colWidth, height: RowMetrics.header, alignment: .leading)
                        .offset(x: CGFloat(i) * colWidth, y: dropY(i))
                        .allowsHitTesting(false)
                }

                // Today: a 1px red line down the cell's sides and along its bottom, joining the
                // red strip at the top. Drawn under the events.
                if let t = todayCol {
                    let x0 = (CGFloat(t) * colWidth).rounded()
                    let x1 = (CGFloat(t + 1) * colWidth).rounded()
                    let px = 1 / displayScale
                    let top = dropY(t) + RowMetrics.header
                    let bottom = dropY(t) + height
                    Path { p in
                        p.move(to: CGPoint(x: x0 + px / 2, y: top))
                        p.addLine(to: CGPoint(x: x0 + px / 2, y: bottom - px / 2))
                        p.addLine(to: CGPoint(x: x1 - px / 2, y: bottom - px / 2))
                        p.addLine(to: CGPoint(x: x1 - px / 2, y: top))
                    }
                    .stroke(Color.today, lineWidth: px)
                    .allowsHitTesting(false)
                }

                // The day open in the pane: a 1px white outline around its whole cell.
                if let s = selectedCol {
                    let x0 = (CGFloat(s) * colWidth).rounded()
                    let x1 = (CGFloat(s + 1) * colWidth).rounded()
                    Rectangle()
                        .strokeBorder(Color.white, lineWidth: 1 / displayScale)
                        .frame(width: x1 - x0, height: height)
                        .offset(x: x0, y: dropY(s))
                        .allowsHitTesting(false)
                }

                // A bar running across the month change is drawn in two pieces, one per level.
                ForEach(pieces(layout.visible)) { piece in
                    chip(piece.segment)
                        .frame(width: CGFloat(piece.to - piece.from + 1) * colWidth - 3, height: laneHeight)
                        .offset(x: CGFloat(piece.from) * colWidth + 1.5, y: dropY(piece.from) + laneY(piece.segment.lane))
                }

                ForEach(layout.overflow) { more in
                    Text("+\(more.count) more")
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(Color.dimmedText)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .frame(width: colWidth - 3, height: laneHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { onShowDay(day(more.col)) }
                        .offset(x: CGFloat(more.col) * colWidth + 1.5, y: dropY(more.col) + laneY(more.lane))
                }
            }
            .contentShape(Rectangle())
            .gesture(HoldRecognizer(
                onBegan: { point in
                    let col = min(6, max(0, Int(point.x / colWidth)))
                    onHoldDay(day(col))
                },
                onEnded: onHoldEnded
            ))
        }
        .frame(height: topGap + height)
        .clipped()
    }

    /// The column of a month's 1st, if this week holds one.
    private var firstOfMonthCol: Int? {
        (0..<7).first { cal.component(.day, from: day($0)) == 1 }
    }

    /// The column of the selected day, if this week holds it.
    private var selectedCol: Int? {
        guard let selectedDay else { return nil }
        return (0..<7).first { cal.isDate(day($0), inSameDayAs: selectedDay) }
    }

    /// The column of today, if this week holds it.
    private var todayCol: Int? {
        (0..<7).first { cal.isDateInToday(day($0)) }
    }

    private var topGap: CGFloat {
        firstOfMonthCol == nil ? 0 : monthGap
    }

    /// How far a day's cell sits below the row's top: the new month's days drop by the gap.
    private func dropY(_ col: Int) -> CGFloat {
        guard let c = firstOfMonthCol, col >= c else { return 0 }
        return monthGap
    }

    private struct Piece: Identifiable {
        let segment: WeekLayout.Segment
        let from: Int
        let to: Int
        var id: String { "\(segment.id)-\(from)" }
    }

    private func pieces(_ segments: [WeekLayout.Segment]) -> [Piece] {
        segments.flatMap { s -> [Piece] in
            if let c = firstOfMonthCol, s.startCol < c, s.endCol >= c {
                return [Piece(segment: s, from: s.startCol, to: c - 1), Piece(segment: s, from: c, to: s.endCol)]
            }
            return [Piece(segment: s, from: s.startCol, to: s.endCol)]
        }
    }

    private func laneY(_ lane: Int) -> CGFloat {
        RowMetrics.header + CGFloat(lane) * (laneHeight + RowMetrics.laneGap)
    }

    private func day(_ i: Int) -> Date {
        cal.date(byAdding: .day, value: i, to: weekStart) ?? weekStart
    }

    private func dayBackground(_ i: Int) -> Color {
        cal.isDateInWeekend(day(i)) ? .weekendBackground : .weekdayBackground
    }

    private func dayLabel(_ i: Int) -> some View {
        let date = day(i)
        let number = cal.component(.day, from: date)
        let isToday = cal.isDateInToday(date)
        return Text("\(number)")
            .font(.system(size: 12, weight: isToday || number == 1 ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(isToday ? Color.white : Color.primary)
    }

    @ViewBuilder
    private func chip(_ segment: WeekLayout.Segment) -> some View {
        let event = segment.event
        let palette = colors(event)
        let bg = palette.background
        let fg = palette.foreground
        let active = event.id == activeEventID

        Group {
            if active {
                // Selected (details open), all-day or timed: a solid bar in the calendar's color.
                Text(event.title)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(fg)
                    .fadeTruncated()
                    .padding(.horizontal, segment.isBar ? 4 : 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(bg)
                    )
            } else if segment.isBar && event.needsResponse {
                // Unanswered invitation: outlined, like Google's.
                Text(event.title)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(bg)
                    .fadeTruncated()
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(bg, lineWidth: 1)
                    )
            } else if segment.isBar {
                // All-day: the calendar's color as text, on a tint of it.
                Text(event.title)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(event.selfDeclined ? Color.dimmedText : bg)
                    .fadeTruncated()
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(bg.opacity(event.selfDeclined ? 0.1 : 0.22))
                    )
            } else {
                // Timed events: no bar, just the title in the calendar's color.
                Text(event.title)
                    .font(.system(size: fontSize))
                    .foregroundStyle(event.selfDeclined ? Color.dimmedText : bg)
                    .fadeTruncated()
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .overlay {
                        // Unanswered invitation: a thin outline in the calendar's color.
                        if event.needsResponse {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(bg.opacity(0.8), lineWidth: 1)
                        }
                    }
            }
        }
        .strikethrough(event.selfDeclined)
        .contentShape(Rectangle())
        .onTapGesture { onSelect(event) }
    }
}

extension View {
    /// One line that runs past its space and fades out over the last `fade` points,
    /// instead of ending in "…". The fade is a mask on the text alone, so it works over
    /// any background. Titles that end well short of the edge are untouched.
    func fadeTruncated(fade: CGFloat = 12) -> some View {
        // The text rides in an overlay, so its full width never sizes the chip: the chip
        // takes the space it's given, and the clip and fade cut the text to it.
        Color.clear
            .overlay(alignment: .leading) {
                lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .clipped()
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                }
            }
    }
}
