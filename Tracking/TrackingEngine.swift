import Foundation
import CoreLocation
import UIKit
import ClassDomain

/// The layered tracker from the spec's "Automatic tracking" section.
///
/// Outside class times the app reads no location. iOS itself watches the places of the timetable and wakes
/// the app when I reach or leave one, without saying where I am: home ring exit · campus ring entry ·
/// building zone entry. That can't go: nothing else wakes the app before a class, and only while it's awake
/// can it see a class. (Significant-change and visit monitoring, which reported coordinates all day, are gone.)
/// On any wake within 45 minutes of a class, or during one, it runs low-power continuous updates so that it is
/// still awake when the class starts. What they say before the class's own window (`watchStart`) is dropped
/// unread; inside it they give arrival, minutes present and leaving. Only those times are kept, never a
/// coordinate, and none of it is in the log (`LogPrivacy`). The Location screen says the same.
///
/// Call `TrackingEngine.shared.bootstrap()` as the FIRST line of
/// `application(_:didFinishLaunchingWithOptions:)`, before any other work.
///
/// **Location is optional** (Settings → Location, `LocationSetting`, off by default). Every piece of
/// location work here (the service session, regions, approach mode, reconcile, health alerts, the
/// swipe-away warning) runs only while it is on.
/// The schedule, class-start reminders and the record store work either way.
@MainActor
final class TrackingEngine: NSObject {
    static let shared = TrackingEngine()

    // Tunables (from the spec; adjust after the tests).
    nonisolated static let approachWindow: TimeInterval = 45 * 60
    static let worstUsableAccuracy: CLLocationAccuracy = 200
    static let leaveConfirmation: TimeInterval = 3 * 60
    static let sampleInterval: TimeInterval = 5 * 60
    static let maxRegions = 20

    private let manager = CLLocationManager()
    private var serviceSession: AnyObject?          // CLServiceSession on iOS 18+
    private var sampleTimer: Timer?
    private var stopTimer: Timer?
    private var windowTimer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var servicesStarted = false
    private(set) var isTrackingContinuously = false
    /// The app started before its saved data could be read (`LocationSetting.migrateIfNeeded`), so the
    /// setting isn't known. Until it is, no location work is started and none is stopped, and nobody may
    /// take the empty schedule for the real one.
    private(set) var isSavedDataUnread = false

    /// Posted (on the main actor) whenever location authorization or accuracy changes.
    static let authorizationChanged = Notification.Name("TrackingEngine.authorizationChanged")

    var schedule: Schedule {
        get {
            SavedJSON.read(Schedule.self, key: "schedule.v1", from: AppGroup.defaults) ?? Schedule()
        }
        set {
            var newValue = newValue
            // A class added, moved or imported during a break is off too.
            if let breaks = BreakStore.read() { newValue.applyBreaks(breaks, now: .now) }
            if let data = try? JSONEncoder().encode(newValue) { AppGroup.defaults.set(data, forKey: "schedule.v1") }
            // When each meeting was added, so the backfill never fills classes from before that.
            ResultBackfill.noteMeetings(newValue.meetings.map(\.id))
            refreshRegions()   // no-op with location off
            ClassReminders.reschedule(schedule: newValue)
            // A class saved for "soon" should start approach mode now, not at the next wake
            // (iOS sends no region entry if you are already inside the zone when it is registered).
            if servicesStarted { evaluate(trigger: "schedule") }
        }
    }

    /// There is a timetable, and it can't be read: it only looks empty.
    var isScheduleUnreadable: Bool { SavedJSON.isUnreadable(Schedule.self, key: "schedule.v1", in: AppGroup.defaults) }

    // MARK: Launch

