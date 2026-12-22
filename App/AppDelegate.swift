import UIKit
import UserNotifications

/// Where the app starts, and launch wiring. The window is `SceneDelegate`'s.
///
/// UIKit always calls these delegate methods on the main thread, so the class is `@MainActor`
/// and calls the (main-actor) tracking engine directly.
@main
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // FIRST, before anything else: re-take the location session and resume services
        // (only when Settings → Location is on; otherwise it just sets the manager up).
        TrackingEngine.shared.bootstrap(launchOptions: launchOptions)

        // Friends-week sync: only when this build carries GoogleService-Info.plist (CI secret).
        FirebaseBootstrap.configureIfAvailable()

        UNUserNotificationCenter.current().delegate = self
        ClassReminders.registerCategories()
        ClassReminders.reschedule(schedule: TrackingEngine.shared.schedule)

        // A result for every class that ended since the last run (with or without location).
        ResultBackfill.run()

        // Test build A/B: re-create the CLMonitor on every launch so it can deliver its events
        // (it does nothing with the Location setting off).
        CLMonitorAB.shared.start()

        // Tendance look for the UIKit bars SwiftUI doesn't style (navigation titles).
        ThemeAppearance.apply()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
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
