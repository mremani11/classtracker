import Foundation
import CoreLocation
import UIKit

/// The layered tracker from the spec's "Automatic tracking" section.
///
/// Wake-ups (any one is enough):  home ring exit · significant-change (~500 m) · campus ring entry ·
/// building zone entry · visit delivery · backup-reminder tap · (phase 2) location push.
/// On any wake within 45 minutes of a class, or during one, it runs low-power continuous
/// updates so arrival, minutes present and leaving come from real readings.
///
/// Call `TrackingEngine.shared.bootstrap()` as the FIRST line of
/// `application(_:didFinishLaunchingWithOptions:)`, before any other work.
@MainActor
final class TrackingEngine: NSObject {
    static let shared = TrackingEngine()

    // Tunables (from the spec; adjust after the tests).
    static let approachWindow: TimeInterval = 45 * 60
    static let worstUsableAccuracy: CLLocationAccuracy = 200
    static let leaveConfirmation: TimeInterval = 3 * 60
    static let sampleInterval: TimeInterval = 5 * 60
    static let maxRegions = 20

    private let manager = CLLocationManager()
    private var serviceSession: AnyObject?          // CLServiceSession on iOS 18+
    private var sampleTimer: Timer?
    private var stopTimer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var servicesStarted = false
    private(set) var isTrackingContinuously = false

    /// Posted (on the main actor) whenever location authorization or accuracy changes.
    static let authorizationChanged = Notification.Name("TrackingEngine.authorizationChanged")

    var schedule: Schedule {
        get {
            guard let data = AppGroup.defaults.data(forKey: "schedule.v1"),
                  let s = try? JSONDecoder().decode(Schedule.self, from: data) else { return Schedule() }
            return s
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { AppGroup.defaults.set(data, forKey: "schedule.v1") }
            refreshRegions()
            BackupReminders.rescheduleWeek(schedule: newValue)
            // A class saved for "soon" should start approach mode now, not at the next wake
            // (iOS sends no region entry if you are already inside the zone when it is registered).
            if servicesStarted { evaluate(trigger: "schedule") }
        }
    }

    // MARK: Launch

    /// Must run within a few seconds of every launch (Apple DTS), so it does the minimum first.
    func bootstrap(launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) {
        // 1. Re-take the "always" session immediately.
        if #available(iOS 18.0, *) {
            serviceSession = CLServiceSession(authorization: .always)
        }

        // 2. Configure the manager and resume every service iOS may relaunch us for.
        manager.delegate = self
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = false
        manager.activityType = .other

        let reason = launchOptions?[.location] != nil ? "location" : "other"
        TrackingLog.write("launch", ["reason": reason, "appState": UIApplication.shared.applicationState.rawValue,
                                     "auth": manager.authorizationStatus.rawValue,
                                     "appGroup": AppGroup.isAvailable])

