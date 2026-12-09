import SwiftUI

@main
struct TheFutureApp: App {
    @StateObject private var auth: GoogleAuth
    @StateObject private var store: EventStore
    @Environment(\.scenePhase) private var scenePhase
    /// Changes with the iPhone's time zone, to rebuild the month view on the new clock.
    @State private var zoneID = TimeZone.current.identifier

    init() {
        let auth = GoogleAuth()
        _auth = StateObject(wrappedValue: auth)
        _store = StateObject(wrappedValue: EventStore(api: GoogleCalendarAPI(auth: auth)))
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
            .task(id: auth.isSignedIn) {
                if auth.isSignedIn {
                    await store.start()
                    await syncRules()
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
                    Task {
                        await store.refresh(force: false)
                        await syncRules()
                    }
                }
            }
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
