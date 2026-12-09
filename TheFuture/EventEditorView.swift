import SwiftUI

/// Creates a new event, or edits or deletes an existing one.
struct EventEditorView: View {
    /// Nil when creating.
    let event: CalendarEvent?
    var onSaved: (CalendarEvent) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @EnvironmentObject private var store: EventStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: EventDraft
    private let originalDraft: EventDraft?

    @State private var saving = false
    @State private var errorMessage: String?
    @State private var confirmingDelete = false
    @FocusState private var titleFocused: Bool

    /// New event on `day`.
    init(newOn day: Date, calendarID: String, onSaved: @escaping (CalendarEvent) -> Void = { _ in }) {
        event = nil
        originalDraft = nil
        _draft = State(initialValue: .new(on: day, calendarID: calendarID))
        self.onSaved = onSaved
    }

    /// Edit `event`.
    init(editing event: CalendarEvent, onSaved: @escaping (CalendarEvent) -> Void, onDeleted: @escaping () -> Void) {
        self.event = event
        let draft = EventDraft(event: event)
        originalDraft = draft
        _draft = State(initialValue: draft)
        self.onSaved = onSaved
        self.onDeleted = onDeleted
    }

    private var isEditing: Bool { event != nil }
    private var isRecurring: Bool { event?.isRecurring == true }
    private var hasChanges: Bool { originalDraft.map { $0 != draft } ?? true }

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
                    .disabled(isRecurring)
                } footer: {
                    if isRecurring {
                        Text("This is one occurrence of a repeating event. Changes apply to this occurrence only.")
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
                            Task { await save() }
                        }
                        .disabled(!hasChanges)
                    }
                }
            }
            .confirmationDialog(
                isRecurring ? "Delete this occurrence?" : "Delete this event?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete Event", role: .destructive) {
                    Task { await delete() }
                }
            } message: {
                Text(isRecurring
                     ? "Only this occurrence will be removed from Google Calendar."
                     : "It will be removed from Google Calendar.")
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
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let saved = try await store.save(draft, original: event, originalDraft: originalDraft)
            onSaved(saved)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() async {
        guard let event else { return }
        saving = true
        defer { saving = false }
        do {
            try await store.delete(event)
            onDeleted()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
