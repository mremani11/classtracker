import SwiftUI

@main
struct ClassTrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .cameraRouting()   // class-start reminder tap → camera for that class, full screen
                .alertRouting()    // "Were you there?" tap → that class's question
                .tendanceTheme()
        }
    }
}

/// The welcome first; once I'm in a Crew (or looked around) the tab shell.
///
/// Each time the app comes to the foreground: every class that ended since the last run gets a
/// result (`ResultBackfill`), the class-start reminders are topped up, and writes the Crews' server
/// hadn't answered are checked (`SyncProvider.settlePendingWrites`).
struct RootView: View {
    @AppStorage(SetupView.doneKey) private var setupDone = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasOnScreen = false

    /// Read itself, not through `setupDone`, which can still hold what it saw before the phone was first
    /// unlocked; that one is for changes while the app is open.
    private var first: FirstScreen {
        .decide(setupDone: setupDone || UserDefaults.standard.bool(forKey: SetupView.doneKey), wasOnScreen: wasOnScreen)
    }

    var body: some View {
        Group {
            switch first {
            case .tabs: MainTabView()
            case .welcome: SetupView { setupDone = true }
            case .nothingYet: Theme.background.ignoresSafeArea()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            TrackingEngine.shared.readSavedDataAgain(isOnScreen: true)   // first: the rest reads the timetable
            PhotoStore.shared.recoverIndex()   // before anything asks which classes have a photo
            let filled = ResultBackfill.run()
            ClassReminders.noteOpened()
            ClassReminders.reschedule()
            if SyncProvider.shared.readSavedAgain() || filled > 0 { AppDataModel.shared.reload() }
            SyncProvider.shared.settlePendingWrites()
            // During the welcome its own screens do this (`JoinFlowModel.goOn`), to go on from there.
            if first == .tabs { Task { await SyncProvider.shared.finishStartedCrew() } }
        }
        // An answer, a cancelled class, a new week in the Crew, a recap I watched: the alerts follow.
        .onChange(of: AppDataModel.shared.lastLoaded) { _, _ in updateAlerts() }
        .onChange(of: SocialModel.shared.revision) { _, _ in updateAlerts() }
        .onChange(of: RecapCenter.shared.turn.open == nil) { _, _ in updateAlerts() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { wasOnScreen = true }
        }
    }

    private func updateAlerts() {
        ClassReminders.noteCrew()
        ClassReminders.refresh()
    }
}
