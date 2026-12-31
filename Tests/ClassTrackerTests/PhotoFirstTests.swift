import XCTest
import CoreLocation
import UserNotifications
import ClassDomain
@testable import ClassTracker

/// Stage 2, "Photo first, location optional": the glue around `ClassDomain.Backfill` and the
/// Location setting. (The rules themselves are tested in the package.)
@MainActor
final class PhotoFirstTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// BIO 201 on Mondays, Wednesdays and Fridays at 9:00 to 9:50 (meeting per weekday).
    private func bioSchedule() -> Schedule {
        let meetings = [2, 4, 6].map { weekday in
            ClassMeeting(id: "bio#r0#d\(weekday)", className: "BIO 201", placeID: "sci", weekday: weekday,
                         startMinute: 540, endMinute: 590,
                         termStart: date(2026, 9, 1), termEnd: date(2027, 5, 1))
        }
        return Schedule(places: [], meetings: meetings)
    }

    private func occurrence(_ d: Int, hour: Int = 9, name: String = "BIO 201") -> ClassOccurrence {
        let meeting = ClassMeeting(id: "\(name)#\(d)#\(hour)", className: name, placeID: "sci", weekday: 2,
                                   startMinute: hour * 60, endMinute: hour * 60 + 50,
                                   termStart: .distantPast, termEnd: .distantFuture)
        return ClassOccurrence(meeting: meeting, start: date(2026, 12, d, hour), end: date(2026, 12, d, hour, 50))
    }

    // MARK: Class-start reminder

    func testReminderCopyAndTap() throws {
        let occ = occurrence(14)
        XCTAssertEqual(ClassReminders.title(for: occ), "BIO 201 is on")
        XCTAssertEqual(ClassReminders.body, "Take a photo so it counts")
        let request = try XCTUnwrap(ClassReminders.request(for: PlannedAlert(kind: .classStart, key: occ.id, fireAt: occ.start), about: occ))
        XCTAssertEqual(request.identifier, "classstart:\(occ.id)")
        XCTAssertEqual(request.content.categoryIdentifier, "", "no actions: no \"I'm here\"")
        XCTAssertEqual(ClassReminders.occurrenceID(from: request.content.userInfo), occ.id)
        let trigger = request.trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(trigger?.dateComponents.hour, Calendar.current.component(.hour, from: occ.start), "fires at class start")
        XCTAssertEqual(trigger?.dateComponents.minute, Calendar.current.component(.minute, from: occ.start))
    }

    func testOldRemindersStillOpenTheCamera() {
        XCTAssertEqual(ClassReminders.occurrenceID(from: ["occurrenceID": "a:1"]), "a:1", "old backup reminder")
        XCTAssertEqual(ClassReminders.occurrenceID(from: ["photoNudgeOccurrenceID": "b:2"]), "b:2", "old photo nudge")
        XCTAssertNil(ClassReminders.occurrenceID(from: [:]))
    }

    func testReminderPlanSkipsPastAndPhotographedClasses() {
        let now = date(2026, 12, 14, 9, 30)   // Monday's class is on
        var facts = ClassReminders.Facts()
        // The day in an id is the phone's, not this calendar's.
        facts.photographed = ["bio#r0#d4:" + ClassOccurrence.dayKey.string(from: date(2026, 12, 16, 9))]
        let plan = ClassReminders.plan(bioSchedule(), facts: facts, now: now, calendar: calendar)
        let starts = plan.alerts.filter { $0.kind == .classStart }.map(\.fireAt)
        XCTAssertEqual(Array(starts.prefix(2)), [date(2026, 12, 18, 9), date(2026, 12, 21, 9)], "soonest first")
    }

    func testReminderPlanStaysUnderIOSLimitOf64() {
        // 12 classes every weekday.
        let meetings = (8...19).flatMap { hour in
            (2...6).map { ClassMeeting(id: "c\(hour)#r0#d\($0)", className: "C\(hour)", placeID: "", weekday: $0, startMinute: hour * 60,
                                       endMinute: hour * 60 + 50, termStart: date(2026, 9, 1), termEnd: date(2027, 5, 1)) }
        }
        let plan = ClassReminders.plan(Schedule(places: [], meetings: meetings), facts: .init(), now: date(2026, 12, 13, 23),
                                       calendar: calendar)
        XCTAssertEqual(plan.alerts.count, AlertPlan.limit)
        XCTAssertLessThan(AlertPlan.limit, 64, "room for health and swipe-away alerts")
        XCTAssertEqual(plan.alerts.first?.fireAt, date(2026, 12, 14, 8), "the soonest are kept; the rest come at the next top-up")
    }

    // MARK: The Location setting

    func testUpgradeKeepsLocationOnOnlyWhereItAlreadyWorked() {
        XCTAssertTrue(LocationSetting.initialValue(setupDone: true, authorization: .authorizedAlways))
        XCTAssertTrue(LocationSetting.initialValue(setupDone: true, authorization: .authorizedWhenInUse))
        XCTAssertFalse(LocationSetting.initialValue(setupDone: true, authorization: .denied))
        XCTAssertFalse(LocationSetting.initialValue(setupDone: true, authorization: .notDetermined))
        XCTAssertFalse(LocationSetting.initialValue(setupDone: false, authorization: .authorizedAlways),
                       "a new install starts with location off")
        XCTAssertFalse(LocationSetting.initialValue(setupDone: false, authorization: .notDetermined))
    }

    func testTheUpgradeDefaultIsDecidedOnlyOnce() {
        let suite = "test.location.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(LocationSetting.value(in: defaults), "off by default")
        XCTAssertEqual(LocationSetting.migrateIfNeeded(setupDone: true, authorization: .authorizedAlways, in: defaults), true)
        // The user turns it off; a later launch with location still allowed keeps their choice.
        LocationSetting.set(false, in: defaults)
        XCTAssertEqual(LocationSetting.migrateIfNeeded(setupDone: true, authorization: .authorizedAlways, in: defaults), false)
    }

    // MARK: Health: no "Tracking needs a fix" with location off

    func testLocationOffShowsOnlyTheSigningWarning() {
        let now = date(2026, 12, 14)
        let off = HealthCheck.problems(locationOn: false, authorization: .denied, accuracy: .reducedAccuracy,
                                       backgroundRefreshAvailable: false, lowPowerMode: true,
                                       signingExpiry: nil, now: now)
        XCTAssertEqual(off, [])
        let expiring = HealthCheck.problems(locationOn: false, authorization: .denied, accuracy: .reducedAccuracy,
                                            backgroundRefreshAvailable: false, lowPowerMode: true,
                                            signingExpiry: now.addingTimeInterval(86_400), now: now)
        XCTAssertEqual(expiring, [.signingExpiresSoon])
        XCTAssertFalse(expiring.contains(where: \.isLocation))
        let on = HealthCheck.problems(locationOn: true, authorization: .authorizedWhenInUse, accuracy: .fullAccuracy,
                                      backgroundRefreshAvailable: true, lowPowerMode: false,
                                      signingExpiry: nil, now: now)
        XCTAssertEqual(on, [.notAlways], "with location on, problems are reported as before")
    }

    /// Home's one line waits for the person: it never waits for something that passes by itself.
    func testHomeOnlySaysWhatReallyStopsLocation() {
        XCTAssertFalse(HealthCheck.locationNeedsHome([]))
        XCTAssertFalse(HealthCheck.locationNeedsHome([.lowPowerMode, .signingExpiresSoon]))
        XCTAssertFalse(HealthCheck.locationNeedsHome([.backgroundRefreshOff, .lowPowerMode]), "Low Power Mode switches it off")
        for problem in [HealthCheck.Problem.notAlways, .notPrecise, .backgroundRefreshOff] {
            XCTAssertTrue(HealthCheck.locationNeedsHome([problem]), "\(problem)")
        }
        XCTAssertTrue(HealthCheck.locationNeedsHome([.notAlways, .lowPowerMode]))
    }

    func testHomeWarnsAboutSideStoreWhenNoNotificationCan() {
        XCTAssertTrue(HealthCheck.saysSigningOnHome([.signingExpiresSoon], notificationsReach: false))
        XCTAssertFalse(HealthCheck.saysSigningOnHome([.signingExpiresSoon], notificationsReach: true))
        XCTAssertFalse(HealthCheck.saysSigningOnHome([.signingExpiresSoon], notificationsReach: nil))
        XCTAssertFalse(HealthCheck.saysSigningOnHome([.notAlways], notificationsReach: false))
        XCTAssertFalse(NotificationReach.reaches(.denied, showsSomewhere: true))
        XCTAssertFalse(NotificationReach.reaches(.notDetermined, showsSomewhere: true))
        XCTAssertFalse(NotificationReach.reaches(.authorized, showsSomewhere: false), "every kind is switched off")
        XCTAssertTrue(NotificationReach.reaches(.authorized, showsSomewhere: true))
        XCTAssertTrue(NotificationReach.reaches(.provisional, showsSomewhere: true))
    }

    // MARK: Backfill glue

    func testBackfillWalksEveryDayOfTheGap() {
        // Last run Monday 14 Dec 08:00, now Monday 21 Dec 12:00: Mon, Wed, Fri, Mon. The walk starts
        // the day before (Sunday 13), which has no Bio class.
        let occs = ResultBackfill.occurrences(bioSchedule(), from: date(2026, 12, 14, 8), to: date(2026, 12, 21, 12),
                                              calendar: calendar)
        XCTAssertEqual(occs.map(\.scheduledStart),
                       [date(2026, 12, 14, 9), date(2026, 12, 16, 9), date(2026, 12, 18, 9), date(2026, 12, 21, 9)])
        XCTAssertEqual(occs.first?.meetingID, "bio#r0#d2")
        XCTAssertEqual(occs.first?.scheduledEnd, date(2026, 12, 14, 9, 50))
        let due = Backfill.occurrencesNeedingResult(occs, lastRun: date(2026, 12, 14, 8), now: date(2026, 12, 21, 12),
                                                    addedAt: ["bio#r0#d2": date(2026, 9, 1), "bio#r0#d4": date(2026, 9, 1),
                                                              "bio#r0#d6": date(2026, 9, 1)],
                                                    hasResult: [])
        XCTAssertEqual(due.count, 4)
    }

    // MARK: The Location screen

    private var clock: (Date) -> String {
        { date in
            let c = self.calendar.dateComponents([.hour, .minute], from: date)
            return "\(c.hour!):" + String(format: "%02d", c.minute!)
        }
    }

    func testLocationTimelineChecksOnlyAroundClasses() {
        let time = clock
        let rows = LocationTimeline.rows(for: [occurrence(14, hour: 13, name: "ECON 101"), occurrence(14)], time: time)
        XCTAssertEqual(rows, [
            .off(label: "7:15", isLast: false),
            .checking(label: "8:15", className: "BIO 201"),
            .off(label: "9:55", isLast: false),
            .checking(label: "12:15", className: "ECON 101"),
            .off(label: "13:55", isLast: true),
        ])
        XCTAssertEqual(LocationTimeline.rows(for: [occurrence(14, hour: 10, name: "ECON 101"), occurrence(14)], time: time), [
            .off(label: "7:15", isLast: false),
            .checking(label: "8:15", className: "BIO 201"),
            .checking(label: "9:55", className: "ECON 101"),
            .off(label: "10:55", isLast: true),
        ], "back to back: it goes on")
        XCTAssertEqual(LocationTimeline.rows(for: [], time: time), [])
    }
}
