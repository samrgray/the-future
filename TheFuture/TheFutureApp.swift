import SwiftUI

@main
struct TheFutureApp: App {
    @StateObject private var auth: GoogleAuth
    @StateObject private var store: EventStore
    @StateObject private var backup: BackupManager
    @StateObject private var weather = WeatherStore()
    /// The same backup manager, for the background task, which runs outside any view.
    private let backupTask: BackupManager
    @Environment(\.scenePhase) private var scenePhase
    /// Changes with the iPhone's time zone, to rebuild the month view on the new clock.
    @State private var zoneID = TimeZone.current.identifier

    init() {
        let auth = GoogleAuth()
        _auth = StateObject(wrappedValue: auth)
        _store = StateObject(wrappedValue: EventStore(api: GoogleCalendarAPI(auth: auth)))
        let backup = BackupManager(api: GoogleCalendarAPI(auth: auth))
        _backup = StateObject(wrappedValue: backup)
        backupTask = backup
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isSignedIn {
                    MonthScrollView()
                        .id(zoneID)
                } else {
                    SignInView()
                }
            }
            .environmentObject(auth)
            .environmentObject(store)
            .environmentObject(backup)
            .environmentObject(weather)
            .task(id: auth.isSignedIn) {
                if auth.isSignedIn {
                    weather.refreshIfStale()
                    await store.start()
                    await syncRules()
                    await backup.backUpIfDue()
                } else {
                    store.clear()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                checkTimeZone()
            }
            .onChange(of: scenePhase) { _, phase in
                // Also on coming back, in case the change came while suspended.
                if phase == .active { checkTimeZone() }
                if phase == .active, auth.isSignedIn {
                    weather.refreshIfStale()
                    Task {
                        await store.refresh(force: false)
                        await syncRules()
                        await backup.backUpIfDue()
                    }
                }
                if phase == .background { backup.scheduleBackgroundBackup() }
            }
        }
        .backgroundTask(.appRefresh(BackupManager.taskID)) { [backupTask] in
            await backupTask.backUpIfDue()
            await backupTask.scheduleBackgroundBackup()
        }
    }

    /// Rebuilds the month view and refetches events when the iPhone's
    /// time zone has changed, such as after a flight.
    private func checkTimeZone() {
        NSTimeZone.resetSystemTimeZone()
        let current = TimeZone.current.identifier
        guard current != zoneID else { return }
        zoneID = current
        if auth.isSignedIn {
            Task { await store.timeZoneChanged() }
        }
    }

    /// Extends and adjusts app-generated series, then shows any changes.
    private func syncRules() async {
        if await store.rules.syncAll() {
            await store.refresh(force: true)
        }
    }
}
