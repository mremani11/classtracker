import SwiftUI

@main
struct ClassTrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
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