        guard manager.authorizationStatus != .notDetermined else {
            TrackingLog.write("launch.skipped_not_authorized")
            return
        }
        startServices(trigger: "launch")
    }

    /// Resumes every background service. Runs at launch, and again when setup grants permission
    /// (otherwise a first install would only start tracking after the next relaunch).
    private func startServices(trigger: String) {
        if !servicesStarted {
            manager.startMonitoringSignificantLocationChanges()
            manager.startMonitoringVisits()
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

    /// Call from the setup screen, with the app on screen.
    func requestPermissionsDuringSetup() {
        manager.delegate = self
        manager.requestWhenInUseAuthorization()   // iOS asks for Always in a second step
    }

    func requestAlwaysUpgrade() {
        manager.requestAlwaysAuthorization()
    }

    // MARK: Read-only state for the test UI (screens never touch CoreLocation directly)

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }
    var accuracyAuthorization: CLAccuracyAuthorization { manager.accuracyAuthorization }
    var lastKnownLocation: CLLocation? { manager.location }
    var monitoredRegionIdentifiers: [String] { manager.monitoredRegions.map(\.identifier).sorted() }

    /// One-shot reading (the result arrives through the delegate and updates `lastKnownLocation`).
    func requestOneLocation() {
        manager.requestLocation()
    }

    /// Re-runs the health checks (the app calls this when it comes to the foreground).
    func runHealthCheck() {
        HealthCheck.run(manager: manager)
    }

    // MARK: Decision point (runs on every wake and every location reading)

    private func evaluate(trigger: String, location: CLLocation? = nil) {
        let now = Date()
        let sched = schedule

        if let current = sched.currentOccurrence(at: now) {
            startContinuous(until: current.watchEnd, reason: "in-class:\(trigger)")
            if let loc = location ?? manager.location { handle(location: loc, for: current) }
        } else if let next = sched.upcomingOccurrence(within: Self.approachWindow, at: now) {
            startContinuous(until: next.watchEnd, reason: "approach:\(trigger)")
        } else if isTrackingContinuously {
            stopContinuous(reason: "no-class:\(trigger)")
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
                self?.evaluate(trigger: "stop-timer")
            }
        }
    }

    private func stopContinuous(reason: String) {
        manager.stopUpdatingLocation()
        sampleTimer?.invalidate(); sampleTimer = nil
        stopTimer?.invalidate(); stopTimer = nil
        isTrackingContinuously = false
        TrackingLog.write("continuous.stop", ["reason": reason])
    }

    /// While stationary the distance filter sends nothing, so record presence from the latest fix.
    private func sample() {
        VisitStore.heartbeat()
        guard let current = schedule.currentOccurrence() else { evaluate(trigger: "sample"); return }
        if let loc = manager.location, loc.timestamp.timeIntervalSinceNow > -Self.sampleInterval * 2 {
            handle(location: loc, for: current)
        } else {
            manager.requestLocation()
        }
    }

    // MARK: Presence logic

    private func handle(location: CLLocation, for occ: ClassOccurrence) {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.worstUsableAccuracy else {
            TrackingLog.write("reading.ignored", ["acc": location.horizontalAccuracy])
            return
        }
        guard let place = schedule.place(id: occ.meeting.placeID) else { return }

        let distance = place.distance(to: location)
        let inside = distance <= place.radius + min(location.horizontalAccuracy, 100)
        let t = location.timestamp
        var rec = VisitStore.get(occ.id) ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                                       scheduledStart: occ.start, scheduledEnd: occ.end)
        let simulated = location.sourceInformation?.isSimulatedBySoftware == true
        if simulated { rec.usedSimulatedLocation = true }
        TrackingLog.write("presence", ["class": occ.meeting.className, "dist": Int(distance), "inside": inside,
                                       "acc": Int(location.horizontalAccuracy), "simulated": simulated])

        if inside {
            if rec.arrival == nil {
                rec.arrival = t
                BackupReminders.cancel(for: occ)
                TrackingLog.write("arrival", ["class": occ.meeting.className, "dist": Int(distance)])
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
        // Hook (Step 2 photos): random in-class photo nudge, posted at most once per class,
        // only after an arrival. Pure timing logic in Photos/PhotoNudge.swift.
        PhotoNudgeService.evaluate(occurrence: occ, record: rec)
    }

    private func extendLastInterval(_ rec: inout VisitRecord, to t: Date, from last: Date) {
        guard !rec.intervals.isEmpty else { rec.intervals = [PresenceInterval(start: last, end: t)]; return }
        rec.intervals[rec.intervals.count - 1].end = t
    }

    /// The user tapped "I'm here" on the backup reminder (app is now in the foreground).
    func lateCheckIn(occurrenceID: String) {
        manager.requestLocation()
        guard let occ = schedule.occurrences(on: .now).first(where: { $0.id == occurrenceID }) else { return }
        var rec = VisitStore.get(occ.id) ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                                       scheduledStart: occ.start, scheduledEnd: occ.end)
        rec.checkInTappedAt = .now
        VisitStore.put(rec)
        TrackingLog.write("late_checkin.tap", ["class": occ.meeting.className])
        evaluate(trigger: "late-checkin")   // the next reading inside the radius logs the arrival
    }

    // MARK: Final status for finished classes

    func reconcile(now: Date = .now) {
        foldPushReadings()
        for occ in schedule.occurrences(from: now.addingTimeInterval(-2 * 86_400), days: 3) where occ.watchEnd < now {
            var rec = VisitStore.get(occ.id) ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                                           scheduledStart: occ.start, scheduledEnd: occ.end)
            guard rec.status == .watching else { continue }

            if rec.arrival != nil, rec.leftAt == nil, let last = rec.lastInside, !rec.intervals.isEmpty {
                // Arrival seen, leave never seen: cap at the scheduled end, flag as estimated
                // (only when the app stopped hearing from you, not when it watched you leave).
                let watchedToEnd = VisitStore.wasAlive(between: occ.end.addingTimeInterval(-10 * 60), and: occ.watchEnd)
                if !watchedToEnd {
                    rec.intervals[rec.intervals.count - 1].end = max(last, occ.end)
                    rec.status = .estimated
                }
            }

            if rec.status == .watching {
                if rec.checkInTappedAt != nil {
                    rec.status = .lateCheckIn
                } else if rec.arrival != nil {
                    rec.status = rec.attended ? .verified : .missed
                } else if VisitStore.wasAlive(between: occ.watchStart, and: occ.watchEnd) {
                    rec.status = .missed          // the app was watching and never saw you
                } else {
                    rec.status = .unverified      // the app was not running: never a silent miss
                }
            }
            VisitStore.put(rec)
            TrackingLog.write("final", ["class": occ.meeting.className, "status": rec.status.rawValue,
                                        "minutes": rec.minutesPresent, "simulated": rec.usedSimulatedLocation])
        }
    }

    /// Phase 2: readings the location push extension stored while the app wasn't running.
    private func foldPushReadings() {
        let key = "pushReadings.v1"
        guard let readings = AppGroup.defaults.array(forKey: key) as? [[String: Any]], !readings.isEmpty else { return }
        AppGroup.defaults.removeObject(forKey: key)
        let occs = schedule.occurrences(from: Date().addingTimeInterval(-2 * 86_400), days: 3)
        for r in readings {
            guard let id = r["occurrenceID"] as? String, let occ = occs.first(where: { $0.id == id }),
                  let t = r["t"] as? Double, let lat = r["lat"] as? Double, let lon = r["lon"] as? Double,
                  let acc = r["acc"] as? Double else { continue }
            let loc = CLLocation(coordinate: .init(latitude: lat, longitude: lon), altitude: 0,
                                 horizontalAccuracy: acc, verticalAccuracy: -1,
                                 timestamp: Date(timeIntervalSince1970: t))
            VisitStore.heartbeat(loc.timestamp)   // the system was watching at that moment
            handle(location: loc, for: occ)
            TrackingLog.write("push_reading", ["class": occ.meeting.className, "acc": acc])
        }
    }

    // MARK: Regions (classic API; at most 20)

    func refreshRegions() {
        let sched = schedule
        let today = Date()
        let soon = Set(sched.occurrences(from: today, days: 2).map(\.meeting.placeID))
        let rings = sched.places.filter { $0.kind != .building }
        let buildings = sched.places.filter { $0.kind == .building }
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
        TrackingLog.write("regions", ["count": chosen.count, "ids": chosen.map(\.regionIdentifier)])
    }

    // MARK: Swipe-away warning

    /// Call from `applicationWillTerminate`. Only runs if the app was alive (e.g. tracking in class).
    func appWillTerminate() {
        TrackingLog.write("will_terminate", ["tracking": isTrackingContinuously])
        BackupReminders.postNow(title: "Tracking is off",
                                body: "You closed Class Tracker, so it can't log class until you open it again.")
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
            VisitStore.heartbeat()
            for loc in locations {
                // Every reading is logged with the simulated-location flag (GeoPort/pymobiledevice3 tests).
                TrackingLog.write("reading", [
                    "lat": (loc.coordinate.latitude * 100_000).rounded() / 100_000,
                    "lon": (loc.coordinate.longitude * 100_000).rounded() / 100_000,
                    "acc": Int(loc.horizontalAccuracy),
                    "age": Int(-loc.timestamp.timeIntervalSinceNow),
                    "simulated": loc.sourceInformation?.isSimulatedBySoftware == true,
                    "continuous": self.isTrackingContinuously,
                ])
                self.evaluate(trigger: "reading", location: loc)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        Task { @MainActor in
            TrackingLog.write("region.enter", ["id": region.identifier])
            self.beginBackgroundWindow()
            self.manager.requestLocation()
            self.evaluate(trigger: "enter:\(region.identifier)")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        Task { @MainActor in
            TrackingLog.write("region.exit", ["id": region.identifier])
            self.beginBackgroundWindow()
            self.evaluate(trigger: "exit:\(region.identifier)")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        Task { @MainActor in TrackingLog.write("region.state", ["id": region.identifier, "state": state.rawValue]) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        Task { @MainActor in
            TrackingLog.write("visit", [
                "lat": visit.coordinate.latitude, "lon": visit.coordinate.longitude,
                "arr": visit.arrivalDate == .distantPast ? 0 : visit.arrivalDate.timeIntervalSince1970,
                "dep": visit.departureDate == .distantFuture ? 0 : visit.departureDate.timeIntervalSince1970,
                "acc": visit.horizontalAccuracy,
            ])
            self.evaluate(trigger: "visit")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        Task { @MainActor in TrackingLog.write("region.fail", ["id": region?.identifier ?? "-", "err": "\(error)"]) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in TrackingLog.write("location.fail", ["err": "\(error)"]) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = self.manager.authorizationStatus
            TrackingLog.write("auth", ["status": status.rawValue,
                                       "precise": self.manager.accuracyAuthorization == .fullAccuracy])
            // iOS also calls this right after bootstrap sets the delegate; only start once.
            if !self.servicesStarted, status == .authorizedAlways || status == .authorizedWhenInUse {
                self.startServices(trigger: "auth")
            } else {
                HealthCheck.run(manager: self.manager)
            }
            NotificationCenter.default.post(name: TrackingEngine.authorizationChanged, object: nil)
        }
    }
}
