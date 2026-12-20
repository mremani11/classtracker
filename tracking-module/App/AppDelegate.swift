import UIKit
import UserNotifications

/// Wiring for a SwiftUI app:
///
///     @main struct ClassTrackerApp: App {
///         @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
///         var body: some Scene { WindowGroup { RootView() } }
///     }
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // FIRST, before anything else: re-take the location session and resume services.
        MainActor.assumeIsolated {
            TrackingEngine.shared.bootstrap(launchOptions: launchOptions)
        }
        UNUserNotificationCenter.current().delegate = self
        BackupReminders.registerCategory()
        BackupReminders.rescheduleWeek(schedule: MainActor.assumeIsolated { TrackingEngine.shared.schedule })
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        MainActor.assumeIsolated { TrackingEngine.shared.appWillTerminate() }
    }

    // Backup reminder tapped (either the body or the "I'm here" button).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard let occID = response.notification.request.content.userInfo["occurrenceID"] as? String else { return }
        await MainActor.run { TrackingEngine.shared.lateCheckIn(occurrenceID: occID) }
    }

    // Show alerts even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