    /// Must run within a few seconds of every launch (Apple DTS), so it does the minimum first.
    func bootstrap(launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) {
        TrackingLog.removeOldPlaces()

        // 0. Location is a setting. Decided once for phones that already had location working
        //    (finished the old setup with location allowed); everyone else starts with it off.
        let setting = readSetting(isOnScreen: false)

        // 1. Re-take the "always" session immediately (only with location on).
        if setting == true { takeServiceSession() }

        // 2. Configure the manager and resume every service iOS may relaunch us for.
        manager.delegate = self
        stopAllDayReports()
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = false
        manager.activityType = .other

        let reason = launchOptions?[.location] != nil ? "location" : "other"
        TrackingLog.write("launch", ["reason": reason, "appState": UIApplication.shared.applicationState.rawValue,
                                     "auth": manager.authorizationStatus.rawValue,
                                     "appGroup": AppGroup.isAvailable, "location": setting == true,
                                     "settingRead": setting != nil])

        isSavedDataUnread = setting == nil
        if let setting { resume(locationOn: setting, trigger: "launch") }
    }

    private func readSetting(isOnScreen: Bool) -> Bool? {
        LocationSetting.migrateIfNeeded(setupDone: UserDefaults.standard.bool(forKey: SetupView.doneKey),
                                        authorization: manager.authorizationStatus, isOnScreen: isOnScreen)
    }

    /// Finishes a launch that couldn't read the saved data. Called when the phone is unlocked, when the app
    /// comes to the front and on location events; free when all is well. True when it just worked.
    @discardableResult
    func readSavedDataAgain(isOnScreen: Bool) -> Bool {
        guard isSavedDataUnread, let setting = readSetting(isOnScreen: isOnScreen) else { return false }
        isSavedDataUnread = false
        TrackingLog.write("launch.saved_data_read", ["location": setting])
        resume(locationOn: setting, trigger: "saved-data")
        CLMonitorAB.shared.start()   // does nothing with location off
        NotificationCenter.default.post(name: Self.authorizationChanged, object: nil)
        return true
    }

    private func resume(locationOn: Bool, trigger: String) {
        guard locationOn else {
            // iOS keeps significant-change, visit and region monitoring registered across launches,
            // and the old build started them whenever location was allowed. Remove them here, or iOS
            // keeps relaunching the app for location events while the setting is off.
            TrackingLog.write("launch.location_off")
            stopAllLocationWork(trigger: trigger)
            CLMonitorAB.shared.removeLeftovers()
            return
        }
        guard manager.authorizationStatus != .notDetermined else {
            TrackingLog.write("launch.skipped_not_authorized")
            return
        }
        startServices(trigger: trigger)
    }

    /// Resumes every background service. Runs at launch, and again when turning the Location setting
    /// on grants permission (otherwise tracking would only start after the next relaunch).
    private func startServices(trigger: String) {
        guard LocationSetting.isOn else { return }
        takeServiceSession()
        if !servicesStarted {
            servicesStarted = true
            TrackingLog.write("services.start", ["trigger": trigger])
        }
        VisitStore.heartbeat()

        // 3. Everything else: keep ~30 s of runtime for it (DTS: the wake window can be near zero).
        beginBackgroundWindow()
        refreshRegions()
        HealthCheck.run(manager: manager)
        evaluate(trigger: trigger)
        reconcile()
    }

    /// Earlier versions had iOS report where I was all day. It keeps such a request until it's taken back, also
    /// across launches and updates.
    private func stopAllDayReports() {
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopMonitoringVisits()
    }

