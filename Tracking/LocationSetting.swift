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

    /// What was saved; nil when nothing was, or it can't be read yet (`migrateIfNeeded`).
    static func stored(in defaults: UserDefaults = AppGroup.defaults) -> Bool? {
        defaults.object(forKey: key) as? Bool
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
    ///
    /// **Nil: nobody knows yet**, and nothing was saved. iOS keeps an app's saved settings locked from a
    /// restart until the phone is first unlocked, and they then read as if they were never saved. So with
    /// neither a setting nor a finished setup to read, it's only decided once the app is on screen
    /// (`isOnScreen`): a phone in use has been unlocked.
    @discardableResult
    static func migrateIfNeeded(setupDone: Bool, authorization: CLAuthorizationStatus, isOnScreen: Bool = false,
                                in defaults: UserDefaults = AppGroup.defaults) -> Bool? {
        if let stored = stored(in: defaults) { return stored }
        guard setupDone || isOnScreen else { return nil }
        let on = initialValue(setupDone: setupDone, authorization: authorization)
        defaults.set(on, forKey: key)
        TrackingLog.write("location.setting.initial", ["on": on, "setupDone": setupDone,
                                                       "auth": authorization.rawValue])
        return on
    }
}
