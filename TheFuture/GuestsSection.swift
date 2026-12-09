import SwiftUI

/// The editor's guest list: add people by email (with suggestions from
/// guests on other events), remove them, and set what guests may do.
struct GuestsSection: View {
    @Binding var draft: EventDraft
    @Binding var notifyGuests: Bool
    /// The event had guests before this edit, so a save could still email them.
    let hadGuests: Bool

    @EnvironmentObject private var store: EventStore
    @State private var entry = ""
    /// Guests seen on other events, gathered once when the editor opens.
    @State private var people: [Attendee] = []
    @FocusState private var entryFocused: Bool

    var body: some View {
        Section {
            ForEach(draft.guests, id: \.self) { email in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        if let name = name(for: email) {
                            Text(name)
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(Color.dimmedText)
                        } else {
                            Text(email)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        remove(email)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.dimmedText)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(email)")
                }
            }
            .onDelete { offsets in
                draft.guests.remove(atOffsets: offsets)
            }

            TextField("Add guests", text: $entry)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($entryFocused)
                .onSubmit(addEntry)
                .task { people = store.knownPeople }
                .onChange(of: entry) { _, text in
                    // Typing a comma, space or semicolon adds what came before it.
                    if let last = text.last, ", ;".contains(last) { addEntry() }
                }

            ForEach(suggestions, id: \.email) { person in
                Button {
                    add(person.email)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.displayName)
                                .foregroundStyle(Color.primary)
                            if person.name != nil {
                                Text(person.email)
                                    .font(.caption)
                                    .foregroundStyle(Color.dimmedText)
                            }
                        }
                    }
                }
            }

            if !draft.guests.isEmpty {
                Toggle("Guests can modify event", isOn: $draft.guestsCanModify)
                Toggle("Guests can invite others", isOn: $draft.guestsCanInviteOthers)
                Toggle("Guests can see guest list", isOn: $draft.guestsCanSeeOtherGuests)
            }
            if !draft.guests.isEmpty || hadGuests {
                Toggle("Email guests", isOn: $notifyGuests)
            }
        } header: {
            Text("Guests")
        } footer: {
            if !draft.guests.isEmpty || hadGuests {
                Text(notifyGuests
                     ? "Guests get an email invitation, and an update when you change or delete the event."
                     : "Guests see the change in their calendars but get no email.")
            }
        }
    }

    /// Up to four people from other events whose name or email matches what's typed.
    private var suggestions: [Attendee] {
        let query = entry.trimmingCharacters(in: .whitespaces).lowercased()
        guard query.count >= 1 else { return [] }
        let taken = Set(draft.guests.map { $0.lowercased() })
        return Array(people.lazy.filter { person in
            !taken.contains(person.email.lowercased())
                && (person.email.lowercased().contains(query) || (person.name?.lowercased().contains(query) ?? false))
        }.prefix(4))
    }

    private func name(for email: String) -> String? {
        people.first { $0.email.caseInsensitiveCompare(email) == .orderedSame }?.name
    }

    private func addEntry() {
        let text = entry.trimmingCharacters(in: CharacterSet(charactersIn: ", ;").union(.whitespaces))
        guard Self.looksLikeEmail(text) else {
            // Pressing Done on a partial name picks the top suggestion.
            if let first = suggestions.first, !text.isEmpty { add(first.email) }
            return
        }
        add(text)
    }

    private func add(_ email: String) {
        if !draft.guests.contains(where: { $0.caseInsensitiveCompare(email) == .orderedSame }) {
            draft.guests.append(email)
        }
        entry = ""
        entryFocused = true
    }

    private func remove(_ email: String) {
        draft.guests.removeAll { $0 == email }
    }

    static func looksLikeEmail(_ text: String) -> Bool {
        text.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }
}
