import SwiftUI

@main
struct ClassTrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .cameraRouting()   // class-start reminder tap → camera for that class, full screen
                .tendanceTheme()
        }
    }
}

/// Setup first; once it is finished the tab shell.
///
/// Each time the app comes to the foreground: every class that ended since the last run gets a
/// result (`ResultBackfill`), the class-start reminders are topped up, and writes the Crews' server
/// hadn't answered are checked (`SyncProvider.settlePendingWrites`).
struct RootView: View {
    @AppStorage(SetupView.doneKey) private var setupDone = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if setupDone {
                MainTabView()
            } else {
                SetupView { setupDone = true }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            TrackingEngine.shared.readSavedDataAgain(isOnScreen: true)   // first: the rest reads the timetable
            PhotoStore.shared.recoverIndex()   // before anything asks which classes have a photo
            let filled = ResultBackfill.run()
            ClassReminders.reschedule(schedule: TrackingEngine.shared.schedule)
            if filled > 0 { AppDataModel.shared.reload() }
            SyncProvider.shared.settlePendingWrites()
        }
    }
}
