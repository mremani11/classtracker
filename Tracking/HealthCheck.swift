import Foundation
import CoreLocation
import UIKit

/// Runs on every wake. Anything that silently breaks background tracking gets an alert at once
/// (at most once a day per problem) and a red banner in the app.
@MainActor
enum HealthCheck {
    enum Problem: String, CaseIterable {
        case notAlways = "Location isn't set to Always, so classes can't be logged in the background."
        case notPrecise = "Precise Location is off. Class zones don't work without it."
        case backgroundRefreshOff = "Background App Refresh is off for Class Tracker, so iOS may not wake it."
        case lowPowerMode = "Low Power Mode is on. Tracking may be less reliable until it's off."
        case signingExpiresSoon = "Class Tracker's 7-day signing runs out soon. Open SideStore to refresh it."
    }

    private(set) static var current: [Problem] = []

    static func run(manager: CLLocationManager) {
        var problems: [Problem] = []
        if manager.authorizationStatus != .authorizedAlways { problems.append(.notAlways) }
        if manager.accuracyAuthorization != .fullAccuracy { problems.append(.notPrecise) }
        if UIApplication.shared.backgroundRefreshStatus != .available { problems.append(.backgroundRefreshOff) }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { problems.append(.lowPowerMode) }
        if let expiry = SigningExpiry.date, expiry.timeIntervalSinceNow < 2 * 86_400 { problems.append(.signingExpiresSoon) }

        current = problems
        TrackingLog.write("health", [
            "problems": problems.map { "\($0)" },
            "regions": manager.monitoredRegions.count,
            "lastHeartbeat": VisitStore.lastHeartbeat()?.timeIntervalSince1970 ?? 0,
        ])

        for p in problems where shouldAlert(p) {
            BackupReminders.postNow(title: "Class tracking needs a fix", body: p.rawValue, id: "health:\(p)")
        }
    }

    private static func shouldAlert(_ p: Problem) -> Bool {
        let key = "health.lastAlert.\(p)"
        let last = AppGroup.defaults.double(forKey: key)
        guard Date().timeIntervalSince1970 - last > 86_400 else { return false }
        AppGroup.defaults.set(Date().timeIntervalSince1970, forKey: key)
        return true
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
