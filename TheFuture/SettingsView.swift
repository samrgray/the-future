import SwiftUI

/// Sync, calendar visibility and sign-out, shown in the side menu.
struct SettingsView: View {
    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var auth: GoogleAuth
    var onClose: () -> Void = {}
    @State private var syncing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        Task {
                            syncing = true
                            await store.refresh(force: true)
                            syncing = false
                        }
                    } label: {
                        HStack {
                            Label("Sync with Google Calendar", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if syncing { ProgressView() }
                        }
                    }
                    .disabled(syncing)
                    if !store.syncReport.isEmpty {
                        NavigationLink("Sync details") {
                            ScrollView {
                                Text(store.syncReport.joined(separator: "\n"))
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding()
                            }
                            .navigationTitle("Sync details")
                            .navigationBarTitleDisplayMode(.inline)
                        }
                    }
                } footer: {
                    if let message = store.errorMessage {
                        Text(message)
                    } else if let last = store.lastSynced {
                        Text("Last synced \(last.formatted(.relative(presentation: .named))).")
                    }
                }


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
                        onClose()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close menu")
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
