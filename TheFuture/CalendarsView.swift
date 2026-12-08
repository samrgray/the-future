import SwiftUI

struct CalendarsView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Calendars") {
                    ForEach(store.calendars) { calendar in
                        Toggle(isOn: binding(for: calendar)) {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color(hex: calendar.backgroundHex))
                                    .frame(width: 10, height: 10)
                                Text(calendar.name)
                            }
                        }
                        .tint(Color(hex: calendar.backgroundHex))
                    }
                }

                Section {
                    Button("Sign out of Google", role: .destructive) {
                        store.clear()
                        auth.signOut()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Calendars")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func binding(for calendar: GCalendar) -> Binding<Bool> {
        Binding(
            get: { !store.hiddenCalendarIDs.contains(calendar.id) },
            set: { show in
                if show {
                    store.hiddenCalendarIDs.remove(calendar.id)
                } else {
                    store.hiddenCalendarIDs.insert(calendar.id)
                }
            }
        )
    }
}
