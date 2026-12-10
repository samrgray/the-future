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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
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

                        sectionLabel("Events")
                        mapsAppRow

                        sectionLabel("Calendars")
                        ForEach(store.calendars) { calendar in
                            calendarRow(calendar)
                        }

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
            .background(Color.menuBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var header: some View {
        HStack {
            Text("Settings")
                .font(.system(size: 22, weight: .bold, design: .rounded))
            Spacer()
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
        .padding(.bottom, 4)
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
private struct CalendarCheckbox: View {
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
