import SwiftUI
import UniformTypeIdentifiers

/// The side menu's Backup rows: the folder, daily backups, back up now and restore.
struct BackupSection: View {
    @EnvironmentObject private var backup: BackupManager
    @State private var choosingFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                choosingFolder = true
            } label: {
                MenuRow(icon: "folder", title: backup.hasFolder ? "Change backup folder" : "Choose backup folder")
            }
            .buttonStyle(MenuRowStyle())

            if backup.hasFolder {
                HStack(spacing: 10) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24)
                    Text("Back up every day")
                        .font(.system(size: 15))
                    Spacer(minLength: 0)
                    Toggle("Back up every day", isOn: $backup.isEnabled)
                        .labelsHidden()
                        .tint(Color.accentColor)
                        .scaleEffect(0.8, anchor: .trailing)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .accessibilityElement(children: .combine)

                Button {
                    Task { await backup.backUpNow() }
                } label: {
                    MenuRow(icon: "icloud.and.arrow.up", title: "Back up now", busy: backup.isRunning)
                }
                .buttonStyle(MenuRowStyle())
                .disabled(backup.isRunning)

                NavigationLink {
                    RestoreView()
                } label: {
                    MenuRow(icon: "clock.arrow.circlepath", title: "Restore from a backup", chevron: true)
                }
                .buttonStyle(MenuRowStyle())
            }

            status
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                Task { await backup.choose(folder: url) }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if !backup.hasFolder {
            caption("Pick a folder in iCloud Drive (or another cloud drive in Files). Every calendar and the app’s settings are saved there once a day.")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if let folder = backup.folderName {
                    caption("Saving to \(folder).")
                }
                if let last = backup.lastBackup {
                    caption("Last backed up \(last.formatted(.relative(presentation: .named)))"
                            + (backup.lastSummary.map { ": \($0)." } ?? "."))
                } else if !backup.isRunning {
                    caption("Not backed up yet.")
                }
                if !backup.isEnabled {
                    caption("Daily backups are off.")
                }
            }
            .foregroundStyle(.secondary)
            if let error = backup.lastError {
                caption(error).foregroundStyle(.red)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 44)
            .padding(.trailing, 16)
            .padding(.top, 2)
    }
}

/// Lists the backups in the folder and puts one back.
struct RestoreView: View {
    @EnvironmentObject private var backup: BackupManager
    @EnvironmentObject private var store: EventStore
    @State private var items: [BackupItem] = []
    @State private var loadError: String?
    @State private var loaded = false
    @State private var picked: BackupItem?
    @State private var result: String?

    var body: some View {
        List {
            Section {
                Text("Restoring adds back events that are in the backup but no longer in Google, and recreates calendars of yours that were deleted. It never changes or removes the events you have now, and guests aren’t emailed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if backup.isRunning {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Restoring…")
                    }
                }
            } else if let result {
                Section {
                    Text(result)
                        .textSelection(.enabled)
                }
            }
            Section("Backups") {
                if let loadError {
                    Text(loadError).foregroundStyle(.red)
                } else if loaded && items.isEmpty {
                    Text("No backups in this folder yet.").foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    Button {
                        picked = item
                    } label: {
                        Text(title(of: item))
                            .foregroundStyle(Color.primary)
                    }
                    .disabled(backup.isRunning)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.menuBackground.ignoresSafeArea())
        .navigationTitle("Restore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { load() }
        .confirmationDialog(
            "Restore this backup?",
            isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
            titleVisibility: .visible,
            presenting: picked
        ) { item in
            Button("Missing events and settings") { run(item, events: true, settings: true) }
            Button("Missing events only") { run(item, events: true, settings: false) }
            Button("Settings only") { run(item, events: false, settings: true) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("From \(title(of: item)). Settings are calendar names, colors, order, which are shown, and the side menu’s options.")
        }
    }

    private func load() {
        do {
            items = try backup.backups()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        loaded = true
    }

    private func title(of item: BackupItem) -> String {
        guard let date = item.date else { return item.name }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year().hour().minute())
    }

    private func run(_ item: BackupItem, events: Bool, settings: Bool) {
        picked = nil
        Task {
            result = await backup.restore(item, events: events, settings: settings, store: store)
        }
    }
}