    private func takeServiceSession() {
        guard serviceSession == nil else { return }
        if #available(iOS 18.0, *) {
            serviceSession = CLServiceSession(authorization: .always)
        }
    }

    // MARK: The Location setting

    /// Settings → Location. Turning it on asks for permission at that moment (While Using first;
    /// the Location screen then offers Always) and starts tracking once allowed. Turning it off
    /// stops every location service and clears the location health problems and what the log has from it.
    func setLocationEnabled(_ on: Bool) {
        isSavedDataUnread = false   // decided now, by the user
        if on {
            LocationSetting.set(true)
            TrackingLog.write("location.setting", ["on": true, "auth": manager.authorizationStatus.rawValue])
            manager.delegate = self
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()   // the auth callback then starts services
            case .authorizedAlways, .authorizedWhenInUse:
                startServices(trigger: "setting")
            default:
                HealthCheck.run(manager: manager)          // denied or restricted: the screen links to Settings
            }
            CLMonitorAB.shared.start()
        } else {
            // Finish what location already saw, then stop everything.
            reconcile()
            LocationSetting.set(false)
            TrackingLog.write("location.setting", ["on": false])
            stopAllLocationWork(trigger: "setting")
            AppGroup.defaults.removeObject(forKey: Self.pushReadingsKey)
            TrackingLog.removeLocation()
        }
        NotificationCenter.default.post(name: Self.authorizationChanged, object: nil)
    }

    /// Asks for Always (from the Location screen, after While Using was granted).
    func requestAlwaysUpgrade() {
        manager.requestAlwaysAuthorization()
    }

    /// Stops every location service, including ones left registered by an earlier launch or build
    /// (stopping a service that isn't running is harmless).
    private func stopAllLocationWork(trigger: String) {
        if isTrackingContinuously { stopContinuous(reason: "setting-off") }
        manager.stopUpdatingLocation()
        stopAllDayReports()
        let regions = manager.monitoredRegions
        for region in regions { manager.stopMonitoring(for: region) }
        servicesStarted = false
        serviceSession = nil
        CLMonitorAB.shared.stop()
        HealthCheck.clearLocationProblems()
        TrackingLog.write("services.stop", ["trigger": trigger, "regions": regions.count])
    }

    /// A region event with the setting off: that region was left over, so stop watching it.
    private func dropLeftoverRegion(_ region: CLRegion) {
        guard LocationSetting.stored() == false else { return }   // off, not just unknown
        manager.stopMonitoring(for: region)
        TrackingLog.write("region.dropped_location_off")
    }

    // MARK: Read-only state for the test UI (screens never touch CoreLocation directly)

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }
    var accuracyAuthorization: CLAccuracyAuthorization { manager.accuracyAuthorization }
    var lastKnownLocation: CLLocation? { manager.location }
    var monitoredRegionIdentifiers: [String] { manager.monitoredRegions.map(\.identifier).sorted() }

    /// One-shot reading (the result arrives through the delegate and updates `lastKnownLocation`).
    /// Callers gate it on the Location setting; only the Debug "Test classes" screen, an explicit
    /// developer action, asks with the setting off.
    func requestOneLocation() {
        manager.requestLocation()
    }

    /// Re-runs the health checks (the app calls this when it comes to the foreground).
    func runHealthCheck() {
        HealthCheck.run(manager: manager)
    }

    // MARK: Decision point (runs on every wake and every location reading)

    private func evaluate(trigger: String, location: CLLocation? = nil) {
        // A one-off reading (the timetable's place picker) must not start tracking with location off.
        guard LocationSetting.isOn else { return }
        let now = Date()
        let sched = schedule

        // Classes without a place are left to the photo path.
        if let current = sched.currentOccurrence(at: now, trackable: true) {
            startContinuous(until: current.watchEnd, reason: "in-class:\(trigger)")
            if let loc = location ?? manager.location, Self.isUsable(loc.timestamp, for: current) {
                handle(location: loc, for: current)
            } else if location == nil {
                manager.requestLocation()   // the last one is from before this class
            }
        } else if let next = sched.upcomingOccurrence(within: Self.approachWindow, at: now, trackable: true) {
            // Only to stay awake: what comes in before `watchStart` isn't looked at.
            startContinuous(until: next.watchEnd, reason: "approach:\(trigger)")
            wake(at: next.watchStart)
        } else if isTrackingContinuously {
            stopContinuous(reason: "no-class:\(trigger)")
        }
    }

    /// A reading says something about a class only when it's from its own window.
    nonisolated static func isUsable(_ time: Date, for occ: ClassOccurrence) -> Bool { occ.watchStart <= time && time <= occ.watchEnd }

    /// The class's window opens: from now on readings count.
    private func wake(at date: Date) {
        windowTimer?.invalidate()
        windowTimer = Timer.scheduledTimer(withTimeInterval: max(1, date.timeIntervalSinceNow + 1), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.evaluate(trigger: "window") }
        }
    }

    // MARK: Continuous low-power updates (approach mode + in class)

    private func startContinuous(until end: Date, reason: String) {
        if !isTrackingContinuously {
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.distanceFilter = 15
            manager.startUpdatingLocation()
            isTrackingContinuously = true
            TrackingLog.write("continuous.start", ["reason": reason, "until": end.timeIntervalSince1970])
        }
        sampleTimer?.invalidate()
        sampleTimer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        stopTimer?.invalidate()
        stopTimer = Timer.scheduledTimer(withTimeInterval: max(60, end.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.reconcile()
                ClassReminders.refresh()   // location settled it: no "Were you there?"
                self?.evaluate(trigger: "stop-timer")
            }
        }
    }

    private func stopContinuous(reason: String) {
        manager.stopUpdatingLocation()
        sampleTimer?.invalidate(); sampleTimer = nil
        stopTimer?.invalidate(); stopTimer = nil
        windowTimer?.invalidate(); windowTimer = nil
        isTrackingContinuously = false
        TrackingLog.write("continuous.stop", ["reason": reason])
    }

    /// While stationary the distance filter sends nothing, so record presence from the latest fix.
    private func sample() {
        VisitStore.heartbeat()
        guard let current = schedule.currentOccurrence(trackable: true) else { evaluate(trigger: "sample"); return }
        if let loc = manager.location, loc.timestamp.timeIntervalSinceNow > -Self.sampleInterval * 2,
           Self.isUsable(loc.timestamp, for: current) {
            handle(location: loc, for: current)
        } else {
            manager.requestLocation()
        }
    }

    // MARK: Presence logic

    private func handle(location: CLLocation, for occ: ClassOccurrence) {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.worstUsableAccuracy else {
            TrackingLog.write("reading.ignored")
            return
        }
        guard let place = schedule.place(id: occ.meeting.placeID) else { return }

        let distance = place.distance(to: location)
        let inside = distance <= place.radius + min(location.horizontalAccuracy, 100)
        let t = location.timestamp
        let existing = VisitStore.get(occ.id)
        let predates = existing == nil && ResultBackfill.predatesTimetable(occ)
        // Added to the timetable after it started, and I'm not there: no record, so no result (`reconcile`).
        if predates && !inside { return }
        var rec = existing ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                          scheduledStart: occ.start, scheduledEnd: occ.end)
        // I am there: the minutes can count it, but the ones before it was added weren't measured.
        if predates { rec.partUnwatched = true }
        let simulated = location.sourceInformation?.isSimulatedBySoftware == true
        if simulated { rec.usedSimulatedLocation = true }
        TrackingLog.write("presence", ["class": occ.meeting.className, "inside": inside, "simulated": simulated])

        if inside {
            if rec.arrival == nil {
                rec.arrival = t
                TrackingLog.write("arrival", ["class": occ.meeting.className])
            }
            if let last = rec.lastInside, rec.leftAt == nil, t.timeIntervalSince(last) <= 15 * 60 {
                extendLastInterval(&rec, to: t, from: last)
            } else {
                rec.intervals.append(PresenceInterval(start: t, end: t))
                rec.leftAt = nil
            }
            rec.lastInside = t
            rec.outsideSince = nil
        } else if rec.arrival != nil, rec.leftAt == nil {
            // Leaving needs two outside readings at least 3 minutes apart (indoor GPS jumps).
            if let firstOut = rec.outsideSince {
                if t.timeIntervalSince(firstOut) >= Self.leaveConfirmation {
                    rec.leftAt = rec.lastInside ?? firstOut
                    TrackingLog.write("leave", ["class": occ.meeting.className, "minutes": rec.minutesPresent])
                }
            } else {
                rec.outsideSince = t
            }
        }
        VisitStore.put(rec)
    }

    private func extendLastInterval(_ rec: inout VisitRecord, to t: Date, from last: Date) {
        guard !rec.intervals.isEmpty else { rec.intervals = [PresenceInterval(start: last, end: t)]; return }
        rec.intervals[rec.intervals.count - 1].end = t
    }

    // MARK: Final status for finished classes

    /// The tracker's verdict on finished classes. Location only: without it, `ResultBackfill`
    /// gives every past class its result. What each one becomes is `LocationVerdict`: a class it
    /// couldn't have seen (no place, or put back on after it had started) ends Unsure, never Missed.
    func reconcile(now: Date = .now) {
        guard LocationSetting.isOn else { return }
        foldPushReadings()
        let schedule = self.schedule
        for occ in schedule.occurrences(from: now.addingTimeInterval(-2 * 86_400), days: 3) where occ.watchEnd < now {
            let existing = VisitStore.get(occ.id)
            // Never a result for a class from before it was added to the timetable.
            if existing == nil, ResultBackfill.predatesTimetable(occ) { continue }
            var rec = existing ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                              scheduledStart: occ.start, scheduledEnd: occ.end)
            guard rec.status == .watching else { continue }

            var leaveUnseen = false
            if rec.arrival != nil, rec.leftAt == nil, let last = rec.lastInside, !rec.intervals.isEmpty {
                // Arrival seen, leave never seen: cap at the scheduled end, flag as estimated
                // (only when the app stopped hearing from you, not when it watched you leave).
                let watchedToEnd = VisitStore.wasAlive(between: occ.end.addingTimeInterval(-10 * 60), and: occ.watchEnd)
                if !watchedToEnd {
                    rec.intervals[rec.intervals.count - 1].end = max(last, occ.end)
                    leaveUnseen = true
                }
            }

            let verdict = LocationVerdict.status(
                hasPlace: schedule.canTrack(occ), partUnwatched: rec.partUnwatched == true,
                checkedInLate: rec.checkInTappedAt != nil, leaveUnseen: leaveUnseen, sawArrival: rec.arrival != nil,
                attended: rec.attended, appWasWatching: VisitStore.wasAlive(between: occ.watchStart, and: occ.watchEnd))
            rec.status = VisitRecord.Status(rawValue: verdict.rawValue) ?? .unverified   // same raw values
            VisitStore.put(rec)
            TrackingLog.write("final", ["class": occ.meeting.className, "status": rec.status.rawValue,
                                        "minutes": rec.minutesPresent, "simulated": rec.usedSimulatedLocation])
        }
    }

    private static let pushReadingsKey = "pushReadings.v1"

    /// Phase 2: readings the location push extension stored while the app wasn't running.
    private func foldPushReadings() {
        let key = Self.pushReadingsKey
        guard let readings = AppGroup.defaults.array(forKey: key) as? [[String: Any]], !readings.isEmpty else { return }
        AppGroup.defaults.removeObject(forKey: key)
        let occs = schedule.occurrences(from: Date().addingTimeInterval(-2 * 86_400), days: 3)
        for r in readings {
            guard let id = r["occurrenceID"] as? String, let occ = occs.first(where: { $0.id == id }),
                  let t = r["t"] as? Double, let lat = r["lat"] as? Double, let lon = r["lon"] as? Double,
                  let acc = r["acc"] as? Double,
                  Self.isUsable(Date(timeIntervalSince1970: t), for: occ) else { continue }
            let loc = CLLocation(coordinate: .init(latitude: lat, longitude: lon), altitude: 0,
                                 horizontalAccuracy: acc, verticalAccuracy: -1,
                                 timestamp: Date(timeIntervalSince1970: t))
            VisitStore.heartbeat(loc.timestamp)   // the system was watching at that moment
            handle(location: loc, for: occ)
            TrackingLog.write("push_reading", ["class": occ.meeting.className])
        }
    }

    // MARK: Regions (classic API; at most 20)

    func refreshRegions() {
        guard LocationSetting.isOn else { return }
        let sched = schedule
        let today = Date()
        let soon = Set(sched.occurrences(from: today, days: 2).map(\.meeting.placeID))
        let places = sched.placesToWatch(now: today)
        let rings = places.filter { $0.kind != .building }
        let buildings = places.filter { $0.kind == .building }
        let budget = max(0, Self.maxRegions - rings.count)   // prefix() traps on a negative count
        let chosen = rings + (buildings.count <= budget ? buildings : buildings.filter { soon.contains($0.id) }.prefix(budget).map { $0 })

        let wanted = Set(chosen.map(\.regionIdentifier))
        for region in manager.monitoredRegions where !wanted.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        let existing = Set(manager.monitoredRegions.map(\.identifier))
        for place in chosen where !existing.contains(place.regionIdentifier) {
            let r = CLCircularRegion(center: place.center,
                                     radius: min(place.radius, manager.maximumRegionMonitoringDistance),
                                     identifier: place.regionIdentifier)
            r.notifyOnEntry = true
            r.notifyOnExit = true
            manager.startMonitoring(for: r)
        }
        TrackingLog.write("regions", ["count": chosen.count])
    }

    // MARK: Swipe-away warning

    /// Call from `applicationWillTerminate`. Only runs if the app was alive (e.g. tracking in class).
    func appWillTerminate() {
        TrackingLog.write("will_terminate", ["tracking": isTrackingContinuously])
        guard LocationSetting.isOn else { return }
        ClassReminders.postNow(title: "Tracking is off",
                               body: "You closed Tendance, so it can't log class until you open it again.")
    }

    // MARK: Runtime window

    private func beginBackgroundWindow() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "tracking.wake") { [weak self] in
            Task { @MainActor in self?.endBackgroundWindow() }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            self.endBackgroundWindow()
        }
    }

    private func endBackgroundWindow() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

