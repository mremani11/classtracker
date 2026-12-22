#if DEBUG
import Foundation
import UIKit
import FirebaseAuth
import FirebaseFirestore

/// End-to-end test mode, for the two-simulator scenario in CI (`.github/workflows/e2e.yml`,
/// `Tests/ClassTrackerUITests`). Everything here is inert unless the app is launched with
/// `-uitest`, and the whole file is compiled out of Release, so the shipped app is unchanged.
///
/// In test mode:
/// - Firebase Auth and Firestore talk to the Local Emulator Suite on this Mac (127.0.0.1), never a
///   real project (`FirebaseBootstrap` calls `pointFirebaseAtEmulators`).
/// - The camera screen gets a generated picture instead of a capture session (simulators have no
///   camera) and never asks for camera permission (`CameraController`).
/// - `-uitest-class-in-progress` adds a test class that is on right now (`applyLaunchState`).
/// Notification and location prompts are never triggered by the scenario (setup is skipped and
/// Location stays off), so no system alert interrupts the tests.
enum UITestHooks {
    static let launchArgument = "-uitest"
    static let classInProgressArgument = "-uitest-class-in-progress"
    /// The class the scenario photographs.
    static let className = "E2E Lab"

    static let isActive = ProcessInfo.processInfo.arguments.contains(launchArgument)

    /// Auth on 9099 and Firestore on 8080 (`firebase/firebase.json`). Called with the Firestore
    /// settings just before they are applied (before any read or write), so the cache settings
    /// (offline persistence) stay as they are and only the host changes.
    static func pointFirebaseAtEmulators(_ settings: FirestoreSettings) {
        guard isActive else { return }
        let host = "127.0.0.1"
        settings.host = "\(host):8080"
        settings.isSSLEnabled = false
        Auth.auth().useEmulator(withHost: host, port: 9099)
        Firestore.enableLogging(true)
        TrackingLog.write("uitest.emulators", ["host": host])
        NSLog("E2E: Firebase pointed at the emulators on %@ (Auth 9099, Firestore 8080)", host)
    }

    /// Launch-time state for the scenario. Called once from `AppDelegate`.
    @MainActor
    static func applyLaunchState(now: Date = .now) {
        guard isActive else { return }
        if ProcessInfo.processInfo.arguments.contains(classInProgressArgument) {
            addClassInProgress(now: now)
        }
    }

    /// A test class from 5 minutes ago to 1 minute from now (minute precision, like the timetable),
    /// so its photo window (5 min before start to 5 min after end) is open now and closes about
    /// 6 minutes later. Added once per launch that asks for it; an earlier one with the same name
    /// is replaced so relaunches stay deterministic.
    @MainActor
    private static func addClassInProgress(now: Date) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)
        let minuteNow = Int(now.timeIntervalSince(day) / 60)
        let startMinute = max(0, minuteNow - 5)
        let endMinute = min(24 * 60 - 1, minuteNow + 1)

        var schedule = TrackingEngine.shared.schedule
        let old = Set(schedule.meetings.filter { $0.className == className }.map(\.placeID))
        schedule.meetings.removeAll { $0.className == className }
        schedule.places.removeAll { old.contains($0.id) }

        let place = WatchedPlace(id: UUID().uuidString, name: className, kind: .building,
                                 latitude: 51.5007, longitude: -0.1246, radius: 150)
        let meeting = ClassMeeting(id: UUID().uuidString, className: className, placeID: place.id,
                                   weekday: calendar.component(.weekday, from: now),
                                   startMinute: startMinute, endMinute: endMinute,
                                   termStart: day, termEnd: day, isTest: true)
        schedule.places.append(place)
        schedule.meetings.append(meeting)
        TrackingEngine.shared.schedule = schedule
        TrackingLog.write("uitest.class_added", ["start": startMinute, "end": endMinute])
    }

    /// The "photo" the simulator's camera returns: a portrait gradient with a label.
    static func generatedPhoto() -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let colors = [UIColor(red: 0.24, green: 0.42, blue: 0.54, alpha: 1).cgColor,
                          UIColor(red: 0.86, green: 0.60, blue: 0.45, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height),
                                                 options: [])
            }
            let text = "E2E test photo" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            let textSize = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
                      withAttributes: attrs)
        }
    }
}
#endif
