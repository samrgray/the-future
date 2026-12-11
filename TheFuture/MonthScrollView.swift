import SwiftUI

struct DaySelection: Identifiable {
    let date: Date
    var id: Date { date }
}

/// What the bottom pane shows: one event, or every event on a day.
enum PaneContent: Equatable {
    case event(CalendarEvent)
    case day(Date)
}

enum BottomBarSettings {
    /// Whether the bottom bar shows a + button for a new event.
    static let showNewEventButtonKey = "showNewEventButton"
    /// The bottom bar's height, shared by the side menu's tab bar so they line up.
    static let height: CGFloat = 40
    /// Whether a bar of chosen calendars, each with a checkbox, sits above the bottom bar.
    static let showQuickCalendarsKey = "showQuickCalendars"
}

/// Where each laid-out week row sits in the scroll view's visible area. A reference
/// type, so updating it while scrolling doesn't redraw the month.
final class RowFrames {
    var byWeek: [Date: CGRect] = [:]
}

/// Continuous, vertically scrolling month view. Pinch to change week height.
struct MonthScrollView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth
    @EnvironmentObject private var backup: BackupManager
    @EnvironmentObject private var weather: WeatherStore
    @AppStorage(WeatherSettings.enabledKey) private var showWeather = true
    @Environment(\.displayScale) private var displayScale

    @State private var rowHeight: CGFloat
    @State private var pinchStartHeight: CGFloat?
    @State private var topWeek: Date?
    /// The month shown in the sticky header: the one taking up most of the visible grid.
    @State private var headerMonth: Date?
    @State private var pane: PaneContent?
    @State private var paneHeight: PaneHeight = .medium
    /// The day whose list an event in the pane was opened from. Swiping right goes back to it.
    @State private var paneReturnDay: Date?
    /// How far an event's details are pulled right during a swipe back to its day.
    @State private var paneBackX: CGFloat = 0
    @State private var paneBackSwipeIsHorizontal: Bool?
    /// Locks each touch on the pane to one direction, shared with the pane's own drags.
    @State private var paneDragClock = PaneDragClock()
    @State private var menuOpen = false
    @State private var menuDragX: CGFloat = 0
    @State private var menuDragIsHorizontal: Bool?
    /// True while a calendar is dragged in the menu, so that drag doesn't also slide the menu.
    @State private var menuReordering = false
    /// Where the quick calendars bar is on screen. Sideways swipes there scroll it, not the menu.
    @State private var quickBarFrame: CGRect = .zero
    @State private var newEventDay: DaySelection?
    /// While a hold is down, and just after, taps are ignored so lifting the finger
    /// doesn't also open the day in the pane.
    @State private var holding = false
    @State private var holdEndedAt: Date?
    @State private var rowFrames = RowFrames()
    @State private var scrollOffset = ScrollOffset()
    @State private var viewportFrame: CGRect = .zero
    /// How much of the bottom of the scroll view sits under the bottom bar.
    @State private var viewportBottomInset: CGFloat = 0
    /// The bottom bar's top edge, in screen points. The grid's visible part ends here.
    @State private var barTop: CGFloat = 0
    /// When the last hold opened the new-event editor, so a pinch that follows can undo it.
    @State private var holdOpenedAt: Date?
    @State private var scrollProxy: ScrollViewProxy?
    @State private var screenHeight: CGFloat = 0
    /// When on, a scroll that settles with a month's first week at the top fits that month.
    @State private var autoFit = UserDefaults.standard.bool(forKey: "autoFitMonth")
    @AppStorage(BottomBarSettings.showNewEventButtonKey) private var showNewEventButton = true
    @AppStorage(BottomBarSettings.showQuickCalendarsKey) private var showQuickCalendars = false

    private static let heightKey = "weekRowHeight"
    private static let viewportSpace = "monthViewport"
    private let weeks: [Date]
    private let todayAnchor: Date
    private let cal = Calendar.current

    init() {
        let cal = Calendar.current
        let thisWeek = cal.weekStart(for: Date())
        // About five years either side of today.
        weeks = (-260...260).compactMap { cal.date(byAdding: .day, value: $0 * 7, to: thisWeek) }
        // Today's week goes at the top. In a month's first week the row starts with the
        // month's label gap, so the label lands at the top.
        todayAnchor = thisWeek
        _topWeek = State(initialValue: todayAnchor)

        let saved = UserDefaults.standard.double(forKey: Self.heightKey)
        _rowHeight = State(initialValue: saved > 0 ? CGFloat(saved) : 112)
    }

    var body: some View {
        GeometryReader { geo in
            let width = menuWidth(for: geo.size.width)
            let shown = menuOffset(width: width)

            ZStack(alignment: .topLeading) {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { screenHeight = $0 }

                SettingsView(onClose: { setMenu(open: false) }, reordering: $menuReordering)
                    .environmentObject(store)
                    .environmentObject(auth)
                    .environmentObject(backup)
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Color.menuBackground.ignoresSafeArea())
                    .offset(x: shown - width)
                    .accessibilityHidden(!menuOpen)
                    .simultaneousGesture(menuDrag(width: width))

                calendarView
                    .frame(width: geo.size.width)
                    .overlay {
                        // While the menu is open, the calendar only takes a tap or drag to close it.
                        if menuOpen || shown > 0 {
                            Color.black.opacity(0.25 * shown / width)
                                .ignoresSafeArea()
                                .contentShape(Rectangle())
                                .onTapGesture { setMenu(open: false) }
                        }
                    }
                    .offset(x: shown)
                    .simultaneousGesture(menuDrag(width: width))

                // One pane for days and events, outside the menu's drag so a sideways swipe in
                // it doesn't pull the menu out. It covers the bottom bar while it's open.
                // Its own container, so the slide in and out animates only the pane, not the
                // month's event and day highlights changing underneath (which flashed).
                ZStack {
                    if pane != nil {
                        BottomPane(
                            height: $paneHeight,
                            screenHeight: screenHeight,
                            topInset: geo.safeAreaInsets.top,
                            onClose: { pane = nil },
                            dragClock: paneDragClock
                        ) {
                            paneView
                                .environmentObject(store)
                        }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .ignoresSafeArea(edges: .bottom)
                        .simultaneousGesture(paneBackSwipe)
                        .transition(.move(edge: .bottom))
                    }
                }
                .animation(.snappy, value: pane == nil)
            }
        }
    }

    private func menuWidth(for screenWidth: CGFloat) -> CGFloat {
        min(290, screenWidth * 0.72)
    }

    /// How far the menu is pulled out, following the finger during a drag.
    private func menuOffset(width: CGFloat) -> CGFloat {
        min(max((menuOpen ? width : 0) + menuDragX, 0), width)
    }

    /// Drag right to pull the menu out, left to push it back. Only horizontal
    /// drags count, so vertical scrolling and pinching are left alone.
    private func menuDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                if menuDragIsHorizontal == nil {
                    let onQuickBar = !menuOpen && quickBarFrame.contains(value.startLocation)
                    menuDragIsHorizontal = !menuReordering && !onQuickBar
                        && abs(value.translation.width) > abs(value.translation.height) * 1.3
                }
                guard menuDragIsHorizontal == true else { return }
                menuDragX = value.translation.width
            }
            .onEnded { value in
                defer { menuDragIsHorizontal = nil }
                guard menuDragIsHorizontal == true else { return }
                let projected = (menuOpen ? width : 0) + value.predictedEndTranslation.width
                withAnimation(.snappy) {
                    menuOpen = projected > width / 2
                    menuDragX = 0
                }
            }
    }

    private func setMenu(open: Bool) {
        withAnimation(.snappy) {
            menuOpen = open
            menuDragX = 0
        }
    }

    private var calendarView: some View {
        NavigationStack {
            VStack(spacing: 0) {
                monthHeader
                WeekdayHeader()
                Rectangle().fill(Color.gridLine).frame(height: 0.5)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(weeks, id: \.self) { week in
                                WeekRow(
                                    weekStart: week,
                                    events: store.visibleEvents(weekStart: week),
                                    height: rowHeight,
                                    monthGap: RowMetrics.monthGap(for: rowHeight),
                                    colors: { store.colors(for: $0) },
                                    activeEventID: activeEventID,
                                    selectedDay: selectedDay,
                                    weather: showWeather ? weather.week(week, calendar: cal) : [],
                                    nextWeather: showWeather ? weather.week(cal.date(byAdding: .day, value: 7, to: week) ?? week, calendar: cal) : [],
                                    onSelect: { show(.event($0), week: week) },
                                    onShowDay: { show(.day($0), week: week) },
                                    onHoldDay: { holdDay($0) },
                                    onHoldEnded: {
                                        holding = false
                                        holdEndedAt = Date()
                                    }
                                )
                                .id(week)
                                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.viewportSpace)) }) {
                                    rowFrames.byWeek[week] = $0
                                }
                                .onDisappear { rowFrames.byWeek[week] = nil }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .coordinateSpace(.named(Self.viewportSpace))
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { viewportFrame = $0 }
                    .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.bottom }) { viewportBottomInset = $0 }
                    // Snap so a week row's top edge always lands at the top, and a short flick moves about a week.
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in
                        scrollOffset.y = y
                        updateHeaderMonth()
                    }
                    .onScrollPhaseChange { _, phase in
                        scrollOffset.touching = phase == .interacting
                        if phase == .idle {
                            updateHeaderMonth()
                            autoFitIfAtMonthStart()
                        }
                    }
                    .scrollTargetBehavior(WeekSnapBehavior(
                        offset: scrollOffset,
                        rowFrames: rowFrames,
                        weeks: weeks,
                        rowHeight: rowHeight,
                        monthGap: RowMetrics.monthGap(for: rowHeight)
                    ))
                    .scrollPosition(id: $topWeek, anchor: .top)
                    .gesture(pinch)
                    // Lock vertical scrolling once a drag reads as sideways, and while the menu is out.
                    .scrollDisabled(menuDragIsHorizontal == true || menuOpen)
                    .refreshable { await store.refresh(force: true) }
                    .onAppear {
                        scrollProxy = proxy
                        proxy.scrollTo(todayAnchor, anchor: .top)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            // The bar with the title and buttons sits at the bottom, within thumb reach, on a
            // solid background. The grid ends at its top edge, which fit month lines up with.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if showQuickCalendars && !quickCalendars.isEmpty {
                        quickCalendarsBar
                    }
                    bottomBar
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { barTop = $0 }
            }
            .overlay(alignment: .bottom) { errorBanner }
            .onAppear {
                rowHeight = snapped(rowHeight)
                store.ensureLoaded(around: topWeek ?? todayAnchor)
            }
            .onChange(of: topWeek) { _, week in
                if let week { store.ensureLoaded(around: week) }
                updateHeaderMonth()
            }
            .onChange(of: rowHeight) { updateHeaderMonth() }
            // The pane stays up at half height while the month above it scrolls and takes
            // taps, and a tap on another day or event swaps what it shows.
            .onChange(of: pane) { _, new in
                if case .event = new { return }
                paneReturnDay = nil
            }
            .onChange(of: menuOpen) { _, open in
                if open { pane = nil }
            }
            // A safety net in case the hold's end never arrives once the editor covers the month.
            .onChange(of: newEventDay == nil) { _, closed in
                if closed { holding = false }
            }
            .sheet(item: $newEventDay) { day in
                if let calendarID = store.defaultCalendarID {
                    EventEditorView(newOn: day.date, calendarID: calendarID)
                        .environmentObject(store)
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 22) {
            Button {
                setMenu(open: true)
            } label: {
                Image(systemName: "line.3.horizontal")
            }
            .accessibilityLabel("Menu")

            Spacer(minLength: 0)

            Button {
                jumpToToday()
            } label: {
                Text("Today")
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityHint("Scrolls to this week")

            Spacer(minLength: 0)

            // Tap to fit the month in view. Hold to turn auto-fit on or off; a dot shows it's on.
            Image(systemName: "rectangle.expand.vertical")
                .overlay(alignment: .topTrailing) {
                    if autoFit {
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 6, height: 6)
                            .offset(x: 5, y: -3)
                    }
                }
                .padding(6)
                .contentShape(Rectangle())
                .onTapGesture { fitMonth() }
                .onLongPressGesture(minimumDuration: 0.5) { toggleAutoFit() }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Fit month to screen")
                .accessibilityValue(autoFit ? "Auto-fit on" : "Auto-fit off")
                .accessibilityAction { fitMonth() }
                .accessibilityAction(named: autoFit ? "Turn off auto-fit" : "Turn on auto-fit") { toggleAutoFit() }
            // Swaps the real forecast for a made-up one, to preview the weather scenes.
            // Each time it's turned on, a new one is made.
            Button {
                weather.toggleFake()
            } label: {
                Image(systemName: weather.usingFake ? "dice.fill" : "dice")
            }
            .accessibilityLabel("Made-up weather")
            .accessibilityValue(weather.usingFake ? "On" : "Off")
            if showNewEventButton {
                Button {
                    startNewEvent()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New event")
                .disabled(store.defaultCalendarID == nil)
            }
        }
        .font(.system(size: 19, weight: .medium))
        // White items in dark mode, black in light mode, rather than the blue accent.
        .tint(.primary)
        .foregroundStyle(.primary)
        .padding(.horizontal, 20)
        .frame(height: BottomBarSettings.height)
        .frame(maxWidth: .infinity)
        .background {
            Color.bottomBar
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.gridLine).frame(height: 0.5)
                }
        }
    }

    private var quickCalendars: [GCalendar] {
        store.orderedCalendars.filter { store.quickCalendarIDs.contains($0.id) }
    }

    /// Chosen calendars with checkboxes, to show or hide them without opening the menu.
    private var quickCalendarsBar: some View {
        // One row that scrolls sideways. The menu's swipe ignores drags that start here.
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(quickCalendars) { calendar in
                    let shown = !store.hiddenCalendarIDs.contains(calendar.id)
                    Button {
                        if shown {
                            store.hiddenCalendarIDs.insert(calendar.id)
                        } else {
                            store.hiddenCalendarIDs.remove(calendar.id)
                        }
                    } label: {
                        // A filled pill in the calendar's color when shown, a pale tint of it when hidden.
                        let color = Color(hex: calendar.backgroundHex)
                        Text(calendar.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(shown ? Color(hex: calendar.foregroundHex) : color)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(shown ? color : color.opacity(0.18), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(calendar.name)
                    .accessibilityValue(shown ? "Shown" : "Hidden")
                    .accessibilityAddTraits(shown ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: 42)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { quickBarFrame = $0 }
        .onDisappear { quickBarFrame = .zero }
        .background {
            Color.bottomBar
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.gridLine).frame(height: 0.5)
                }
        }
    }

    private func jumpToToday() {
        // Worked out afresh, in case the app has stayed open past midnight.
        let today = cal.weekStart(for: Date())
        withAnimation(.snappy) { topWeek = weeks.contains(today) ? today : todayAnchor }
    }

    /// The height of the grid that isn't hidden behind the bottom bar.
    /// Measured from the bar's own top edge, since the scroll view can reach under the
    /// bar and the home indicator, and its safe-area inset then doesn't match the bar.
    private var visibleGridHeight: CGFloat {
        if barTop > viewportFrame.minY {
            return min(barTop, viewportFrame.maxY) - viewportFrame.minY
        }
        return viewportFrame.height - viewportBottomInset
    }

    /// The event whose details are open in the pane, shown in its active state in the month.
    private var activeEventID: String? {
        if case .event(let event) = pane { return event.id }
        return nil
    }

    /// The day whose list is open in the pane, outlined in the month.
    private var selectedDay: Date? {
        if case .day(let date) = pane { return date }
        return nil
    }

    /// Row heights are kept to whole device pixels, so every row starts on a pixel and
    /// 1px lines along a cell's bottom edge (today's outline) never land between two.
    private func snapped(_ height: CGFloat) -> CGFloat {
        let scale = max(displayScale, 1)
        return (height * scale).rounded() / scale
    }

    /// Swiping right across an event's details pulls them aside with the finger and,
    /// past a third of the width or on a flick, slides them off and brings in the day.
    private var paneBackSwipe: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                if paneBackSwipeIsHorizontal == nil {
                    guard let axis = paneDragClock.axis(for: value.translation) else { return }
                    paneBackSwipeIsHorizontal = axis == .horizontal && paneReturnDay != nil && value.translation.width > 0
                }
                guard paneBackSwipeIsHorizontal == true else { return }
                paneBackX = max(value.translation.width, 0)
            }
            .onEnded { value in
                defer {
                    paneBackSwipeIsHorizontal = nil
                    paneDragClock.release()
                }
                guard paneBackSwipeIsHorizontal == true, let day = paneReturnDay else { return }
                let width = max(viewportFrame.width, 1)
                let goes = value.translation.width > width / 3 || value.predictedEndTranslation.width > width * 0.6
                guard goes else {
                    withAnimation(.snappy) { paneBackX = 0 }
                    return
                }
                withAnimation(.easeOut(duration: 0.16)) {
                    paneBackX = width
                } completion: {
                    // The day was already showing underneath, so swapping it in changes nothing
                    // on screen; the offset resets for the next event.
                    pane = .day(day)
                    paneBackX = 0
                }
            }
    }

    @ViewBuilder
    private var paneView: some View {
        switch pane {
        case .event(let event):
            ZStack {
                // While the details are pulled aside, the day sits underneath, in place.
                if paneBackX > 0, let day = paneReturnDay {
                    dayView(day)
                }
                EventDetailView(event: event, onClose: { pane = nil })
                    .id(event.id)
                    .shadow(color: .black.opacity(paneBackX > 0 ? 0.18 : 0), radius: 8)
                    .offset(x: paneBackX)
            }
        case .day(let date):
            dayView(date)
        case nil:
            EmptyView()
        }
    }

    private func dayView(_ date: Date) -> some View {
        DayEventsView(date: date, onOpenEvent: { event in
            pane = .event(event)
            paneReturnDay = date
        })
        .id(date)
    }

    private func show(_ content: PaneContent, week: Date) {
        if holding { return }
        if let ended = holdEndedAt, Date().timeIntervalSince(ended) < 0.4 { return }
        // Tapping the day or event that's already open closes the pane.
        if isOpen(content) {
            pane = nil
            return
        }
        if pane == nil {
            paneHeight = .medium
            revealAbovePane(content, week: week)
        }
        // Swiping right on an event shows its day: the day it was tapped on, or for an
        // event that started in an earlier week, the first day of the tapped week.
        if case .event(let event) = content {
            paneReturnDay = max(cal.startOfDay(for: event.start), week)
        } else {
            paneReturnDay = nil
        }
        pane = content
    }

    private func isOpen(_ content: PaneContent) -> Bool {
        switch (pane, content) {
        case (.event(let open), .event(let tapped)): return open.id == tapped.id
        case (.day(let open), .day(let tapped)): return cal.isDate(open, inSameDayAs: tapped)
        default: return false
        }
    }

    /// If the tapped day would end up under the half-height pane, scroll the month up
    /// as the pane opens, just far enough that the day's cell sits right above the pane.
    private func revealAbovePane(_ content: PaneContent, week: Date) {
        guard let tapped = rowFrames.byWeek[week], let proxy = scrollProxy,
              screenHeight > 0, viewportFrame.height > 0 else { return }
        // The half-height pane covers the bottom half of the screen.
        let paneTop = screenHeight - BottomPane<EmptyView>.mediumHeight(screen: screenHeight) - viewportFrame.minY - 8
        let bottom = tapped.minY + cellBottom(in: tapped.height, week: week, day: tappedDay(content, week: week))
        guard bottom > paneTop else { return }

        // Scroll so a whole row lands at the top, the first one far enough down to lift the
        // tapped cell clear. Stopping between rows let the scroll position snap back to the
        // top row's edge when the pane closed, so the month jumped down again.
        let shift = bottom - paneTop
        let target = rowFrames.byWeek
            .filter { $0.value.minY >= shift - 0.5 && $0.key <= week }
            .min { $0.value.minY < $1.value.minY }?
            .key ?? week
        withAnimation(.snappy) { proxy.scrollTo(target, anchor: .top) }
    }

    /// The day the tap was on: the day itself, or for an event the last of its days in this week.
    private func tappedDay(_ content: PaneContent, week: Date) -> Date {
        switch content {
        case .day(let date):
            return date
        case .event(let event):
            let weekEnd = cal.date(byAdding: .day, value: 7, to: week) ?? week
            let last = min(event.end.addingTimeInterval(-1), weekEnd.addingTimeInterval(-1))
            return max(last, event.start, week)
        }
    }

    /// How far down a day's cell ends within its row. In a week holding a 1st, the old
    /// month's days stop a label gap short of the row's bottom.
    private func cellBottom(in rowTotal: CGFloat, week: Date, day: Date) -> CGFloat {
        let lastDay = cal.date(byAdding: .day, value: 6, to: week) ?? week
        let sameMonth = cal.isDate(day, equalTo: lastDay, toGranularity: .month)
        return sameMonth ? rowTotal : rowTotal - RowMetrics.monthGap(for: rowHeight)
    }

    /// Resize the rows so the month that fills most of the view, label gap included,
    /// exactly fills the grid, with its first week at the top. Closes the pane first,
    /// since the pane would cover half of the month.
    private func fitMonth() {
        guard let month = mostlyVisibleMonth() else { return }
        fit(month, closingPane: true)
    }

    private func toggleAutoFit() {
        autoFit.toggle()
        UserDefaults.standard.set(autoFit, forKey: "autoFitMonth")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if autoFit { fitMonth() }
    }

    /// With auto-fit on, once a scroll settles with a month's first week at the top,
    /// fit that month. Left alone while the pane or menu is open, or during a pinch.
    private func autoFitIfAtMonthStart() {
        guard autoFit, pane == nil, !menuOpen, pinchStartHeight == nil,
              let week = topWeek,
              let top = rowFrames.byWeek[week], abs(top.minY) < 2,
              let firstDay = (0..<7).compactMap({ cal.date(byAdding: .day, value: $0, to: week) })
                .first(where: { cal.component(.day, from: $0) == 1 }),
              let month = cal.dateInterval(of: .month, for: firstDay)
        else { return }
        fit(month, closingPane: false)
    }

    private func fit(_ month: DateInterval, closingPane: Bool) {
        guard visibleGridHeight > 0 else { return }
        let first = cal.weekStart(for: month.start)
        let lastDay = cal.date(byAdding: .day, value: -1, to: month.end) ?? month.start
        let weekCount = CGFloat(cal.dayCount(from: first, to: lastDay) / 7 + 1)
        let available = visibleGridHeight

        // When the month ends mid-week, its last row also holds the next month's first
        // days, which sit a label gap lower. Count that gap too, so those days show in full
        // above the bar, with the gap visible below this month's last days.
        let lastWeekDay = cal.date(byAdding: .day, value: 6, to: cal.weekStart(for: lastDay)) ?? lastDay
        let gapCount: CGFloat = cal.isDate(lastWeekDay, equalTo: lastDay, toGranularity: .day) ? 1 : 2

        // The month takes its label gap(s) plus one row per week, so the last row's bottom
        // meets the bar. The gap depends on the row height, so find the gap size that
        // agrees with the row height it leaves.
        var height = (available - gapCount * RowMetrics.monthGap(for: available / weekCount)) / weekCount
        // The gap is a whole number of points, so try each size.
        if let gap = (0...200).map(CGFloat.init).first(where: { RowMetrics.monthGap(for: (available - gapCount * $0) / weekCount) == $0 }) {
            height = (available - gapCount * gap) / weekCount
        }
        height = min(max(height, RowMetrics.minRowHeight), RowMetrics.maxRowHeight)
        // Already fitted, as when the settle after a fit's own scroll lands here again.
        if !closingPane, abs(height - rowHeight) < 0.5 { return }

        if closingPane { pane = nil }
        withAnimation(.snappy) {
            rowHeight = snapped(height)
            topWeek = first
        }
        UserDefaults.standard.set(Double(snapped(height)), forKey: Self.heightKey)
        // The resize can leave the scroll position a little off, so once the rows have
        // settled, put the month's first week exactly at the top.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.snappy) { scrollProxy?.scrollTo(first, anchor: .top) }
        }
    }

    /// The month whose days take up the most of the visible grid.
    private func mostlyVisibleMonth() -> DateInterval? {
        let viewHeight = visibleGridHeight
        var shares: [Date: CGFloat] = [:]
        for (week, frame) in rowFrames.byWeek {
            let shown = min(frame.maxY, viewHeight) - max(frame.minY, 0)
            guard shown > 0 else { continue }
            for i in 0..<7 {
                guard let day = cal.date(byAdding: .day, value: i, to: week),
                      let month = cal.dateInterval(of: .month, for: day) else { continue }
                shares[month.start, default: 0] += shown
            }
        }
        guard let start = shares.max(by: { $0.value < $1.value })?.key else { return nil }
        return cal.dateInterval(of: .month, for: start)
    }

    /// Holding a day opens the editor for a new event on it.
    private func holdDay(_ date: Date) {
        // A hold during a pinch is a finger resting, not a request for a new event.
        guard !menuOpen, pinchStartHeight == nil, store.defaultCalendarID != nil, newEventDay == nil else { return }
        holding = true
        holdOpenedAt = Date()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        startNewEvent(on: date)
    }

    /// The editor is its own sheet, so close the pane before presenting it.
    private func startNewEvent(on date: Date = Date()) {
        let day = DaySelection(date: date)
        guard pane != nil else {
            newEventDay = day
            return
        }
        pane = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            newEventDay = day
        }
    }

    /// The month and year that take up most of the grid, pinned above the weekday names.
    private var monthHeader: some View {
        Text(headerTitle)
            .font(.system(size: 19, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .center)
            // A sync in progress shows as a small spinner at the header's right end.
            .overlay(alignment: .trailing) {
                if store.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            // Tucked a little into the status bar's space, still clear of the clock and island.
            .padding(.top, -6)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private var headerTitle: String {
        if let headerMonth { return headerMonth.formatted(.dateTime.month(.wide).year()) }
        // Before the rows have been measured, name the month of the row below the top one.
        let week = topWeek ?? todayAnchor
        let probe = cal.date(byAdding: .day, value: 10, to: week) ?? week
        return probe.formatted(.dateTime.month(.wide).year())
    }

    /// Uses the same measure as fit month, so the header always names the month it would fit.
    /// Except that a month running off the top keeps the header while any part of at least
    /// two of its weeks (rows with at least one of its days) is still on screen.
    private func updateHeaderMonth() {
        guard let month = topMonthWithTwoWeeksShowing() ?? mostlyVisibleMonth()?.start,
              month != headerMonth else { return }
        headerMonth = month
    }

    /// The month of the top visible row's first day, if any part of at least two of its weeks is visible.
    private func topMonthWithTwoWeeksShowing() -> Date? {
        let viewHeight = visibleGridHeight
        let visible = rowFrames.byWeek.filter { $0.value.maxY > 0.5 && $0.value.minY < viewHeight - 0.5 }
        guard let top = visible.min(by: { $0.value.minY < $1.value.minY })?.key,
              let month = cal.dateInterval(of: .month, for: top) else { return nil }
        let weeksShowing = visible.keys.filter { week in
            guard let last = cal.date(byAdding: .day, value: 6, to: week) else { return false }
            return month.contains(week) || month.contains(last)
        }
        return weeksShowing.count >= 2 ? month.start : nil
    }

    private var pinch: PinchRecognizer {
        PinchRecognizer(
            onChange: { scale in
                let base = pinchStartHeight ?? rowHeight
                if pinchStartHeight == nil {
                    pinchStartHeight = rowHeight
                    // Choosing a height by hand turns auto-fit off.
                    if autoFit {
                        autoFit = false
                        UserDefaults.standard.set(false, forKey: "autoFitMonth")
                    }
                    // One finger rested long enough to count as a hold just before the second
                    // landed: that was the start of this pinch, so close the editor it opened.
                    if let opened = holdOpenedAt, Date().timeIntervalSince(opened) < 0.6 {
                        newEventDay = nil
                    }
                }
                rowHeight = snapped(min(max(base * scale, RowMetrics.minRowHeight), RowMetrics.maxRowHeight))
            },
            onEnd: {
                pinchStartHeight = nil
                UserDefaults.standard.set(Double(rowHeight), forKey: Self.heightKey)
            }
        )
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let message = store.errorMessage {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                Text(message).frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    store.errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Dismiss")
            }
            .font(.footnote)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding()
        }
    }
}

struct WeekdayHeader: View {
    var body: some View {
        let cal = Calendar.current
        let symbols = cal.shortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        let ordered = Array(symbols[first...] + symbols[..<first])

        HStack(spacing: 0) {
            ForEach(ordered.indices, id: \.self) { i in
                // Just the first letter: S M T W T F S.
                Text(String(ordered[i].prefix(1)))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.dimmedText)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
    }
}

