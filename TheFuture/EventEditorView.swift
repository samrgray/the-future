import SwiftUI
import UIKit

/// Creates a new event, or edits or deletes an existing one.
struct EventEditorView: View {
    /// Nil when creating.
    let event: CalendarEvent?
    /// Called with the saved event, or nil if it can't be shown any more
    /// (a reloaded series where the occurrence moved).
    var onSaved: (CalendarEvent?) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @EnvironmentObject private var store: EventStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: EventDraft
    @State private var originalDraft: EventDraft?
    /// For an occurrence: whether its series' rule has been loaded, and where the series begins.
    @State private var seriesLoaded = false
    @State private var seriesStart: Date?
    @State private var seriesLoadFailed = false

    @State private var saving = false
    @State private var errorMessage: String?
    @State private var confirmingDelete = false
    @State private var choosingSaveScope = false
    @FocusState private var titleFocused: Bool
    @FocusState private var locationFocused: Bool
    /// Places matching what's typed in the location field.
    @StateObject private var places = LocationSuggester()
    /// The location last filled from a suggestion, so picking one doesn't
    /// immediately look it up again.
    @State private var pickedLocation: String?
    /// The live time shown over the form while a time is being dragged.
    @State private var timeScrub = TimeScrubState()
    /// Linked: changing the start moves the end too, keeping the duration.
    /// Unlinked: start and end change independently.
    @State private var durationLinked = true
    /// While the duration is being dragged: its length in minutes when the drag began.
    @State private var durationDrag: Int?
    /// Email guests about this save (invitations, changes, cancellations).
    @State private var notifyGuests = true

    /// New event on `day`.
    init(newOn day: Date, calendarID: String, onSaved: @escaping (CalendarEvent?) -> Void = { _ in }) {
        event = nil
        _originalDraft = State(initialValue: nil)
        _draft = State(initialValue: .new(on: day, calendarID: calendarID))
        self.onSaved = onSaved
    }

    /// Edit `event`.
    init(editing event: CalendarEvent, onSaved: @escaping (CalendarEvent?) -> Void, onDeleted: @escaping () -> Void) {
        self.event = event
        let draft = EventDraft(event: event)
        _originalDraft = State(initialValue: draft)
        _draft = State(initialValue: draft)
        self.onSaved = onSaved
        self.onDeleted = onDeleted
    }

