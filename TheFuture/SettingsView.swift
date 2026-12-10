import SwiftUI

/// Sync, calendar visibility and sign-out, shown in the side menu.
struct SettingsView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth
    var onClose: () -> Void = {}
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

    /// Calendars, in the order Sam sets. Hold and drag a row to move it, including
    /// past the More header into the collapsible section below it.
    private var calendarsTab: some View {
        List {
            ForEach(calendarItems) { item in
                Group {
                    switch item {
                    case .calendar(let calendar):
                        calendarRow(calendar)
                    case .moreHeader:
                        moreHeader
                            .moveDisabled(true)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .onMove(perform: moveCalendars)

            Text("Hold and drag a calendar to reorder it, or drop it under More to tuck it away.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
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

    /// The main calendars, the More header, then the More calendars when it's open.
    private var calendarItems: [CalendarItem] {
        store.mainCalendars.map(CalendarItem.calendar) + [.moreHeader]
            + (moreExpanded ? store.moreCalendars.map(CalendarItem.calendar) : [])
    }

    private func moveCalendars(from source: IndexSet, to destination: Int) {
        var items = calendarItems
        items.move(fromOffsets: source, toOffset: destination)
        guard let split = items.firstIndex(of: .moreHeader) else { return }
        let ids = items.map(\.id)
        let main = Array(ids[..<split])
        var more = Array(ids[(split + 1)...])
        if !moreExpanded {
            // Calendars that were hidden in the closed section stay after any dropped there.
            more += store.moreCalendars.map(\.id)
            if more.count > store.moreCalendars.count {
                withAnimation(.snappy) { moreExpanded = true }
            }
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
            .padding(.top, 14)
            .padding(.bottom, 4)
            .frame(minHeight: 34, alignment: .bottom)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.menuDivider)
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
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

                sectionLabel("Events")
                mapsAppRow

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
        return Button {
            if shown {
                store.hiddenCalendarIDs.insert(calendar.id)
            } else {
                store.hiddenCalendarIDs.remove(calendar.id)
            }
        } label: {
            HStack(spacing: 10) {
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
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
        .accessibilityLabel(calendar.name)
        .accessibilityValue(shown ? "Shown" : "Hidden")
        .accessibilityAddTraits(shown ? .isSelected : [])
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
private struct MenuRow: View {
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
private struct MenuRowStyle: ButtonStyle {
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
