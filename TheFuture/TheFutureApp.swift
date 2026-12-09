import SwiftUI

@main
struct TheFutureApp: App {
    @StateObject private var auth: GoogleAuth
    @StateObject private var store: EventStore
    @Environment(\.scenePhase) private var scenePhase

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
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, auth.isSignedIn {
                    Task {
                        await store.refresh(force: false)
                        await syncRules()
                    }
                }
            }
        }
    }

    /// Extends and adjusts app-generated series, then shows any changes.
    private func syncRules() async {
        if await store.rules.syncAll() {
            await store.refresh(force: true)
        }
    }
}
