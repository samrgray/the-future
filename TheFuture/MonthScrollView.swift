import SwiftUI

struct DaySelection: Identifiable {
    let date: Date
    var id: Date { date }
}

/// Continuous, vertically scrolling month view. Pinch to change week height.
struct MonthScrollView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth

    @State private var rowHeight: CGFloat
    @State private var pinchStartHeight: CGFloat?
    @State private var topWeek: Date?
    @State private var selectedEvent: CalendarEvent?
    @State private var selectedDay: DaySelection?
    @State private var menuOpen = false
    @State private var menuDragX: CGFloat = 0
    @State private var menuDragIsHorizontal: Bool?
    @State private var newEventDay: DaySelection?

    private static let heightKey = "weekRowHeight"
    private let weeks: [Date]
    private let todayAnchor: Date
    private let cal = Calendar.current

    init() {
        let cal = Calendar.current
        let thisWeek = cal.weekStart(for: Date())
        // About five years either side of today.
        weeks = (-260...260).compactMap { cal.date(byAdding: .day, value: $0 * 7, to: thisWeek) }
        // Put today's week second from the top, so the week before is in view.
        todayAnchor = cal.date(byAdding: .day, value: -7, to: thisWeek) ?? thisWeek
        _topWeek = State(initialValue: todayAnchor)

        let saved = UserDefaults.standard.double(forKey: Self.heightKey)
        _rowHeight = State(initialValue: saved > 0 ? CGFloat(saved) : 112)
    }

    var body: some View {
        GeometryReader { geo in
            let width = menuWidth(for: geo.size.width)
            let shown = menuOffset(width: width)

            ZStack(alignment: .topLeading) {
                SettingsView(onClose: { setMenu(open: false) })
                    .environmentObject(store)
                    .environmentObject(auth)
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground).ignoresSafeArea())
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
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if menuDragIsHorizontal == nil {
                    menuDragIsHorizontal = abs(value.translation.width) > abs(value.translation.height) * 1.3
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
                                    colors: { store.colors(for: $0) },
                                    onSelect: { selectedEvent = $0 },
                                    onShowDay: { selectedDay = DaySelection(date: $0) }
                                )
                                .id(week)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    // Snap so a week row's top edge always lands at the top.
                    .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
                    .scrollPosition(id: $topWeek, anchor: .top)
                    .gesture(pinch)
                    // Lock vertical scrolling once a drag reads as sideways, and while the menu is out.
                    .scrollDisabled(menuDragIsHorizontal == true || menuOpen)
                    .refreshable { await store.refresh(force: true) }
                    .onAppear { proxy.scrollTo(todayAnchor, anchor: .top) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        setMenu(open: true)
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("Menu")
                    Button("Today") {
                        withAnimation(.snappy) { topWeek = todayAnchor }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if store.isLoading {
                        ProgressView()
                    }
                    Button {
                        newEventDay = DaySelection(date: Date())
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New event")
                    .disabled(store.defaultCalendarID == nil)
                }
            }
            .overlay(alignment: .bottom) { errorBanner }
            .onAppear { store.ensureLoaded(around: topWeek ?? todayAnchor) }
            .onChange(of: topWeek) { _, week in
                if let week { store.ensureLoaded(around: week) }
            }
            .sheet(item: $selectedEvent) { event in
                EventDetailView(event: event)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .environmentObject(store)
            }
            .sheet(item: $selectedDay) { day in
                DayEventsView(date: day.date)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .environmentObject(store)
            }
            .sheet(item: $newEventDay) { day in
                if let calendarID = store.defaultCalendarID {
                    EventEditorView(newOn: day.date, calendarID: calendarID)
                        .environmentObject(store)
                }
            }
        }
    }

    private var title: String {
        let week = topWeek ?? todayAnchor
        // The top row is often half scrolled away, so name the month of the row below it.
        let probe = cal.date(byAdding: .day, value: 10, to: week) ?? week
        return probe.formatted(.dateTime.month(.wide).year())
    }

    private var pinch: PinchRecognizer {
        PinchRecognizer(
            onChange: { scale in
                let base = pinchStartHeight ?? rowHeight
                if pinchStartHeight == nil { pinchStartHeight = rowHeight }
                rowHeight = min(max(base * scale, RowMetrics.minRowHeight), RowMetrics.maxRowHeight)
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
                Text(ordered[i])
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.dimmedText)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
    }
}
