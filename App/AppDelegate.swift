import UIKit
import UserNotifications

/// Launch wiring. `ClassTrackerApp` attaches this with `@UIApplicationDelegateAdaptor`.
///
/// UIKit always calls these delegate methods on the main thread, so the class is `@MainActor`
/// and calls the (main-actor) tracking engine directly.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // FIRST, before anything else: re-take the location session and resume services
        // (only when Settings → Location is on; otherwise it just sets the manager up).
        TrackingEngine.shared.bootstrap(launchOptions: launchOptions)

        // Friends-week sync: only when this build carries GoogleService-Info.plist (CI secret).
        FirebaseBootstrap.configureIfAvailable()

        #if DEBUG
        // End-to-end test mode only (launched with -uitest, CI): see Debug/UITestHooks.swift.
        UITestHooks.applyLaunchState()
        #endif

        UNUserNotificationCenter.current().delegate = self
        ClassReminders.registerCategories()
        startFromSavedData()

        // Test build A/B: re-create the CLMonitor on every launch so it can deliver its events
        // (it does nothing with the Location setting off).
        CLMonitorAB.shared.start()

        // Tendance look for the UIKit bars SwiftUI doesn't style (navigation titles).
        ThemeAppearance.apply()
        return true
    }

    /// The reminders, and a result for every class that ended since the last run (with or without location).
    /// Not while the saved data can't be read: the timetable then looks empty, which would clear every
    /// reminder and forget when each class was added.
    private func startFromSavedData() {
        guard !TrackingEngine.shared.isSavedDataUnread else { return }
        PhotoStore.shared.recoverIndex()   // before anything asks which classes have a photo
        ClassReminders.reschedule(schedule: TrackingEngine.shared.schedule)
        ResultBackfill.run()
    }

    /// The phone was unlocked. Only matters if the app started before that (`isSavedDataUnread`).
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        if TrackingEngine.shared.readSavedDataAgain(isOnScreen: false) { startFromSavedData() }
    }

    func applicationWillTerminate(_ application: UIApplication) {
        TrackingEngine.shared.appWillTerminate()
    }

    // Class-start reminder tapped: open the camera for that class. Also handles a reminder from the
    // previous version (backup reminder or photo nudge) still in Notification Centre; there is no
    // "I'm here" check-in any more.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard let occID = ClassReminders.occurrenceID(from: response.notification.request.content.userInfo)
        else { return }
        await MainActor.run { PhotoRouter.shared.openCamera(occurrenceID: occID) }
    }

    // Show alerts even while the app is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
