import Foundation
import CoreLocation

/// PHASE 2 ONLY ($99 Apple Developer Program: needs APNs and the Location Push Service
/// Extension capability). This is the mechanism Apple built for location-sharing apps:
/// a server sends an APNs push of type `location`, iOS loads this small extension (not the app),
/// it takes one reading and stores it. Apple's docs require Always authorization.
///
/// Why it matters: Apple says it works "even when your app isn't running", and it runs in its own
/// process. Whether that includes a swiped-away app is not stated by Apple: test 13 checks it.
///
/// Setup: File > New > Target > Location Push Service Extension. Add the App Group to both targets.
/// In the app, after Always is granted:
///
///     manager.startMonitoringLocationPushes { token, error in /* upload token to your scheduler */ }
///
/// The scheduler (see server/location-push-worker.js) sends a push every 10 minutes during each
/// class. This is how Life360-style apps keep reporting after a swipe-away.
final class LocationPushService: NSObject, CLLocationPushServiceExtension, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var completion: (() -> Void)?
    private var payload: [String: Any] = [:]

    private var serviceSession: AnyObject?

    func didReceiveLocationPushPayload(_ payload: [String: Any], completion: @escaping () -> Void) {
        // Apple: keep a CLServiceSession(.always) in the extension too whenever it runs.
        if #available(iOS 18.0, *) { serviceSession = CLServiceSession(authorization: .always) }
        self.payload = payload
        self.completion = completion
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager = m
        m.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return finish() }
        // Store the reading in the shared App Group; the app folds it into the class
        // record on its next launch (it counts as "the app was watching" evidence).
        let entry: [String: Any] = [
            "t": loc.timestamp.timeIntervalSince1970,
            "lat": loc.coordinate.latitude,
            "lon": loc.coordinate.longitude,
            "acc": loc.horizontalAccuracy,
            "occurrenceID": payload["occurrenceID"] as? String ?? "",
            "simulated": loc.sourceInformation?.isSimulatedBySoftware ?? false,
        ]
        var stored = AppGroupDefaults.shared.array(forKey: "pushReadings.v1") as? [[String: Any]] ?? []
        stored.append(entry)
        AppGroupDefaults.shared.set(stored.suffix(500).map { $0 }, forKey: "pushReadings.v1")
        finish()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish() }

    func serviceExtensionWillTerminate() { finish() }

    private func finish() {
        completion?()
        completion = nil
        manager = nil
    }
}

private enum AppGroupDefaults {
    static let shared = UserDefaults(suiteName: "group.com.example.classtracker") ?? .standard
}
