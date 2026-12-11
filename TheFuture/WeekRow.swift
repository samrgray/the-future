import SwiftUI

enum RowMetrics {
    static let header: CGFloat = 22
    /// Side menu switch: shade Saturdays and Sundays a step off the weekdays.
    static let shadeWeekendsKey = "shadeWeekends"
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
    /// The day whose list is open in the pane; its date gets a black or white badge.
    var selectedDay: Date? = nil
    /// Daylight weather per column, drawn faintly behind the events. Empty for no forecast.
    var weather: [DayWeather?] = []
    /// The week below's weather, whose cloud tops and glow reach up into these days.
    var nextWeather: [DayWeather?] = []
    let onSelect: (CalendarEvent) -> Void
    let onShowDay: (Date) -> Void
    /// A half-second hold anywhere in a day's column, events included.
    var onHoldDay: (Date) -> Void = { _ in }
    var onHoldEnded: () -> Void = {}

    @AppStorage(RowMetrics.eventFontKey) private var eventFont = RowMetrics.defaultEventFont
    @AppStorage(RowMetrics.shadeWeekendsKey) private var shadeWeekends = true
    @AppStorage(WeatherSettings.enabledKey) private var showWeatherSetting = true
    @AppStorage(HolidaySettings.enabledKey) private var showHolidayArt = true
    private let cal = Calendar.current

    private var fontSize: CGFloat { CGFloat(eventFont) }
    private var laneHeight: CGFloat { RowMetrics.laneHeight(for: fontSize) }

    var body: some View {
        GeometryReader { geo in
            let colWidth = geo.size.width / 7
            let layout = WeekLayout(events: events, weekStart: weekStart, height: height, laneHeight: laneHeight, calendar: cal)
            let gap = topGap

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
                .weather(weather, colWidth: colWidth, height: height, tops: (0..<7).map { dropY($0) },
                         next: nextWeather, nextTops: (0..<7).map { gap + height + nextDropY($0) })

                // Holiday art: over the cell's shade and weather, under the dates and events.
                if showHolidayArt {
                    ForEach(0..<7, id: \.self) { i in
                        if let holiday = Holidays.holiday(on: day(i), calendar: cal) {
                            HolidayArt(holiday: holiday)
                                .frame(width: colWidth, height: height)
                                .clipped()
                                .offset(x: CGFloat(i) * colWidth, y: dropY(i))
                        }
                    }
                }

                // Tint the gap on both sides of the step, so the divide between months is clear:
                // one block under the old month's last days, one above the new month. Only the
                // corners at the step are rounded; the ends at the screen's edges stay square.
                if let c = firstOfMonthCol {
                    let stepX = (CGFloat(c) * colWidth).rounded()
                    let r: CGFloat = c > 0 ? 5 : 0
                    // Inset like the event chips (1.5pt at each side), so the fills line up.
                    let inset: CGFloat = 1.5
                    // The month view's gray goes behind each block first, so the insets and
                    // rounded corners don't show the black behind the grid.
                    if c > 0 {
                        Color.weekdayBackground
                            .frame(width: stepX, height: gap)
                            .offset(y: height)
                            .allowsHitTesting(false)
                        UnevenRoundedRectangle(bottomTrailingRadius: r, topTrailingRadius: r, style: .continuous)
                            .fill(Color.monthGap)
                            .frame(width: stepX - inset * 2, height: gap)
                            .offset(x: inset, y: height)
                            .allowsHitTesting(false)
                    }
                    Color.weekdayBackground
                        .frame(width: geo.size.width - stepX, height: gap)
                        .offset(x: stepX)
                        .allowsHitTesting(false)
                    UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r, style: .continuous)
                        .fill(Color.monthGap)
                        .frame(width: geo.size.width - stepX - inset * 2, height: gap)
                        .offset(x: stepX + inset)
                        .allowsHitTesting(false)
                }

                // Horizontal lines only, along the top of each week. In a week holding a 1st,
                // the old month's days and the new month's days each get their own top edge,
                // and the old month's last days are closed off above the blank space.
                // Hidden while weather is on, so the scenes can run from one week into the next.
                if !showWeatherSetting {
                Path { p in
                    let c = firstOfMonthCol ?? 0
                    let stepX = (CGFloat(c) * colWidth).rounded()
                    if c > 0 {
                        p.move(to: .zero)
                        p.addLine(to: CGPoint(x: stepX, y: 0))
                        p.move(to: CGPoint(x: 0, y: height))
                        p.addLine(to: CGPoint(x: stepX, y: height))
                    }
                    p.move(to: CGPoint(x: stepX, y: gap))
                    p.addLine(to: CGPoint(x: geo.size.width, y: gap))
                }
                .stroke(Color.gridLine, lineWidth: 0.5)
                .allowsHitTesting(false)
                }

                if let col = firstOfMonthCol {
                    // Sized so the three letters nearly fill the day's width.
                    Text(day(col).formatted(.dateTime.month(.abbreviated)))
                        .font(.system(size: (colWidth * 0.42).rounded(), weight: .bold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        // Left-aligned with the day numbers below.
                        .frame(width: colWidth - 6, height: gap, alignment: .leading)
                        .offset(x: CGFloat(col) * colWidth + 7)
                        .allowsHitTesting(false)
                }

                ForEach(0..<7, id: \.self) { i in
                    dayLabel(i)
                        .padding(.leading, 4)
                        .frame(width: colWidth, height: RowMetrics.header, alignment: .leading)
                        .offset(x: CGFloat(i) * colWidth, y: dropY(i))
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

    private var topGap: CGFloat {
        firstOfMonthCol == nil ? 0 : monthGap
    }

    /// The same for the week below: where its days sit below its own top.
    private func nextDropY(_ col: Int) -> CGFloat {
        let first = (0..<7).first { i in
            cal.component(.day, from: cal.date(byAdding: .day, value: 7 + i, to: weekStart) ?? weekStart) == 1
        }
        guard let first, col >= first else { return 0 }
        return monthGap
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
        shadeWeekends && cal.isDateInWeekend(day(i)) ? .weekendBackground : .weekdayBackground
    }

    private func dayLabel(_ i: Int) -> some View {
        let date = day(i)
        let number = cal.component(.day, from: date)
        let isToday = cal.isDateInToday(date)
        let isSelected = i == selectedCol
        // Today: a red rounded rectangle behind the date. The day open in the pane: the same
        // shape in black (light mode) or white (dark mode). Today open in the pane takes that
        // black or white badge too, with its number in red.
        let badge: Color? = isSelected ? .primary : (isToday ? .today : nil)
        let textColor: Color = isSelected ? (isToday ? .today : Color(uiColor: .systemBackground))
            : (isToday ? .white : .primary)
        return Text("\(number)")
            .font(.system(size: 12, weight: isToday || isSelected || number == 1 ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(textColor)
            // Badged dates sit in a box whose left edge is just left of the other dates.
            .padding(.horizontal, badge == nil ? 0 : 4)
            .frame(minWidth: badge == nil ? nil : 20, minHeight: badge == nil ? nil : 18)
            .background {
                if let badge {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(badge)
                }
            }
            .padding(.leading, badge == nil ? 0 : -2)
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
                        // Opaque: the tint laid over a solid base, so weather and the cell
                        // shade don't show through.
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(bg.opacity(event.selfDeclined ? 0.1 : 0.22))
                            .background(Color.weekdayBackground, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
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
