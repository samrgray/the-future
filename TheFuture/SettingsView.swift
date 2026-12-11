import SwiftUI

/// Sync, calendar visibility and sign-out, shown in the side menu.
struct SettingsView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth
    @EnvironmentObject private var weather: WeatherStore
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WeatherSettings.enabledKey) private var showWeather = true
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
    @AppStorage(MapsApp.storageKey) private var mapsApp: MapsApp = .apple

    @AppStorage(BottomBarSettings.showQuickCalendarsKey) private var showQuickCalendars = false
    @AppStorage("sideMenuTab") private var tab: MenuTab = .calendars
    @AppStorage("moreCalendarsExpanded") private var moreExpanded = false

    enum MenuTab: String, CaseIterable, Identifiable {
        case calendars, settings
        var id: String { rawValue }
        var title: String { self == .calendars ? "Calendars" : "Settings" }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                switch tab {
                case .calendars: calendarsTab
                case .settings: settingsTab
                }
            }
            .background(Color.menuBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Tabs

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(MenuTab.allCases) { item in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { tab = item }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(tab == item ? Color.primary : Color.secondary)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background {
                                if tab == item {
                                    Capsule()
                                        .fill(Color(uiColor: .systemBackground))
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

            Spacer(minLength: 0)
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.menuDivider.opacity(0.6), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close menu")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    @Namespace private var tabSpace

    /// Calendars, in the order Sam sets. Hold a row and drag to move it, including past
    /// the More header into the collapsible section below. Hold without moving for options.
    private var calendarsTab: some View {
        let items = displayedItems
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    switch item {
                    case .calendar(let calendar):
                        calendarRow(calendar)
                    case .moreHeader:
                        moreHeader
                    }
                }

                Text("Hold and drag a calendar to reorder it, or drop it under More to tuck it away. Hold without moving for more options.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 24)
            }
            .animation(.snappy(duration: 0.2), value: items.map(\.id))
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(dragID != nil)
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

    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionLabel("Sync")
                syncRow
                if !store.syncReport.isEmpty {
                    NavigationLink {
                        syncDetails
                    } label: {
                        MenuRow(icon: "list.bullet.rectangle", title: "Sync details", chevron: true)
                    }
                    .buttonStyle(MenuRowStyle())
                }
                syncStatus

                sectionLabel("Month view")
                eventFontRow
                newEventButtonRow
                quickCalendarsRow
                if showQuickCalendars {
                    quickCalendarPicker
                }
                weatherRow

                sectionLabel("Events")
                mapsAppRow

                sectionLabel("Backup")
                BackupSection()

                Rectangle()
                    .fill(Color.menuDivider)
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 6)

                Button {
                    store.clear()
                    auth.signOut()
                    onClose()
                } label: {
                    MenuRow(icon: "rectangle.portrait.and.arrow.right", title: "Sign out of Google", tint: .red)
                }
                .buttonStyle(MenuRowStyle())
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    /// Turns on a bar of chosen calendars below the month, each with a checkbox.
    private var quickCalendarsRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "checklist")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            Text("Quick calendars bar")
                .font(.system(size: 15))
            Spacer(minLength: 0)
            Toggle("Quick calendars bar", isOn: $showQuickCalendars.animation(.snappy))
                .labelsHidden()
                .tint(Color.accentColor)
                .scaleEffect(0.8, anchor: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    /// Which calendars the quick bar lists. Separate from whether they're shown.
    private var quickCalendarPicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose the calendars to list in the bar:")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 44)
                .padding(.trailing, 16)
                .padding(.vertical, 4)
            ForEach(store.orderedCalendars) { calendar in
                let picked = store.quickCalendarIDs.contains(calendar.id)
                Button {
                    if picked {
                        store.quickCalendarIDs.remove(calendar.id)
                    } else {
                        store.quickCalendarIDs.insert(calendar.id)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundStyle(picked ? Color.accentColor : Color.secondary)
                            .frame(width: 24)
                        Circle()
                            .fill(Color(hex: calendar.backgroundHex))
                            .frame(width: 8, height: 8)
                        Text(calendar.name)
                            .font(.system(size: 14))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 34)
                    .padding(.trailing, 16)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MenuRowStyle())
                .accessibilityLabel(calendar.name)
                .accessibilityValue(picked ? "In quick bar" : "Not in quick bar")
            }
        }
        .transition(.opacity)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 4)
    }

    private var syncRow: some View {
        Button {
            Task {
                syncing = true
                await store.refresh(force: true)
                syncing = false
            }
        } label: {
            MenuRow(icon: "arrow.triangle.2.circlepath", title: "Sync with Google Calendar", busy: syncing)
        }
        .buttonStyle(MenuRowStyle())
        .disabled(syncing)
    }

    @ViewBuilder
    private var syncStatus: some View {
        if let message = store.errorMessage {
            statusText(message).foregroundStyle(.red)
        } else if let last = store.lastSynced {
            statusText("Last synced \(last.formatted(.relative(presentation: .named))).")
                .foregroundStyle(.secondary)
        }
    }

    private func statusText(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .padding(.leading, 44)
            .padding(.trailing, 16)
            .padding(.top, 2)
    }

    /// Event text size in the month grid. The grid beside the menu updates as it changes.
    private var eventFontRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "textformat.size")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            Text("Event text")
                .font(.system(size: 15))
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                fontStepButton("minus", by: -1)
                Text("\(Int(eventFont))")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 26)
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
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
    }

    /// Faint animated weather in the next two weeks' days, from where the phone is.
    private var weatherRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "cloud.sun")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                Text("Weather in days")
                    .font(.system(size: 15))
                Spacer(minLength: 0)
                Toggle("Weather in days", isOn: $showWeather)
                    .labelsHidden()
                    .tint(Color.accentColor)
                    .scaleEffect(0.8, anchor: .trailing)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .accessibilityElement(children: .combine)
            if showWeather, let problem = weather.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 50)
                    .padding(.trailing, 16)
                    .padding(.bottom, 4)
            }
            if showWeather {
                weatherSource
                    .padding(.leading, 50)
                    .padding(.trailing, 16)
                    .padding(.bottom, 6)
            }
        }
        .onChange(of: showWeather) { _, on in
            if on { weather.refreshIfStale(force: true) }
        }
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

    /// Whether the bottom bar has a + button. Holding a day starts a new event either way.
    private var newEventButtonRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.rectangle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            Text("Show + button")
                .font(.system(size: 15))
            Spacer(minLength: 0)
            Toggle("Show + button", isOn: $showNewEventButton)
                .labelsHidden()
                .tint(Color.accentColor)
                .scaleEffect(0.8, anchor: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    /// The app a tapped location opens in. Long-pressing a location offers all of them.
    private var mapsAppRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "map")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            Text("Open locations in")
                .font(.system(size: 15))
            Spacer(minLength: 0)
            Picker("Open locations in", selection: $mapsApp) {
                ForEach(MapsApp.allCases) { app in
                    Text(app.name).tag(app)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(Color.primary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
    }

    private func fontStepButton(_ icon: String, by step: Double) -> some View {
        let next = eventFont + step
        return Button {
            stepFont(by: step)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 26)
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
    let icon: String
    let title: String
    var tint: Color = .primary
    var busy = false
    var chevron = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint == .primary ? Color.accentColor : tint)
                .frame(width: 24)
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .lineLimit(1)
            Spacer(minLength: 0)
            if busy {
                ProgressView().controlSize(.small)
            } else if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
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
