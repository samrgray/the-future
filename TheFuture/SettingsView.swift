import SwiftUI

/// The side menu: calendars, how the month looks, and sync, backup and account settings.
struct SettingsView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth
    @EnvironmentObject private var weather: WeatherStore
    @EnvironmentObject private var backup: BackupManager
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WeatherSettings.enabledKey) private var showWeather = true
    @AppStorage(HolidaySettings.enabledKey) private var showHolidayArt = true
    var onClose: () -> Void = {}
    /// True while a calendar is being dragged, so the menu's own swipe stays out of it.
    @Binding var reordering: Bool
    @State private var dragID: String?
    @State private var dragOffset: CGFloat = 0
    @State private var dragMoved = false
    @State private var editingCalendarID: String?
    @State private var syncing = false
    @AppStorage(RowMetrics.eventFontKey) private var eventFont = RowMetrics.defaultEventFont
    @AppStorage(BottomBarSettings.showNewEventButtonKey) private var showNewEventButton = true
    @AppStorage(RowMetrics.shadeWeekendsKey) private var shadeWeekends = true
    @AppStorage(MapsApp.storageKey) private var mapsApp: MapsApp = .apple

    @AppStorage(BottomBarSettings.showQuickCalendarsKey) private var showQuickCalendars = false
    @AppStorage("sideMenuTab") private var tab: MenuTab = .calendars
    @AppStorage("moreCalendarsExpanded") private var moreExpanded = false

    enum MenuTab: String, CaseIterable, Identifiable {
        case calendars, view, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .calendars: return "Calendars"
            case .view: return "View"
            case .settings: return "Settings"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case .calendars: calendarsTab
                case .view: viewTab
                case .settings: settingsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The tabs sit at the bottom, in thumb reach, level with the month's bottom bar.
            .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
            .background(Color.menuBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(MenuTab.allCases) { item in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { tab = item }
                } label: {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tab == item ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if tab == item {
                                Capsule()
                                    .fill(Color.menuCard)
                                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "tab", in: tabSpace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.menuDivider.opacity(0.6), in: Capsule())
        .padding(.horizontal, 12)
        .frame(height: BottomBarSettings.height)
        .background(Color.menuBackground)
    }

    @Namespace private var tabSpace

    /// Calendars, in the order Sam sets, sitting at the bottom of the menu so they're easy
    /// to reach. Hold a row and drag to move it, including past the More header into the
    /// collapsible section below. Hold without moving for options.
    private var calendarsTab: some View {
        let items = displayedItems
        return GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        switch item {
                        case .calendar(let calendar):
                            calendarRow(calendar)
                        case .moreHeader:
                            moreHeader
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .bottom)
                .animation(.snappy(duration: 0.2), value: items.map(\.id))
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .scrollDisabled(dragID != nil)
        }
    }

    private enum CalendarItem: Identifiable, Hashable {
        case calendar(GCalendar)
        case moreHeader
        var id: String {
            switch self {
            case .calendar(let c): return c.id
            case .moreHeader: return "__more__"
            }
        }
    }

    /// Every row has this height, so a drag's distance maps straight to a position.
    private static let rowHeight: CGFloat = 36

    /// The main calendars, the More header, then the More calendars when it's open.
    private var calendarItems: [CalendarItem] {
        store.mainCalendars.map(CalendarItem.calendar) + [.moreHeader]
            + (moreExpanded ? store.moreCalendars.map(CalendarItem.calendar) : [])
    }

    /// The rows as they'd land if the dragged calendar were dropped now.
    private var displayedItems: [CalendarItem] {
        var items = calendarItems
        guard let id = dragID, let from = items.firstIndex(where: { $0.id == id }) else { return items }
        let item = items.remove(at: from)
        items.insert(item, at: dropIndex(from: from, count: items.count + 1))
        return items
    }

    private func dropIndex(from: Int, count: Int) -> Int {
        let steps = Int((dragOffset / Self.rowHeight).rounded())
        // A collapsed More section has nothing below its header, so the last slot is
        // just under the header, which drops the calendar into More.
        return min(max(from + steps, 0), count - 1)
    }

    private func finishDrag(_ id: String) {
        var items = calendarItems
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: from)
        items.insert(item, at: dropIndex(from: from, count: items.count + 1))
        guard let split = items.firstIndex(of: .moreHeader) else { return }
        let ids = items.map(\.id)
        let main = Array(ids[..<split])
        var more = Array(ids[(split + 1)...])
        if !moreExpanded {
            // Calendars already in the closed section stay after one dropped there.
            more += store.moreCalendars.map(\.id)
            if more.contains(id) { moreExpanded = true }
        }
        store.arrangeCalendars(main: main, more: more)
    }

    private var moreHeader: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { moreExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text("MORE")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                if !store.moreCalendars.isEmpty {
                    Text("\(store.moreCalendars.count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(moreExpanded ? 90 : 0))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .frame(height: Self.rowHeight, alignment: .bottom)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.menuDivider)
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More calendars")
        .accessibilityValue(moreExpanded ? "Expanded" : "Collapsed")
    }


    /// How the month grid looks.
    private var viewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionLabel("Month")
                MenuCard {
                    eventFontRow
                    MenuCardDivider()
                    MenuToggleRow(icon: "plus.rectangle", title: "Show + button", isOn: $showNewEventButton)
                    MenuCardDivider()
                    MenuToggleRow(icon: "square.split.2x1", title: "Shade weekends", isOn: $shadeWeekends)
                    MenuCardDivider()
                    weatherRow
                    MenuCardDivider()
                    MenuToggleRow(icon: "sparkles", title: "Holiday art", isOn: $showHolidayArt.animation(.snappy))
                    if showHolidayArt {
                        MenuCardDivider()
                        NavigationLink {
                            HolidayArtPage()
                        } label: {
                            MenuRow(icon: "calendar.badge.checkmark", title: "Holidays",
                                    value: holidayCountText, chevron: true)
                        }
                        .buttonStyle(MenuRowStyle())
                    }
                }
                if showWeather { weatherFooter }

                sectionLabel("Quick calendars")
                MenuCard {
                    MenuToggleRow(icon: "checklist", title: "Quick calendars bar",
                                  isOn: $showQuickCalendars.animation(.snappy))
                    if showQuickCalendars {
                        MenuCardDivider()
                        NavigationLink {
                            QuickCalendarsPage()
                        } label: {
                            MenuRow(icon: "square.grid.2x2", title: "Calendars in bar",
                                    value: "\(quickCount)", chevron: true)
                        }
                        .buttonStyle(MenuRowStyle())
                    }
                }
                MenuFooter("A row of checkboxes above the bottom bar, for turning calendars on and off quickly.")
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
    }

    private var quickCount: Int {
        store.orderedCalendars.filter { store.quickCalendarIDs.contains($0.id) }.count
    }

    /// Sync, maps, backup and the Google account.
    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionLabel("Google Calendar")
                MenuCard {
                    syncRow
                    if !store.syncReport.isEmpty {
                        MenuCardDivider()
                        NavigationLink {
                            syncDetails
                        } label: {
                            MenuRow(icon: "list.bullet.rectangle", title: "Sync details", chevron: true)
                        }
                        .buttonStyle(MenuRowStyle())
                    }
                }
                if let message = store.errorMessage {
                    MenuFooter(message, color: .red)
                }

                sectionLabel("Events")
                MenuCard {
                    mapsAppRow
                }

                sectionLabel("Backup")
                MenuCard {
                    NavigationLink {
                        BackupPage()
                    } label: {
                        MenuRow(icon: "externaldrive", title: "Backup", detail: backupSummary, chevron: true)
                    }
                    .buttonStyle(MenuRowStyle())
                }

                MenuCard {
                    Button {
                        store.clear()
                        auth.signOut()
                        onClose()
                    } label: {
                        MenuRow(icon: "rectangle.portrait.and.arrow.right", title: "Sign out of Google", tint: .red)
                    }
                    .buttonStyle(MenuRowStyle())
                }
                .padding(.top, 24)
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
    }

    private var backupSummary: String {
        if !backup.hasFolder { return "Not set up" }
        if let error = backup.lastError, !error.isEmpty { return "Last backup failed" }
        if let last = backup.lastBackup {
            return "Backed up \(last.formatted(.relative(presentation: .named)))"
        }
        return backup.isEnabled ? "Not backed up yet" : "Daily backups off"
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }

    private var syncRow: some View {
        Button {
            Task {
                syncing = true
                await store.refresh(force: true)
                syncing = false
            }
        } label: {
            MenuRow(icon: "arrow.triangle.2.circlepath", title: "Sync now",
                    detail: store.lastSynced.map { "Last synced \($0.formatted(.relative(presentation: .named)))" },
                    busy: syncing)
        }
        .buttonStyle(MenuRowStyle())
        .disabled(syncing)
    }

    /// Event text size in the month grid. The grid beside the menu updates as it changes.
    private var eventFontRow: some View {
        HStack(spacing: 10) {
            MenuIcon("textformat.size")
            Text("Event text")
                .font(.system(size: 15))
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                fontStepButton("minus", by: -1)
                Text("\(Int(eventFont))")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 22)
                fontStepButton("plus", by: 1)
            }
            .background(Color.menuDivider.opacity(0.6), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Event text size")
            .accessibilityValue("\(Int(eventFont)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: stepFont(by: 1)
                case .decrement: stepFont(by: -1)
                @unknown default: break
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: MenuRow.height)
    }

    @AppStorage(HolidaySettings.hiddenKey) private var hiddenHolidays = ""

    /// How many holidays show art, such as "16 of 18".
    private var holidayCountText: String {
        let hidden = HolidaySettings.hiddenSet(hiddenHolidays)
        let shown = Holiday.catalog.filter { !hidden.contains($0.key) }.count
        return "\(shown) of \(Holiday.catalog.count)"
    }

    /// Faint animated weather in the next two weeks' days, from where the phone is.
    private var weatherRow: some View {
        MenuToggleRow(icon: "cloud.sun", title: "Weather in days", isOn: $showWeather)
            .onChange(of: showWeather) { _, on in
                if on { weather.refreshIfStale(force: true) }
            }
    }

    /// Any weather problem, then where the forecast comes from.
    private var weatherFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let problem = weather.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            weatherSource
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        // A cached Apple forecast has no attribution until this launch asks for it.
        .task { await weather.loadAttributionIfNeeded() }
    }

    /// Where the forecast comes from. Apple Weather requires its mark and a link to its sources.
    @ViewBuilder
    private var weatherSource: some View {
        if weather.source == .apple, let a = weather.attribution {
            HStack(spacing: 8) {
                AsyncImage(url: colorScheme == .dark ? a.darkMark : a.lightMark) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Text("\u{F8FF} Weather").font(.caption)
                }
                .frame(height: 12)
                Link("Data sources", destination: a.legal)
                    .font(.caption)
            }
        } else if weather.source == .openMeteo {
            Text("Forecast from Open-Meteo.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The app a tapped location opens in. Long-pressing a location offers all of them.
    private var mapsAppRow: some View {
        HStack(spacing: 10) {
            MenuIcon("map")
            Text("Open locations in")
                .font(.system(size: 15))
                .lineLimit(1)
            Spacer(minLength: 0)
            Picker("Open locations in", selection: $mapsApp) {
                ForEach(MapsApp.allCases) { app in
                    Text(app.name).tag(app)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(Color.secondary)
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .frame(minHeight: MenuRow.height)
    }

    private func fontStepButton(_ icon: String, by step: Double) -> some View {
        let next = eventFont + step
        return Button {
            stepFont(by: step)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(RowMetrics.eventFontRange.contains(next) ? Color.primary : Color.secondary.opacity(0.5))
        .disabled(!RowMetrics.eventFontRange.contains(next))
    }

    private func stepFont(by step: Double) {
        let next = eventFont + step
        guard RowMetrics.eventFontRange.contains(next) else { return }
        withAnimation(.snappy(duration: 0.2)) { eventFont = next }
    }

    private func calendarRow(_ calendar: GCalendar) -> some View {
        let shown = !store.hiddenCalendarIDs.contains(calendar.id)
        let color = Color(hex: calendar.backgroundHex)
        let dragging = dragID == calendar.id
        let inMore = store.moreCalendarIDs.contains(calendar.id)
        return HStack(spacing: 10) {
            CalendarCheckbox(checked: shown, color: color, checkColor: Color(hex: calendar.foregroundHex))
                .frame(width: 24)
            Text(calendar.name)
                .font(.system(size: 15))
                .foregroundStyle(shown ? Color.primary : Color.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.rowHeight)
        .background {
            if dragging {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.menuBackground)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    .padding(.horizontal, 6)
            }
        }
        .scaleEffect(dragging ? 1.03 : 1)
        // The dragged row follows the finger; the others shuffle to where it would land.
        .offset(y: dragging ? dragOffset - landedShift(for: calendar.id) : 0)
        .zIndex(dragging ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture {
            if shown {
                store.hiddenCalendarIDs.insert(calendar.id)
            } else {
                store.hiddenCalendarIDs.remove(calendar.id)
            }
        }
        .gesture(
            LongPressGesture(minimumDuration: 0.35)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    guard case .second(true, let drag) = value else { return }
                    if dragID == nil {
                        dragID = calendar.id
                        dragMoved = false
                        reordering = true
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    let dy = drag?.translation.height ?? 0
                    if abs(dy) > 6 { dragMoved = true }
                    dragOffset = dy
                }
                .onEnded { value in
                    defer {
                        dragID = nil
                        dragOffset = 0
                        reordering = false
                    }
                    guard case .second(true, _) = value else { return }
                    if dragMoved {
                        withAnimation(.snappy(duration: 0.2)) { finishDrag(calendar.id) }
                    } else {
                        editingCalendarID = calendar.id
                    }
                }
        )
        .popover(isPresented: Binding(
            get: { editingCalendarID == calendar.id },
            set: { if !$0 { editingCalendarID = nil } }
        )) {
            CalendarOptionsView(calendarID: calendar.id, inMore: inMore) {
                editingCalendarID = nil
            }
            .environmentObject(store)
            .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(calendar.name)
        .accessibilityValue(shown ? "Shown" : "Hidden")
        .accessibilityAddTraits(shown ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Options") { editingCalendarID = calendar.id }
        .accessibilityAction(named: inMore ? "Move out of More" : "Move to More") {
            store.moveCalendar(calendar.id, toMore: !inMore)
        }
    }

    /// How far the dragged row's slot has already moved, so its offset only covers the rest.
    private func landedShift(for id: String) -> CGFloat {
        guard let from = calendarItems.firstIndex(where: { $0.id == id }),
              let to = displayedItems.firstIndex(where: { $0.id == id }) else { return 0 }
        return CGFloat(to - from) * Self.rowHeight
    }

    private var syncDetails: some View {
        ScrollView {
            Text(store.syncReport.joined(separator: "\n"))
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .background(Color.menuBackground.ignoresSafeArea())
        .navigationTitle("Sync details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

/// A compact icon-and-title row for the side menu.
struct MenuRow: View {
    static let height: CGFloat = 44

    let icon: String
    let title: String
    /// A second line under the title, such as when something last happened.
    var detail: String? = nil
    /// A short value on the right, before the chevron.
    var value: String? = nil
    var tint: Color = .primary
    var busy = false
    var chevron = false

    var body: some View {
        HStack(spacing: 10) {
            MenuIcon(icon, tint: tint == .primary ? Color.accentColor : tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if busy {
                ProgressView().controlSize(.small)
            } else {
                if let value {
                    Text(value)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, detail == nil ? 0 : 6)
        .frame(minHeight: Self.height)
        .contentShape(Rectangle())
    }
}

/// A row's leading symbol, at a fixed width so titles line up.
struct MenuIcon: View {
    let name: String
    var tint: Color = .accentColor

    init(_ name: String, tint: Color = .accentColor) {
        self.name = name
        self.tint = tint
    }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 24)
    }
}

/// An icon, a title and a switch.
struct MenuToggleRow: View {
    let icon: String
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            MenuIcon(icon)
            Text(title)
                .font(.system(size: 15))
                .lineLimit(1)
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(Color.accentColor)
                .scaleEffect(0.8, anchor: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: MenuRow.height)
        .accessibilityElement(children: .combine)
    }
}

/// A rounded group of rows on the menu's background, like a grouped list.
struct MenuCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .background(Color.menuCard)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
    }
}

/// A hairline between rows in a card, starting under the titles.
struct MenuCardDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.menuDivider)
            .frame(height: 0.5)
            .padding(.leading, 46)
    }
}

/// Small explanatory text under a card.
struct MenuFooter: View {
    let text: String
    var color: Color = .secondary
    init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .padding(.top, 6)
    }
}

/// Which calendars the quick bar lists. Separate from whether they're shown.
struct QuickCalendarsPage: View {
    @EnvironmentObject private var store: EventStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MenuCard {
                    ForEach(Array(store.orderedCalendars.enumerated()), id: \.element.id) { index, calendar in
                        if index > 0 { MenuCardDivider() }
                        row(calendar)
                    }
                }
                MenuFooter("Checked calendars get a checkbox in the bar above the bottom bar.")
            }
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(Color.menuBackground.ignoresSafeArea())
        .navigationTitle("Quick calendars")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func row(_ calendar: GCalendar) -> some View {
        let picked = store.quickCalendarIDs.contains(calendar.id)
        return Button {
            if picked {
                store.quickCalendarIDs.remove(calendar.id)
            } else {
                store.quickCalendarIDs.insert(calendar.id)
            }
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color(hex: calendar.backgroundHex))
                    .frame(width: 10, height: 10)
                    .frame(width: 24)
                Text(calendar.name)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if picked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: MenuRow.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
        .accessibilityLabel(calendar.name)
        .accessibilityValue(picked ? "In quick bar" : "Not in quick bar")
    }
}

/// A switch for each holiday's art.
struct HolidayArtPage: View {
    @AppStorage(HolidaySettings.hiddenKey) private var hiddenHolidays = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MenuCard {
                    ForEach(Array(Holiday.catalog.enumerated()), id: \.element.key) { index, item in
                        if index > 0 { MenuCardDivider() }
                        MenuToggleRow(icon: item.icon, title: item.name, isOn: binding(item.key))
                    }
                }
                MenuFooter("Hanukkah\u{2019}s menorah shows on one day: today during Hanukkah, otherwise its first day before it starts and its last day after.")
                MenuFooter("Easter rabbit: \u{201C}Rabbit\u{201D} by Dakota.Hinkle on Sketchfab, CC BY 4.0.")
            }
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(Color.menuBackground.ignoresSafeArea())
        .navigationTitle("Holiday art")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(
            get: { !HolidaySettings.hiddenSet(hiddenHolidays).contains(key) },
            set: { on in
                var hidden = HolidaySettings.hiddenSet(hiddenHolidays)
                if on { hidden.remove(key) } else { hidden.insert(key) }
                hiddenHolidays = HolidaySettings.stored(hidden)
            }
        )
    }
}

/// The backup folder, daily backups, back up now and restore, on their own page.
struct BackupPage: View {
    var body: some View {
        ScrollView {
            BackupSection()
                .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(Color.menuBackground.ignoresSafeArea())
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

/// Highlights a menu row while it's pressed.
struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.menuDivider.opacity(0.7) : Color.clear)
    }
}

/// A rounded checkbox in the calendar's own color.
struct CalendarCheckbox: View {
    let checked: Bool
    let color: Color
    let checkColor: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(checked ? color : Color.clear)
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(color, lineWidth: 2)
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(checkColor)
            }
        }
        .frame(width: 18, height: 18)
        .animation(.snappy(duration: 0.15), value: checked)
    }
}


