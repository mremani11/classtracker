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
        // FIRST, before anything else: re-take the location session and resume services.
        TrackingEngine.shared.bootstrap(launchOptions: launchOptions)

        // Friends-week sync: only when this build carries GoogleService-Info.plist (CI secret).
        FirebaseBootstrap.configureIfAvailable()

        UNUserNotificationCenter.current().delegate = self
        BackupReminders.registerCategory()
        BackupReminders.rescheduleWeek(schedule: TrackingEngine.shared.schedule)

        // Test build A/B: re-create the CLMonitor on every launch so it can deliver its events.
        CLMonitorAB.shared.start()

        // Tendance look for the UIKit bars SwiftUI doesn't style (navigation titles).
        ThemeAppearance.apply()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        TrackingEngine.shared.appWillTerminate()
    }

    // Backup reminder tapped (either the body or the "I'm here" button).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        // Hook (Step 2 photos): a photo-nudge tap opens the camera for that class. The nudge uses its
        // own userInfo key, so backup-reminder taps below behave exactly as before.
        if let nudgeOccID = response.notification.request.content.userInfo[PhotoNudgeNotification.occurrenceKey] as? String {
            await MainActor.run { PhotoRouter.shared.openCamera(occurrenceID: nudgeOccID) }
            return
        }
        guard let occID = response.notification.request.content.userInfo["occurrenceID"] as? String else { return }
        await MainActor.run {
            TrackingEngine.shared.lateCheckIn(occurrenceID: occID)
            // Owner's rule: tapping "I'm here" also opens the camera for that class.
            PhotoRouter.shared.openCamera(occurrenceID: occID)
        }
    }

    // Show alerts even while the app is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
