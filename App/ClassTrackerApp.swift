import SwiftUI

@main
struct ClassTrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .photoNudgeRouting()   // Hook (Step 2 photos): photo-nudge tap → camera, full screen
                .tendanceTheme()
        }
    }
}

/// Setup first; once it is finished the tab shell.
struct RootView: View {
    @AppStorage(SetupView.doneKey) private var setupDone = false

    var body: some View {
        if setupDone {
            MainTabView()
        } else {
            SetupView { setupDone = true }
        }
    }
}
