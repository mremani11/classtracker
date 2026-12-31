import Foundation
import CoreLocation
import Observation
import UIKit
import UserNotifications

/// Runs on every wake. Anything that silently breaks background tracking gets an alert at once
/// (at most once a day per problem) and a banner in the app.
///
/// **Location problems only count while the Location setting is on** (`LocationSetting`): with it
/// off, nobody is told that tracking "needs a fix". Only the signing-expiry warning shows either way.
@MainActor
enum HealthCheck {
    enum Problem: String, CaseIterable {
        case notAlways = "Location isn't set to Always, so classes can't be logged in the background."
        case notPrecise = "Precise Location is off. The app can't tell which building you're in without it."
        case backgroundRefreshOff = "Background App Refresh is off for Tendance, so iOS may not wake it."
        case lowPowerMode = "Low Power Mode is on. Tracking may be less reliable until it's off."
        case signingExpiresSoon = "Tendance stops opening soon unless you refresh it in SideStore."

        /// About location tracking (everything except the signing warning).
        var isLocation: Bool { self != .signingExpiresSoon }
    }

    private(set) static var current: [Problem] = []

    /// The problems to report (pure). With location off, only the signing warning can show.
    nonisolated static func problems(locationOn: Bool, authorization: CLAuthorizationStatus,
                                     accuracy: CLAccuracyAuthorization, backgroundRefreshAvailable: Bool,
                                     lowPowerMode: Bool, signingExpiry: Date?, now: Date) -> [Problem] {
        var problems: [Problem] = []
        if locationOn {
            if authorization != .authorizedAlways { problems.append(.notAlways) }
            if accuracy != .fullAccuracy { problems.append(.notPrecise) }
            if !backgroundRefreshAvailable { problems.append(.backgroundRefreshOff) }
            if lowPowerMode { problems.append(.lowPowerMode) }
        }
        if let signingExpiry, signingExpiry.timeIntervalSince(now) < 2 * 86_400 { problems.append(.signingExpiresSoon) }
        return problems
    }

    // MARK: What Home says

    /// Home's one line waits for me, so only what really stops location goes there. Low Power Mode passes by itself,
    /// and so does Background App Refresh while it's on (iOS switches that off with it). Settings shows them all.
    nonisolated static func locationNeedsHome(_ problems: [Problem]) -> Bool {
        problems.contains {
            switch $0 {
            case .notAlways, .notPrecise: return true
            case .backgroundRefreshOff: return !problems.contains(.lowPowerMode)
            case .lowPowerMode, .signingExpiresSoon: return false
            }
        }
    }

    /// The app stops opening soon and the notification about it can't be seen.
    static var signingNeedsHome: Bool { saysSigningOnHome(current, notificationsReach: NotificationReach.shared.reaches) }

    /// - Parameter notificationsReach: nil while nobody knows. Then the notification does it, as always.
    nonisolated static func saysSigningOnHome(_ problems: [Problem], notificationsReach: Bool?) -> Bool {
        problems.contains(.signingExpiresSoon) && notificationsReach == false
    }

    static func run(manager: CLLocationManager) {
        let locationOn = LocationSetting.isOn
        let found = problems(locationOn: locationOn, authorization: manager.authorizationStatus,
                             accuracy: manager.accuracyAuthorization,
                             backgroundRefreshAvailable: UIApplication.shared.backgroundRefreshStatus == .available,
                             lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                             signingExpiry: SigningExpiry.date, now: Date())

        current = found
        NotificationReach.shared.read()
        var fields: [String: Any] = ["problems": found.map { "\($0)" }, "location": locationOn]
        if locationOn {
            fields["regions"] = manager.monitoredRegions.count
            fields["lastHeartbeat"] = VisitStore.lastHeartbeat()?.timeIntervalSince1970 ?? 0
        }
        TrackingLog.write("health", fields)

        for p in found where shouldAlert(p) {
            ClassReminders.postNow(title: p.isLocation ? "Class tracking needs a fix" : "Tendance needs a refresh",
                                   body: p.rawValue, id: "health:\(p)")
        }
    }

    /// The Location setting was turned off: drop location problems from the banner at once.
    static func clearLocationProblems() {
        current = current.filter { !$0.isLocation }
    }

    private static func shouldAlert(_ p: Problem) -> Bool {
        let key = "health.lastAlert.\(p)"
        let last = AppGroup.defaults.double(forKey: key)
        guard Date().timeIntervalSince1970 - last > 86_400 else { return false }
        AppGroup.defaults.set(Date().timeIntervalSince1970, forKey: key)
        return true
    }
}

/// Whether a notification can be seen, as the iPhone's settings say.
@MainActor
@Observable
final class NotificationReach {
    static let shared = NotificationReach()

    /// Nil until it was read.
    private(set) var reaches: Bool?

    func read() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let shown = [settings.alertSetting, settings.lockScreenSetting, settings.notificationCenterSetting]
            let found = Self.reaches(settings.authorizationStatus, showsSomewhere: shown.contains(.enabled))
            if found != reaches { reaches = found }
        }
    }

    nonisolated static func reaches(_ status: UNAuthorizationStatus, showsSomewhere: Bool) -> Bool {
        switch status {
        case .denied, .notDetermined: return false
        case .authorized, .provisional, .ephemeral: return showsSomewhere
        @unknown default: return showsSomewhere
        }
    }
}

/// Phase 1 only: reads the expiry of the free 7-day signing from the embedded provisioning profile.
enum SigningExpiry {
    static var date: Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let text = String(data: raw, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else { return nil }
        let plistText = String(text[start.lowerBound..<end.upperBound])
        guard let plist = try? PropertyListSerialization.propertyList(from: Data(plistText.utf8), format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }
}