// MARK: - CLLocationManagerDelegate

extension TrackingEngine: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            // With the setting off, a reading (a one-off from the Debug screen, or one already
            // in flight when it was turned off) is neither logged nor used; `manager.location`
            // still holds it for that screen.
            guard LocationSetting.isOn else { return }
            VisitStore.heartbeat()
            for loc in locations { self.evaluate(trigger: "reading", location: loc) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        Task { @MainActor in
            self.readSavedDataAgain(isOnScreen: false)
            guard LocationSetting.isOn else { self.dropLeftoverRegion(region); return }
            TrackingLog.write("region.enter")
            self.beginBackgroundWindow()
            self.evaluate(trigger: "enter")
            self.refreshRegions()   // which 20 are watched depends on the day
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        Task { @MainActor in
            self.readSavedDataAgain(isOnScreen: false)
            guard LocationSetting.isOn else { self.dropLeftoverRegion(region); return }
            TrackingLog.write("region.exit")
            self.beginBackgroundWindow()
            self.evaluate(trigger: "exit")
            self.refreshRegions()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        Task { @MainActor in
            guard LocationSetting.isOn else { self.dropLeftoverRegion(region); return }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        Task { @MainActor in TrackingLog.write("region.fail", ["code": (error as NSError).code]) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in TrackingLog.write("location.fail", ["code": (error as NSError).code]) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = self.manager.authorizationStatus
            TrackingLog.write("auth", ["status": status.rawValue,
                                       "precise": self.manager.accuracyAuthorization == .fullAccuracy])
            // iOS also calls this right after bootstrap sets the delegate; only start once.
            // With the Location setting off, a change of permission starts nothing.
            if LocationSetting.isOn {
                if !self.servicesStarted, status == .authorizedAlways || status == .authorizedWhenInUse {
                    self.startServices(trigger: "auth")
                    CLMonitorAB.shared.start()
                } else {
                    HealthCheck.run(manager: self.manager)
                }
            }
            NotificationCenter.default.post(name: TrackingEngine.authorizationChanged, object: nil)
        }
    }
}
