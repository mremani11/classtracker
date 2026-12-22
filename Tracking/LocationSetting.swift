import Foundation
import CoreLocation

/// Settings → Location ("Count classes without a photo"). **Off by default**: an in-class photo is
/// how a class counts, and location is an optional extra (docs/PRODUCT.md, "Location is optional").
///
/// All location work (the service session at launch, region monitoring, approach mode, the health
/// banner and the "Tracking needs a fix" alerts) happens only while this is on. `TrackingEngine`
/// checks it; screens read it to hide what only matters with location (hours, location hints).
///
/// Stored in the App Group defaults under a new key, so nothing saved before is touched.
enum LocationSetting {
    static let key = "location.enabled.v1"

    /// On or off. A phone that never decided is off (until `migrateIfNeeded` ran, see below).
    static func value(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: key)
    }

    static var isOn: Bool { value(in: AppGroup.defaults) }

    static func set(_ on: Bool, in defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(on, forKey: key)
    }

    /// The upgrade path: a phone that already finished the old (location-first) setup with location
    /// allowed keeps location on. A new install, or one where location was never allowed, starts off.
    static func initialValue(setupDone: Bool, authorization: CLAuthorizationStatus) -> Bool {
        guard setupDone else { return false }
        return authorization == .authorizedAlways || authorization == .authorizedWhenInUse
    }

    /// Decides the setting once, the first time this version runs, from what the phone already had.
    /// Later launches keep whatever the user chose. Returns the setting.
    @discardableResult
    static func migrateIfNeeded(setupDone: Bool, authorization: CLAuthorizationStatus,
                                in defaults: UserDefaults = AppGroup.defaults) -> Bool {
        if defaults.object(forKey: key) == nil {
            let on = initialValue(setupDone: setupDone, authorization: authorization)
            defaults.set(on, forKey: key)
            TrackingLog.write("location.setting.initial", ["on": on, "setupDone": setupDone,
                                                           "auth": authorization.rawValue])
        }
        return value(in: defaults)
    }
}
