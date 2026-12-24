import Foundation
import FirebaseCore
import FirebaseFirestore

/// Turns Firebase on only when the build carries `GoogleService-Info.plist`.
///
/// The plist is never committed (public repo). CI decodes it from the `GOOGLE_SERVICE_INFO_PLIST_B64`
/// secret into `App/` before `xcodegen generate`; without the secret the app builds the same, Firebase
/// stays off, the app uses `FakeSync`, and Settings → Your circle says "Sync not set up".
enum FirebaseBootstrap {
    static let plistName = "GoogleService-Info"
    /// Firestore's on-device cache (offline persistence). Plenty for a week of summaries and photos of up to 110 KB.
    static let cacheBytes: Int64 = 100 * 1024 * 1024

    /// Main-thread only (called from `AppDelegate`), read anywhere after launch.
    private(set) static var isConfigured = false
    /// The plist's `PROJECT_ID`, for the Debug and circle screens.
    private(set) static var projectID: String?

    static var hasConfigFile: Bool {
        Bundle.main.path(forResource: plistName, ofType: "plist") != nil
    }

    static func configureIfAvailable() {
        guard !isConfigured else { return }
        guard let path = Bundle.main.path(forResource: plistName, ofType: "plist") else {
            TrackingLog.write("sync.firebase_off", ["reason": "no GoogleService-Info.plist in this build"])
            return
        }
        guard let options = FirebaseOptions(contentsOfFile: path) else {
            TrackingLog.write("sync.firebase_off", ["reason": "GoogleService-Info.plist unreadable"])
            return
        }
        FirebaseApp.configure(options: options)

        let settings = FirestoreSettings()
        settings.cacheSettings = PersistentCacheSettings(sizeBytes: NSNumber(value: cacheBytes))
        #if DEBUG
        UITestHooks.pointFirebaseAtEmulators(settings)   // e2e test mode only (-uitest); inert otherwise
        #endif
        Firestore.firestore().settings = settings

        isConfigured = true
        projectID = options.projectID
        TrackingLog.write("sync.firebase_on", [
            "project": options.projectID ?? "?",
            "plistBundleID": options.bundleID,
            "appBundleID": Bundle.main.bundleIdentifier ?? "?",
        ])
    }
}