/// Options for one calendar, opened by holding its row: an in-app name, a color, and
/// whether it sits in the More section. Neither name nor color changes Google.
private struct CalendarOptionsView: View {
    @EnvironmentObject private var store: EventStore
    let calendarID: String
    let inMore: Bool
    var onDone: () -> Void
    @State private var name = ""
    @State private var customColor: Color = .blue

    /// Google Calendar's own calendar colors.
    private static let swatches = [
        "#d50000", "#e67c73", "#f4511e", "#ef6c00", "#f09300", "#f6bf26",
        "#e4c441", "#c0ca33", "#7cb342", "#33b679", "#0b8043", "#009688",
        "#039be5", "#4285f4", "#3f51b5", "#7986cb", "#b39ddb", "#9e69af",
        "#8e24aa", "#ad1457", "#d81b60", "#795548", "#a79b8e", "#616161",
    ]

    private var calendar: GCalendar? { store.calendars.first { $0.id == calendarID } }
    private var googleName: String { store.googleName(of: calendarID) ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                label("Name in this app")
                HStack(spacing: 8) {
                    TextField(googleName, text: $name)
                        .font(.system(size: 15))
                        .textFieldStyle(.plain)
                        .submitLabel(.done)
                        .onSubmit(saveName)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(Color.menuDivider.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    if store.calendarNames[calendarID] != nil {
                        Button("Reset") {
                            name = googleName
                            store.setCustomName(nil, for: calendarID)
                        }
                        .font(.system(size: 13, weight: .medium))
                    }
                }
                if store.calendarNames[calendarID] != nil, !googleName.isEmpty {
                    Text("In Google: \(googleName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    label("Color")
                    Spacer()
                    if store.calendarColors[calendarID] != nil {
                        Button("Reset") { store.setCustomColor(nil, for: calendarID) }
                            .font(.system(size: 13, weight: .medium))
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 8), count: 6), spacing: 8) {
                    ForEach(Self.swatches, id: \.self) { hex in
                        let selected = calendar?.backgroundHex.lowercased() == hex
                        Button {
                            store.setCustomColor(hex, for: calendarID)
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 26, height: 26)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundStyle(Color(hex: UIColor.readableTextHex(on: hex)))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Color \(hex)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                ColorPicker(selection: Binding(
                    get: { customColor },
                    set: { new in
                        customColor = new
                        store.setCustomColor(UIColor(new).hexString, for: calendarID)
                    }
                ), supportsOpacity: false) {
                    Text("Other color")
                        .font(.system(size: 14))
                }
            }

            Divider()

            Button {
                store.moveCalendar(calendarID, toMore: !inMore)
                onDone()
            } label: {
                Label(inMore ? "Move out of More" : "Move to More",
                      systemImage: inMore ? "arrow.up.to.line" : "arrow.down.to.line")
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
        .padding(16)
        .frame(width: 260)
        .onAppear {
            name = calendar?.name ?? ""
            if let hex = calendar?.backgroundHex { customColor = Color(hex: hex) }
        }
        .onDisappear(perform: saveName)
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    private func saveName() {
        store.setCustomName(name, for: calendarID)
    }
}
