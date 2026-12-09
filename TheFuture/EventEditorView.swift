import SwiftUI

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
    private var isRecurring: Bool { event?.isRecurring == true }
    private var hasChanges: Bool { originalDraft.map { $0 != draft } ?? true }
    private var calendarChanged: Bool { event.map { $0.calendarID != draft.calendarID } ?? false }
    private var repeatChanged: Bool { originalDraft.map { $0.recurrence != draft.recurrence } ?? false }
    /// Changes that can only apply to a whole series.
    private var seriesOnlyChange: Bool { calendarChanged || isRecurring && repeatChanged }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                        .focused($titleFocused)
                        .submitLabel(.done)
                    TextField("Location", text: $draft.location)
                }

                Section {
                    Toggle("All day", isOn: Binding(
                        get: { draft.isAllDay },
                        set: { draft.setAllDay($0) }
                    ))
                    DatePicker(
                        "Starts",
                        selection: Binding(get: { draft.start }, set: { draft.moveStart(to: $0) }),
                        displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    DatePicker(
                        "Ends",
                        selection: $draft.end,
                        in: draft.start...,
                        displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                }

                Section {
                    if isRecurring && !seriesLoaded {
                        LabeledContent("Repeat") { ProgressView() }
                    } else if draft.recurrenceUnreadable || seriesLoadFailed {
                        LabeledContent("Repeat", value: seriesLoadFailed ? "Couldn’t load" : "Custom")
                    } else {
                        NavigationLink {
                            RepeatOptionsView(recurrence: $draft.recurrence, start: draft.start, allowsNever: !isRecurring)
                        } label: {
                            LabeledContent("Repeat", value: draft.recurrence?.summary(start: draft.start) ?? "Never")
                        }
                        if let recurrence = Binding($draft.recurrence) {
                            EndRepeatRows(recurrence: recurrence, start: draft.start, earliest: seriesStart)
                        }
                    }
                } footer: {
                    if seriesLoadFailed {
                        Text("Couldn’t load how this series repeats. Other changes still save.")
                    } else if draft.recurrenceUnreadable {
                        Text("This series repeats in a way the app can’t edit yet. Change it in Google Calendar.")
                    } else if isRecurring && seriesLoaded {
                        Text("A new repeat applies from this event on, or to the whole series.")
                    } else if !isRecurring, let first = draft.firstOccurrenceIfMoved {
                        Text("Starts \(first.formatted(.dateTime.weekday(.wide).month(.wide).day())), the first day that fits.")
                    }
                }

                Section {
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
                } footer: {
                    if isRecurring {
                        Text(calendarChanged
                             ? "This is a repeating event. Moving it to another calendar moves the whole series."
                             : "This is a repeating event. When you save, you’ll choose whether changes apply to this event only or to all events in the series.")
                    }
                }

                Section {
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...12)
                }

                if isEditing {
                    Section {
                        Button("Delete Event", role: .destructive) {
                            confirmingDelete = true
                        }
                        .disabled(saving)
                    }
                }
            }
            .navigationTitle(isEditing ? "Edit Event" : "New Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(isEditing ? "Save" : "Add") {
                            if isRecurring {
                                choosingSaveScope = true
                            } else {
                                Task { await save(.thisEvent) }
                            }
                        }
                        .disabled(!hasChanges)
                    }
                }
            }
            .confirmationDialog(
                isRecurring ? "This is a repeating event." : "Delete this event?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                if isRecurring {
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
                Button("Save for All Events") {
                    Task { await save(.all) }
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
    }

    /// Which occurrences of a repeating event a save or delete applies to.
    private enum Scope { case thisEvent, future, all }

    private func save(_ scope: Scope) async {
        saving = true
        defer { saving = false }
        do {
            if scope == .all, let event, let originalDraft {
                onSaved(try await store.saveSeries(draft, occurrence: event, originalDraft: originalDraft))
            } else if scope == .future, let event, let originalDraft {
                onSaved(try await store.saveFollowing(draft, occurrence: event, originalDraft: originalDraft))
            } else {
                var single = draft
                // A single occurrence can't move calendars on its own.
                if let event, event.isRecurring {
                    single.calendarID = event.calendarID
                    single.recurrence = originalDraft?.recurrence
                }
                onSaved(try await store.save(single, original: event, originalDraft: originalDraft))
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Occurrences don't carry the series' rule, so fetch it to show and edit.
    private func loadSeries() async {
        guard let event, event.isRecurring, !seriesLoaded else { return }
        defer { seriesLoaded = true }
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
            switch scope {
            case .all: try await store.deleteSeries(of: event)
            case .future: try await store.deleteFollowing(event)
            case .thisEvent: try await store.delete(event)
            }
            onDeleted()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
