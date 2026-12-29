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
    /// Metres to move before iOS sends another reading.
    static let movesOf: CLLocationDistance = 15

    private let manager = CLLocationManager()
    private var serviceSession: AnyObject?          // CLServiceSession on iOS 18+
    private var sampleTimer: Timer?
    private var stopTimer: Timer?
    private var windowTimer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var servicesStarted = false
    private var launchedAt = Date.distantPast
    /// The app has been on screen since this launch, so I opened it myself.
    private var wasOnScreen = false
    /// Classes that weren't finished when the app started, as they were before this launch read anything.
    private var openAtLaunch: [VisitRecord] = []
    /// Class → the first reading outside its place since then. The record forgets it when I'm seen inside again.
    private var firstOutside: [String: Date] = [:]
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
            if let breaks = BreakStore.read() { newValue.applyBreaks(breaks, withResult: NotOnThisWeekStore.withResult, now: .now) }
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
    func bootstrap() {
        TrackingLog.removeOldPlaces()
        launchedAt = Date()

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

        // Not why: an app with scenes isn't told. `launch.on_screen` follows if it comes on screen, and
        // `region.exit` with its result if iOS reports a leaving.
        TrackingLog.write("launch", ["appState": UIApplication.shared.applicationState.rawValue,
                                     "auth": manager.authorizationStatus.rawValue,
                                     "appGroup": AppGroup.isAvailable, "location": setting == true,
                                     "settingRead": setting != nil])

        isSavedDataUnread = setting == nil
        if setting == true { rememberOpenClasses() }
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
        if isOnScreen, !wasOnScreen {
            wasOnScreen = true
            TrackingLog.write("launch.on_screen", ["secondsAfterLaunch": Int(Date().timeIntervalSince(launchedAt))])
        }
        TrackingLog.removeOldPlaces()   // the log may have been locked at launch as well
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
    var monitoredRegionIdentifiers: [String] { manager.monitoredRegions.map(\.identifier).sorted() }

    /// One reading for the class whose camera is open (the result arrives through the delegate). Only with the
    /// Location setting on.
    func requestOneLocation() {
        guard LocationSetting.isOn else { return }
        freshReading()
    }

    /// iOS lets the app read location (Settings → Location can still be off).
    var mayReadLocation: Bool {
        manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse
    }

    /// Where I am, because I just tapped a button that asks for it: the only time location is read outside
    /// class, and the only time with the setting off. Nothing keeps it. Nil: not allowed, or not found.
    func locationAfterTap() async -> CLLocation? {
        guard mayReadLocation else { return nil }
        let asked = Date()
        freshReading()
        for _ in 0..<60 {
            if let found = manager.location, found.timestamp.timeIntervalSince(asked) > -10 { return found }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    /// Asks iOS where I am now. While updates run, `requestLocation()` does nothing, and somebody who sits still
    /// sets off no update either (`distanceFilter`). Apple's way to force one is to stop and start again
    /// (documentation of `CLLocationManager.location`).
    private func freshReading() {
        guard isTrackingContinuously else { manager.requestLocation(); return }
        // With "While Using", updates stopped in the background may not start again. Without a reading the class
        // ends Unsure, so better that than losing the updates.
        guard manager.authorizationStatus == .authorizedAlways || UIApplication.shared.applicationState != .background else { return }
        manager.stopUpdatingLocation()
        // The first one can be an old one again, and the filter would then hold back the new one a few metres on.
        manager.distanceFilter = kCLDistanceFilterNone
        manager.startUpdatingLocation()
    }

    /// The fresh reading is in: from here on only real moves.
    private func filterAgain(after readings: [CLLocation]) {
        guard isTrackingContinuously, manager.distanceFilter != Self.movesOf,
              readings.contains(where: { $0.timestamp.timeIntervalSinceNow > -60 }) else { return }
        manager.distanceFilter = Self.movesOf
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
            let justStarted = startContinuous(until: current.watchEnd, reason: "in-class:\(trigger)")
            if let loc = location ?? manager.location, Self.isUsable(loc.timestamp, for: current) {
                handle(location: loc, for: current)
            } else if location == nil, !justStarted {   // starting gives a first reading by itself
                freshReading()   // the last one is from before this class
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

    /// True when they weren't running yet.
    @discardableResult
    private func startContinuous(until end: Date, reason: String) -> Bool {
        let starts = !isTrackingContinuously
        if starts {
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.distanceFilter = Self.movesOf
            manager.startUpdatingLocation()
            isTrackingContinuously = true
            TrackingLog.write("continuous.start", ["reason": reason, "until": end.timeIntervalSince1970])
        }
        sampleTimer?.invalidate()
        sampleTimer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        stopTimer?.invalidate()
        // Every reading sets this again, so never later than a second after the end.
        stopTimer = Timer.scheduledTimer(withTimeInterval: max(0, end.timeIntervalSinceNow) + 1, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.reconcile()
                ClassReminders.refresh()   // location settled it: no "Were you there?"
                self?.evaluate(trigger: "stop-timer")
            }
        }
        return starts
    }

    private func stopContinuous(reason: String) {
        manager.stopUpdatingLocation()
        sampleTimer?.invalidate(); sampleTimer = nil
        stopTimer?.invalidate(); stopTimer = nil
        windowTimer?.invalidate(); windowTimer = nil
        isTrackingContinuously = false
        TrackingLog.write("continuous.stop", ["reason": reason])
    }

    /// While stationary the distance filter sends nothing, so ask. The answer comes through the delegate.
    private func sample() {
        VisitStore.heartbeat()
        guard let current = schedule.currentOccurrence(trackable: true) else { evaluate(trigger: "sample"); return }
        if let loc = manager.location, loc.timestamp.timeIntervalSinceNow > -60,
           Self.isUsable(loc.timestamp, for: current) {
            handle(location: loc, for: current)
        } else {
            freshReading()
        }
    }

    // MARK: Presence logic

    private func handle(location: CLLocation, for occ: ClassOccurrence) {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.worstUsableAccuracy else {
            TrackingLog.write("reading.ignored")
            return
        }
        guard let place = schedule.place(id: occ.meeting.placeID) else { return }

        let sighting = LocationVerdict.sighting(distance: place.distance(to: location), radius: place.radius,
                                                accuracy: location.horizontalAccuracy)
        guard sighting != .unclear else {   // says nothing, so it doesn't count as having watched either
            TrackingLog.write("reading.ignored")
            return
        }
        let inside = sighting == .inside
        let t = location.timestamp
        if !inside { firstOutside[occ.id] = min(t, firstOutside[occ.id] ?? t) }
        let existing = VisitStore.get(occ.id)
        // Its result can't be read: a new one would be made up from what is left.
        if existing == nil, LostResults.isUnknown(scheduledEnd: occ.end, lostUntil: LostData.results()) { return }
        let predates = existing == nil && ResultBackfill.predatesTimetable(occ)
        // Added to the timetable after it started, and I'm not there: no record, so no result (`reconcile`).
        if predates && !inside { return }
        var rec = existing ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                          scheduledStart: occ.start, scheduledEnd: occ.end)
        // I am there: the minutes can count it, but the ones before it was added weren't measured.
        if predates { rec.partUnwatched = true }
        rec.coverage = rec.coverage ?? ReadingCoverage()
        rec.coverage?.add(t, classStart: occ.start)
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
    /// couldn't have seen (no place, put back on after it had started, or no readings for a good part of it)
    /// ends Unsure, never Missed.
    func reconcile(now: Date = .now) {
        guard LocationSetting.isOn else { return }
        foldPushReadings(now: now)
        let schedule = self.schedule
        let lostUntil = LostData.results(now: now)
        var isAnyNew = false
        defer { if isAnyNew { BackgroundResults.made() } }
        for occ in schedule.occurrences(from: now.addingTimeInterval(-2 * 86_400), days: 3) where occ.watchEnd < now {
            let existing = VisitStore.get(occ.id)
            // Never a result for a class from before it was added to the timetable.
            if existing == nil, ResultBackfill.predatesTimetable(occ) { continue }
            // Nor for one whose result can't be read.
            if existing == nil, LostResults.isUnknown(scheduledEnd: occ.end, lostUntil: lostUntil) { continue }
            var rec = existing ?? VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id,
                                              scheduledStart: occ.start, scheduledEnd: occ.end)
            // By its own times: in another time zone the timetable's are others.
            guard rec.status == .watching, rec.scheduledEnd.addingTimeInterval(Attendance.graceAfter) < now else { continue }

            // Only what was seen counts. Classes from before that rule keep the old one: there until the end.
            var leaveUnseen = false
            if let day = ClassOccurrence.calendarDay(ofID: occ.id), day < UnfinishedClass.since,
               rec.arrival != nil, rec.leftAt == nil, let last = rec.lastInside, !rec.intervals.isEmpty {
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
                attended: rec.attended,
                watchedThrough: rec.coverage?.covers(start: rec.scheduledStart, end: rec.scheduledEnd) ?? false)
            rec.status = VisitRecord.Status(rawValue: verdict.rawValue) ?? .unverified   // same raw values
            VisitStore.put(rec)
            isAnyNew = true
            TrackingLog.write("final", ["class": occ.meeting.className, "status": rec.status.rawValue,
                                        "minutes": rec.minutesPresent, "simulated": rec.usedSimulatedLocation])
        }
    }

    /// Before anything is read: a reading from this launch would hide how long the app was closed.
    func rememberOpenClasses() {
        firstOutside = [:]
        openAtLaunch = VisitStore.all().values.filter {
            ($0.status == .watching || $0.status == .unverified) && $0.leftAt == nil && $0.lastInside != nil && !$0.intervals.isEmpty
        }
    }

    /// iOS had closed the app during class, and started it again because I left the place: I was there from the last
    /// sighting before that until now, or until I was seen outside. The launch itself may have read a position and
    /// made the class Unsure; it's then looked at again. An answer, photo, cancellation, break or mark always wins.
    /// True when that changed something.
    @discardableResult
    func noteLeft(regionIdentifier: String, at left: Date) -> Bool {
        let schedule = self.schedule
        let places = Set(schedule.places.filter { $0.regionIdentifier == regionIdentifier }.map(\.id))
        let meetings = Set(schedule.meetings.filter { places.contains($0.placeID) }.map(\.id))
        guard let settled = ClassReminders.settledByWord(schedule) else {   // maybe there is one
            Self.logLeaving("answers can't be read")
            return false
        }
        let completed = openAtLaunch.compactMap { before -> VisitRecord? in
            guard meetings.contains(before.meetingID), !settled.contains(before.occurrenceID), let last = before.lastInside,
                  var record = VisitStore.get(before.occurrenceID), record.status == .watching || record.status == .unverified,
                  record.intervals.count >= before.intervals.count else { return nil }
            let outside = [before.outsideSince, firstOutside[before.occurrenceID]].compactMap { $0 }.filter { $0 > last }.min()
            guard let until = UnfinishedClass.presentUntil(leaving: left, lastSeen: last, outsideSince: outside,
                                                           scheduledEnd: record.scheduledEnd) else { return nil }
            let open = before.intervals.count - 1
            record.intervals[open].end = max(record.intervals[open].end, until)
            record.leftAt = max(until, record.lastInside ?? until)
            record.status = .watching
            return record
        }
        guard !completed.isEmpty else {
            let here = openAtLaunch.filter { meetings.contains($0.meetingID) }
            Self.logLeaving(here.isEmpty ? "no unfinished class here"
                            : here.allSatisfy { settled.contains($0.occurrenceID) } ? "already answered, off or cancelled" : "nothing to add")
            return false
        }
        let ids = Set(completed.map(\.occurrenceID))
        openAtLaunch.removeAll { ids.contains($0.occurrenceID) }
        VisitStore.putAll(completed)
        Self.logLeaving("used", classes: completed.count)
        reconcile(now: left)
        return true
    }

    /// Why a leaving isn't used, or nil when iOS started the app for it. While it runs, the readings decide (`handle`).
    /// If I opened it myself, iOS may only now tell of a leaving from hours ago (the app was swiped away). An app with
    /// scenes isn't told why it was started (`launchOptions` is nil), but only one I opened comes on screen. The app
    /// can also be frozen while it waits for that and go on days later: then it's too late.
    nonisolated static func whyNotUsed(leavingAt left: Date, now: Date, launchedAt: Date, wasOnScreen: Bool, isInBackground: Bool) -> String? {
        if wasOnScreen || !isInBackground { return "on screen" }
        if left < launchedAt || left.timeIntervalSince(launchedAt) >= 60 { return "app was running" }
        if now < left || now.timeIntervalSince(left) >= 30 { return "too late" }
        return nil
    }

    /// Seconds an app I opened gets to come on screen. iOS leaves about 20 (`beginBackgroundWindow`).
    private static let timeToComeOnScreen: TimeInterval = 5

    private func noteLeftIfClosed(regionIdentifier: String, at left: Date) async {
        func canBeUsed() -> Bool {
            guard let why = Self.whyNotUsed(leavingAt: left, now: Date(), launchedAt: launchedAt, wasOnScreen: wasOnScreen,
                                            isInBackground: UIApplication.shared.applicationState == .background) else { return true }
            Self.logLeaving(why)
            return false
        }
        guard canBeUsed() else { return }
        guard !openAtLaunch.isEmpty else { Self.logLeaving("no unfinished class"); return }
        try? await Task.sleep(for: .seconds(Self.timeToComeOnScreen))
        // Turned off meanwhile: the log was cleaned, so nothing about location is added to it.
        guard LocationSetting.isOn, canBeUsed(), noteLeft(regionIdentifier: regionIdentifier, at: left) else { return }
        ClassReminders.refresh()   // location may have settled it: no "Were you there?"
    }

    /// What came of a leaving. Named `region.` so it goes when location is turned off (`LogPrivacy`).
    private static func logLeaving(_ result: String, classes: Int = 0) {
        TrackingLog.write("region.exit_result", ["result": result, "classes": classes])
    }

    private static let pushReadingsKey = "pushReadings.v1"

    /// Phase 2: readings the location push extension stored while the app wasn't running.
    private func foldPushReadings(now: Date) {
        let key = Self.pushReadingsKey
        guard let readings = AppGroup.defaults.array(forKey: key) as? [[String: Any]], !readings.isEmpty else { return }
        AppGroup.defaults.removeObject(forKey: key)
        let occs = schedule.occurrences(from: now.addingTimeInterval(-2 * 86_400), days: 3)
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
        // A place that was moved or resized keeps its identifier: iOS then replaces the region it had.
        let watched = manager.monitoredRegions, largest = manager.maximumRegionMonitoringDistance
        for place in chosen where !watched.contains(where: { Self.region($0, isFor: place, largest: largest) }) {
            let r = CLCircularRegion(center: place.center,
                                     radius: min(place.radius, largest),
                                     identifier: place.regionIdentifier)
            r.notifyOnEntry = true
            r.notifyOnExit = true
            manager.startMonitoring(for: r)
        }
        TrackingLog.write("regions", ["count": chosen.count])
    }

    /// The region iOS watches is this place as it is now, not as it was before it was moved.
    nonisolated static func region(_ region: CLRegion, isFor place: WatchedPlace, largest: CLLocationDistance) -> Bool {
        guard let circle = region as? CLCircularRegion, circle.identifier == place.regionIdentifier else { return false }
        return abs(circle.center.latitude - place.latitude) < 0.00001 && abs(circle.center.longitude - place.longitude) < 0.00001
            && abs(circle.radius - min(place.radius, largest)) < 1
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
            // With the setting off, a reading (one I tapped a button for, or one already in flight when it
            // was turned off) is neither logged nor used; `locationAfterTap` picks its own up.
            guard LocationSetting.isOn else { return }
            VisitStore.heartbeat()
            self.filterAgain(after: locations)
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
        let left = Date()
        Task { @MainActor in
            self.readSavedDataAgain(isOnScreen: false)
            guard LocationSetting.isOn else { self.dropLeftoverRegion(region); return }
            TrackingLog.write("region.exit", ["inBackground": UIApplication.shared.applicationState == .background,
                                              "secondsAfterLaunch": Int(left.timeIntervalSince(self.launchedAt))])
            self.beginBackgroundWindow()
            self.evaluate(trigger: "exit")
            self.refreshRegions()
            await self.noteLeftIfClosed(regionIdentifier: region.identifier, at: left)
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