    private var isEditing: Bool { event != nil }
    /// A Google series occurrence.
    private var isRecurring: Bool { event?.isRecurring == true }
    /// An occurrence the app generated from its own rule.
    private var isGenerated: Bool { event?.isGenerated == true }
    private var isSeries: Bool { isRecurring || isGenerated }
    /// Switching a Google series to a rule only the app can run, or back.
    private var changesKindOfSeries: Bool {
        guard isSeries, repeatChanged else { return false }
        return (draft.recurrence?.isAppGenerated ?? false) != isGenerated
    }
    /// Dragging can set the end before the start; it shows red and can't save.
    private var endsBeforeStart: Bool { !draft.isAllDay && draft.end < draft.start }
    private var hasChanges: Bool { originalDraft.map { $0 != draft } ?? true }
    private var calendarChanged: Bool { event.map { $0.calendarID != draft.calendarID } ?? false }
    private var repeatChanged: Bool { originalDraft.map { $0.recurrence != draft.recurrence } ?? false }
    /// Changes that can only apply to a whole series.
    private var seriesOnlyChange: Bool { calendarChanged || isSeries && repeatChanged }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        titleRow
                        PaneHairline()
                        locationRow
                        PaneHairline()
                        timeRows
                        PaneHairline()
                        repeatRows
                        PaneHairline()
                        calendarRows
                    }
                    if draft.recurrence?.isAppGenerated != true {
                        PaneHairline()
                        GuestsSection(draft: $draft, notifyGuests: $notifyGuests, hadGuests: !(originalDraft?.guests.isEmpty ?? true))
                    }
                    PaneHairline()
                    PaneRow(icon: "text.alignleft") {
                        TextField("Notes", text: $draft.notes, axis: .vertical)
                            .lineLimit(1...12)
                    }
                    .padding(.vertical, Self.rowPadding)
                    if isEditing {
                        PaneHairline()
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            PaneRow(icon: "trash", iconColor: .red) {
                                Text("Delete Event")
                                    .foregroundStyle(Color.red)
                            }
                            .padding(.vertical, Self.rowPadding)
                        }
                        .buttonStyle(PanePlainButtonStyle())
                        .disabled(saving)
                    }
                }
                .font(.system(size: 15))
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.paneBackground)
            .safeAreaInset(edge: .top, spacing: 0) { editorHeader }
            .toolbar(.hidden, for: .navigationBar)
            .scrollDisabled(timeScrub.isDragging || durationDrag != nil)
            .overlay(alignment: .top) {
                ZonedTimeScrubOverlay(state: timeScrub, startZone: draft.startZone, endZone: draft.endZone)
            }
            .animation(.easeOut(duration: 0.15), value: timeScrub.isShown)
            .confirmationDialog(
                isSeries ? "This is a repeating event." : "Delete this event?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                if isSeries {
                    Button("Delete This Event Only", role: .destructive) {
                        Task { await delete(.thisEvent) }
                    }
                    Button("Delete All Future Events", role: .destructive) {
                        Task { await delete(.future) }
                    }
                    Button("Delete All Events", role: .destructive) {
                        Task { await delete(.all) }
                    }
                } else {
                    Button("Delete Event", role: .destructive) {
                        Task { await delete(.thisEvent) }
                    }
                }
            } message: {
                Text("It will be removed from Google Calendar.")
            }
            .confirmationDialog(
                "This is a repeating event.",
                isPresented: $choosingSaveScope,
                titleVisibility: .visible
            ) {
                if !seriesOnlyChange {
                    Button("Save for This Event Only") {
                        Task { await save(.thisEvent) }
                    }
                }
                Button("Save for Future Events") {
                    Task { await save(.future) }
                }
                // An app-generated series only changes from here on, since past
                // dates aren't made again; so does switching kinds of series.
                if !isGenerated && !changesKindOfSeries {
                    Button("Save for All Events") {
                        Task { await save(.all) }
                    }
                }
            } message: {
                Text(calendarChanged
                     ? "Moving it to another calendar can’t apply to this event alone."
                     : repeatChanged
                     ? "A new repeat applies from this event on, or to the whole series."
                     : "Changes to the time keep each event on its own day.")
            }
            .alert(
                "Couldn’t save to Google Calendar",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .interactiveDismissDisabled(hasChanges && isEditing || saving)
            .onAppear {
                if !isEditing { titleFocused = true }
            }
            .task { await loadSeries() }
        }
        // A solid sheet the same color as the pane, not the system's glass.
        .presentationBackground(Color.paneBackground)
    }

    private static let rowPadding: CGFloat = 10

    /// Cancel, the title, and Save, as plain text on the sheet's own background.
    private var editorHeader: some View {
        ZStack {
            Text(isEditing ? "Edit Event" : "New Event")
                .font(.system(size: 16, weight: .semibold))
            HStack {
                Button {
                    dismiss()
                } label: {
                    Text("Cancel")
                        .foregroundStyle(Color.dimmedText)
                        .padding(.vertical, 8)
                }
                .buttonStyle(PanePlainButtonStyle())
                Spacer()
                if saving {
                    ProgressView()
                } else {
                    Button {
                        if isSeries {
                            choosingSaveScope = true
                        } else {
                            Task { await save(.thisEvent) }
                        }
                    } label: {
                        Text(isEditing ? "Save" : "Add")
                            .fontWeight(.semibold)
                            .foregroundStyle(canSave ? Color.primary : Color.faded(.label, by: 0.7))
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(PanePlainButtonStyle())
                    .disabled(!canSave)
                }
            }
        }
        .font(.system(size: 16))
        .padding(.horizontal, PaneMetrics.margin)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(Color.paneBackground)
    }

    private var canSave: Bool { hasChanges && !endsBeforeStart }

    /// The title, with the event's color in the icon column.
    private var titleRow: some View {
        HStack(alignment: .center, spacing: PaneMetrics.iconGap) {
            Circle()
                .fill(Color(hex: draftColorHex))
                .frame(width: 11, height: 11)
                .frame(width: PaneMetrics.iconWidth)
            TextField("Title", text: $draft.title, axis: .vertical)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1...3)
                .focused($titleFocused)
                .submitLabel(.done)
                .onChange(of: draft.title) { _, text in
                    // A vertical field takes Return as a new line; treat it as Done.
                    if text.contains("\n") {
                        draft.title = text.replacingOccurrences(of: "\n", with: "")
                        titleFocused = false
                    }
                }
        }
        .padding(.horizontal, PaneMetrics.margin)
        .padding(.vertical, 12)
    }

    private var calendarHex: String {
        store.writableCalendars.first { $0.id == draft.calendarID }?.backgroundHex ?? "#4285f4"
    }

    private var draftColorHex: String {
        GoogleEventColor.with(id: draft.colorID)?.hex ?? calendarHex
    }

    private var locationRow: some View {
        PaneRow(icon: "mappin.and.ellipse") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Location", text: $draft.location)
                    .focused($locationFocused)
                    .submitLabel(.done)
                    .onChange(of: draft.location) { _, text in
                        if text == pickedLocation { return }
                        pickedLocation = nil
                        if locationFocused { places.search(text) }
                    }
                    .onChange(of: locationFocused) { _, focused in
                        if focused {
                            places.startNearby()
                            if pickedLocation == nil { places.search(draft.location) }
                        } else {
                            places.clear()
                        }
                    }
                if locationFocused && !places.suggestions.isEmpty {
                    PlaceSuggestionRows(suggestions: places.suggestions) { place in
                        pickedLocation = place.locationText
                        draft.location = place.locationText
                        places.clear()
                        locationFocused = false
                    }
                }
            }
        }
        .padding(.vertical, Self.rowPadding)
    }

    /// All day, then Starts and Ends: the label on top, then the date and time from the
    /// left, so the time field sits near the middle of the screen with room to drag
    /// either way. Then the time zone.
    private var timeRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneRow(icon: "clock") {
                Toggle("All day", isOn: Binding(
                    get: { draft.isAllDay },
                    set: { draft.setAllDay($0) }
                ))
            }
            .padding(.vertical, 6)

            PaneRow(icon: nil) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Starts")
                        .foregroundStyle(Color.dimmedText)
                    HStack(spacing: 6) {
                        DatePicker("Starts", selection: Binding(
                            get: { draft.start },
                            set: { draft.moveStart(to: Self.date($0, keepingTimeOf: draft.start, in: draft.startZone), keepingDuration: durationLinked) }
                        ), displayedComponents: [.date])
                        .labelsHidden()
                        if !draft.isAllDay {
                            DragTimeField(label: "Starts", time: draft.start, onChange: { draft.moveStart(to: $0, keepingDuration: durationLinked) }, scrub: timeScrub)
                        }
                    }
                }
                .environment(\.timeZone, draft.isAllDay ? .current : draft.startZone)
            }
            .padding(.top, 4)

            PaneRow(icon: nil) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ends")
                        .foregroundStyle(Color.dimmedText)
                    HStack(spacing: 6) {
                        DatePicker("Ends", selection: Binding(
                            get: { draft.end },
                            set: { draft.end = Self.date($0, keepingTimeOf: draft.end, in: draft.endZone) }
                        ), in: Self.startOfDay(draft.start, in: draft.endZone)..., displayedComponents: [.date])
                        .labelsHidden()
                        if !draft.isAllDay {
                            DragTimeField(label: "Ends", time: draft.end, isInvalid: endsBeforeStart, onChange: { draft.end = $0 }, scrub: timeScrub)
                                // The duration and its link sit on the "Ends" line,
                                // centered over the time fields, without taking any
                                // room of their own.
                                .overlay(alignment: .top) {
                                    durationRow
                                        .fixedSize()
                                        .frame(height: Self.durationHeight)
                                        .offset(y: -(Self.durationHeight + 8))
                                }
                        }
                    }
                }
                .environment(\.timeZone, draft.isAllDay ? .current : draft.endZone)
            }
            .padding(.top, 10)
            .padding(.bottom, draft.isAllDay ? Self.rowPadding : 4)

            if !draft.isAllDay {
                NavigationLink {
                    TimeZoneOptionsView(draft: $draft)
                } label: {
                    PaneRow(icon: "globe") {
                        HStack {
                            Text("Time zone")
                                .foregroundStyle(Color.primary)
                            Spacer(minLength: 12)
                            PaneValue(text: draft.isFloating ? "Floating" : TimeZoneNames.summary(start: draft.startZone, end: draft.endZone, at: draft.start))
                        }
                    }
                    .padding(.vertical, Self.rowPadding)
                }
                .buttonStyle(PanePlainButtonStyle())
            }
        }
    }

    private var repeatRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneRow(icon: "arrow.triangle.2.circlepath") {
                if isSeries && !seriesLoaded {
                    HStack {
                        Text("Repeat")
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                } else if draft.recurrenceUnreadable || seriesLoadFailed {
                    HStack {
                        Text("Repeat")
                        Spacer()
                        Text(seriesLoadFailed ? "Couldn’t load" : "Custom")
                            .foregroundStyle(Color.dimmedText)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        NavigationLink {
                            RepeatOptionsView(recurrence: $draft.recurrence, start: draft.start, allowsNever: !isSeries)
                        } label: {
                            HStack {
                                Text("Repeat")
                                    .foregroundStyle(Color.primary)
                                Spacer(minLength: 12)
                                PaneValue(text: draft.recurrence?.summary(start: draft.start) ?? "Never")
                            }
                        }
                        .buttonStyle(PanePlainButtonStyle())
                        if let recurrence = Binding($draft.recurrence) {
                            EndRepeatRows(recurrence: recurrence, start: draft.start, earliest: seriesStart)
                        }
                    }
                }
            }
            .padding(.vertical, Self.rowPadding)
            if let note = repeatNote {
                PaneCaption(note)
                    .padding(.top, -4)
                    .padding(.bottom, Self.rowPadding)
            }
        }
    }

    private var repeatNote: String? {
        if seriesLoadFailed {
            return "Couldn’t load how this series repeats. Other changes still save."
        } else if draft.recurrenceUnreadable {
            return "This series repeats in a way the app can’t edit yet. Change it in Google Calendar."
        } else if isSeries && seriesLoaded {
            return isGenerated
                ? "The app makes these dates as single events in Google. A new repeat applies from this event on."
                : "A new repeat applies from this event on, or to the whole series."
        } else if draft.recurrence?.isAppGenerated == true {
            return "The app will make these dates as single events in Google and keep them up to date."
        } else if !isSeries, let first = draft.firstOccurrenceIfMoved {
            return "Starts \(first.formatted(.dateTime.weekday(.wide).month(.wide).day())), the first day that fits."
        }
        return nil
    }

    /// The calendar, from a menu, and the event's own color.
    private var calendarRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneRow(icon: "calendar") {
                Menu {
                    Picker("Calendar", selection: $draft.calendarID) {
                        ForEach(store.writableCalendars) { calendar in
                            Label {
                                Text(calendar.name)
                            } icon: {
                                Image(systemName: "circle.fill")
                                    .foregroundStyle(Color(hex: calendar.backgroundHex))
                            }
                            .tag(calendar.id)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: calendarHex))
                            .frame(width: 9, height: 9)
                        Text(store.writableCalendars.first { $0.id == draft.calendarID }?.name ?? "Calendar")
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.faded(.label, by: 0.65))
                    }
                    .contentShape(Rectangle())
                }
            }
            .padding(.top, Self.rowPadding)
            .padding(.bottom, 4)
            PaneRow(icon: "paintpalette", alignment: .center) {
                EventColorPicker(colorID: $draft.colorID, calendarHex: calendarHex)
            }
            .padding(.bottom, 4)
            if isRecurring {
                PaneCaption(calendarChanged
                    ? "This is a repeating event. Moving it to another calendar moves the whole series."
                    : "This is a repeating event. When you save, you’ll choose whether changes apply to this event only or to all events in the series.")
                    .padding(.bottom, Self.rowPadding)
            }
        }
    }

    /// The event's length, with a link that keeps it when the start moves.
    private var durationRow: some View {
        HStack(spacing: 6) {
            Text(Self.durationText(from: draft.start, to: draft.end))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(endsBeforeStart ? Color.red : durationDrag != nil ? Color.primary : Color.secondary)
                .padding(.vertical, 4)
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
                .highPriorityGesture(durationDragGesture)
                .accessibilityAdjustableAction { direction in
                    setDuration(Self.duration(stepping: currentDurationMinutes, by: direction == .increment ? 1 : -1))
                }
            Button {
                durationLinked.toggle()
            } label: {
                Image(systemName: "link")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(durationLinked ? Color.accentColor : Color.secondary)
                    .overlay {
                        if !durationLinked {
                            // A slash through the link while unlinked.
                            Capsule()
                                .fill(Color.secondary)
                                .frame(width: 2, height: 20)
                                .rotationEffect(.degrees(45))
                        }
                    }
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(durationLinked ? "Duration linked" : "Duration unlinked")
            .accessibilityHint("Toggles whether changing the start moves the end")
        }
    }

    /// The height of the "Ends" label's line, which the duration shares.
    private static let durationHeight: CGFloat = 22

    private var currentDurationMinutes: Int {
        Int((draft.end.timeIntervalSince(draft.start) / 60).rounded())
    }

    /// Dragging the duration up or down changes it, and so the end, in
    /// 15-minute steps (up is longer, like the minutes), snapping to multiples
    /// of 15. The form doesn't scroll while it's dragged.
    private var durationDragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if durationDrag == nil { durationDrag = currentDurationMinutes }
                guard let base = durationDrag else { return }
                let steps = Int((-value.translation.height / Self.durationStepPoints).rounded(.towardZero))
                let target = Self.duration(stepping: base, by: steps)
                if target != currentDurationMinutes {
                    setDuration(target)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { _ in durationDrag = nil }
    }

    /// Points of drag per 15-minute step.
    private static let durationStepPoints: CGFloat = 18
    private static let durationStepMinutes = 15

    /// `minutes` moved `steps` multiples of 15 up or down, snapping to multiples of 15.
    private static func duration(stepping minutes: Int, by steps: Int) -> Int {
        guard steps != 0 else { return minutes }
        let q = Double(minutes) / Double(durationStepMinutes)
        let n = steps > 0 ? q.rounded(.down) + Double(steps) : q.rounded(.up) + Double(steps)
        let result = Int(n) * durationStepMinutes
        return minutes >= 0 ? max(0, result) : result
    }

    private func setDuration(_ minutes: Int) {
        draft.end = draft.start.addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// "1 hr 30 min", "45 min", "2 days 1 hr"; negative when the end is before the start.
    private static func durationText(from start: Date, to end: Date) -> String {
        let totalMinutes = Int((end.timeIntervalSince(start) / 60).rounded())
        let sign = totalMinutes < 0 ? "−" : ""
        var minutes = abs(totalMinutes)
        let days = minutes / (24 * 60)
        minutes -= days * 24 * 60
        let hours = minutes / 60
        minutes -= hours * 60
        var parts: [String] = []
        if days > 0 { parts.append(days == 1 ? "1 day" : "\(days) days") }
        if hours > 0 { parts.append("\(hours) hr") }
        if minutes > 0 || parts.isEmpty { parts.append("\(minutes) min") }
        return sign + parts.joined(separator: " ")
    }

    /// `day`'s date with the hour and minute of `time`, since the date pickers
    /// only show dates. Both are read on `zone`'s clock, as the pickers show them.
    private static func date(_ day: Date, keepingTimeOf time: Date, in zone: TimeZone) -> Date {
        var cal = Calendar.current
        cal.timeZone = zone
        let parts = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day) ?? day
    }

    private static func startOfDay(_ date: Date, in zone: TimeZone) -> Date {
        var cal = Calendar.current
        cal.timeZone = zone
        return cal.startOfDay(for: date)
    }

    /// Whether Google should email guests about a save or delete.
    private var sendUpdates: String? {
        let hasGuests = !draft.guests.isEmpty || !(originalDraft?.guests.isEmpty ?? true)
        guard hasGuests else { return nil }
        return notifyGuests ? "all" : "none"
    }

    /// Which occurrences of a repeating event a save or delete applies to.
    private enum Scope { case thisEvent, future, all }

    private func save(_ scope: Scope) async {
        saving = true
        defer { saving = false }
        do {
            if try await saveAppGenerated(scope) {
                await store.refresh(force: true)
                onSaved(nil)
            } else if scope == .all, let event, let originalDraft {
                onSaved(try await store.saveSeries(draft, occurrence: event, originalDraft: originalDraft, sendUpdates: sendUpdates))
            } else if scope == .future, let event, let originalDraft {
                onSaved(try await store.saveFollowing(draft, occurrence: event, originalDraft: originalDraft, sendUpdates: sendUpdates))
            } else {
                var single = draft
                // A single occurrence can't move calendars on its own.
                if let event, event.isRecurring {
                    single.calendarID = event.calendarID
                    single.recurrence = originalDraft?.recurrence
                }
                onSaved(try await store.save(single, original: event, originalDraft: originalDraft, sendUpdates: sendUpdates))
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Saves anything involving a series the app generates. Returns false
    /// when the save is an ordinary Google one.
    private func saveAppGenerated(_ scope: Scope) async throws -> Bool {
        let wantsRule = draft.recurrence?.isAppGenerated == true
        guard let event else {
            // A new event.
            guard wantsRule, let recurrence = draft.recurrence else { return false }
            try await store.rules.create(draft, recurrence: recurrence)
            return true
        }
        if event.isGenerated {
            guard scope != .thisEvent else { return false }
            if let googleSeries = try await store.rules.editFuture(draft, occurrence: event) {
                _ = try await store.save(googleSeries, original: nil, originalDraft: nil)
            }
            return true
        }
        guard wantsRule, repeatChanged, let recurrence = draft.recurrence else { return false }
        // A one-off or a Google series becoming app-generated, from this event on.
        if event.isRecurring {
            try await store.deleteFollowing(event)
        } else {
            try await store.delete(event)
        }
        try await store.rules.create(draft, recurrence: recurrence)
        return true
    }

    /// Occurrences don't carry the series' rule, so fetch it to show and edit.
    private func loadSeries() async {
        guard let event, event.isGenerated || event.isRecurring, !seriesLoaded else { return }
        defer { seriesLoaded = true }
        if let ruleID = event.ruleID {
            do {
                guard let rule = try await store.rules.rule(id: ruleID) else {
                    seriesLoadFailed = true
                    return
                }
                draft.recurrence = rule.recurrence
                originalDraft?.recurrence = rule.recurrence
                seriesStart = rule.start
            } catch {
                seriesLoadFailed = true
            }
            return
        }
        do {
            guard let series = try await store.series(of: event) else { return }
            let seriesDraft = EventDraft(event: series)
            // Parsed against the series' own start, where its weekday and day of month come from.
            draft.recurrence = seriesDraft.recurrence
            draft.recurrenceExtras = seriesDraft.recurrenceExtras
            draft.recurrenceUnreadable = seriesDraft.recurrenceUnreadable
            originalDraft?.recurrence = seriesDraft.recurrence
            originalDraft?.recurrenceExtras = seriesDraft.recurrenceExtras
            originalDraft?.recurrenceUnreadable = seriesDraft.recurrenceUnreadable
            seriesStart = series.start
        } catch {
            seriesLoadFailed = true
        }
    }

    private func delete(_ scope: Scope) async {
        guard let event else { return }
        saving = true
        defer { saving = false }
        do {
            if let ruleID = event.ruleID, scope != .thisEvent {
                if scope == .all {
                    try await store.rules.deleteRule(id: ruleID)
                } else {
                    let slot = event.ruleSlot.flatMap(SmartRules.day) ?? event.start
                    try await store.rules.endRule(id: ruleID, before: slot)
                }
                await store.refresh(force: true)
            } else {
                switch scope {
                case .all: try await store.deleteSeries(of: event, sendUpdates: sendUpdates)
                case .future: try await store.deleteFollowing(event, sendUpdates: sendUpdates)
                case .thisEvent: try await store.delete(event, sendUpdates: sendUpdates)
                }
            }
            onDeleted()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
