import XCTest
import UserNotifications
import ClassDomain
@testable import ClassTracker

/// Breaks in the tracker's timetable, and the plan of what the phone says. (The rules themselves are tested in
/// the package.)
@MainActor
final class BreaksAndAlertsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: m, day: d, hour: h, minute: min))!
    }

    private func day(_ m: Int, _ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: m, day: d) }

    /// 9:00 to 9:50 on Mondays (2), Wednesdays and Fridays.
    private func meetings(_ classID: String = "bio", revision: Int = 0, hour: Int = 9) -> [ClassMeeting] {
        [2, 4, 6].map {
            ClassMeeting(id: "\(classID)#r\(revision)#d\($0)", className: "BIO 201", placeID: "", weekday: $0,
                         startMinute: hour * 60, endMinute: hour * 60 + 50, termStart: date(1, 4), termEnd: date(5, 1))
        }
    }

    private func readingWeek(now: Date) throws -> ClassBreaks {
        var breaks = ClassBreaks()
        try breaks.add(from: day(2, 15), to: day(2, 19), id: "rw", now: now, calendar: calendar)
        return breaks
    }

    // MARK: Breaks

    func testABreakTakesItsClassesOffAndNothingElse() throws {
        let now = date(2, 10, 12)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9), date(2, 17, 9), date(2, 19, 9)])
        XCTAssertEqual(schedule.occurrences(from: date(2, 12), days: 11, calendar: calendar).map(\.start), [date(2, 12, 9), date(2, 22, 9)])
        let once = schedule
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn, once.notOn, "every save goes over it again")
    }

    func testAClassThatHasStartedTodayStays() throws {
        let now = date(2, 15, 9, 10)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 17, 9), date(2, 19, 9)])
    }

    func testAnImportKeepsTheBreak() throws {
        let now = date(2, 10, 12)
        let breaks = try readingWeek(now: now)
        var old = Schedule(places: [], meetings: meetings())
        old.applyBreaks(breaks, now: now, calendar: calendar)
        // New times for one class, and a class that wasn't there.
        var new = Schedule(places: [], meetings: meetings(revision: 1, hour: 11) + meetings("econ", hour: 14))
        new.notOn = TimetableConversion.carriedMarks(old.notOn, into: new, now: now, calendar: calendar)
        XCTAssertEqual(new.notOn?.entries.map(\.breakID), ["rw", "rw", "rw"])
        new.applyBreaks(breaks, now: now, calendar: calendar)
        XCTAssertEqual(new.notOn?.entries.count, 6)
        XCTAssertEqual(new.occurrences(from: date(2, 13), days: 8, calendar: calendar), [])
    }

    func testOneClassPutBackOnStaysOn() throws {
        let now = date(2, 10, 12)
        var breaks = try readingWeek(now: now)
        breaks.putBackOn(classID: "bio", on: day(2, 17))
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(breaks, now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9), date(2, 19, 9)])
    }

    func testUndoGivesBackOnlyWhatIsntOver() throws {
        let now = date(2, 10, 12)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.undoBreak("rw", at: date(2, 17, 9, 20)).map(\.scheduledStart), [date(2, 17, 9), date(2, 19, 9)])
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9)])
    }

    func testBreaksThatCantBeReadAreNotNone() throws {
        let suite = "test.breaks.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(BreakStore.read(from: defaults), ClassBreaks())
        let garbage = Data("nonsense".utf8)
        defaults.set(garbage, forKey: BreakStore.key)
        XCTAssertNil(BreakStore.read(from: defaults))
        XCTAssertEqual(defaults.data(forKey: BreakStore.key), garbage, "still there")
        XCTAssertTrue(SavedJSON.isUnreadable(ClassBreaks.self, key: BreakStore.key, in: defaults))
        XCTAssertFalse(SavedJSON.isUnreadable(ClassBreaks.self, key: "nothing", in: defaults))
    }

    // MARK: Alerts

    private func plan(_ schedule: Schedule, _ facts: ClassReminders.Facts = .init(), now: Date) -> ClassReminders.Plan {
        ClassReminders.plan(schedule, facts: facts, now: now, calendar: calendar)
    }

    private func times(_ plan: ClassReminders.Plan, _ kind: PlannedAlert.Kind) -> [Date] {
        plan.alerts.filter { $0.kind == kind }.map(\.fireAt)
    }

    func testRemindersReachWeeksAhead() throws {
        let now = date(2, 10, 12)
        let starts = times(plan(Schedule(places: [], meetings: meetings()), now: now), .classStart)
        XCTAssertGreaterThan(try XCTUnwrap(starts.last), now.addingTimeInterval(30 * 86_400))
    }

    func testABreakIsQuietAndTheFirstDayBackIsAnnounced() throws {
        let now = date(2, 10, 12)
        var facts = ClassReminders.Facts()
        facts.breaks = try readingWeek(now: now)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(facts.breaks, now: now, calendar: calendar)
        let plan = self.plan(schedule, facts, now: now)
        XCTAssertEqual(times(plan, .backToClass), [date(2, 21, 18)])
        let week = date(2, 15)...date(2, 20)
        XCTAssertFalse((times(plan, .classStart) + times(plan, .question)).contains { week.contains($0) })
        XCTAssertTrue(times(plan, .classStart).contains(date(2, 22, 9)))
    }

    func testOneQuestionPerClassAndNoneThatIsSettled() {
        let schedule = Schedule(places: [], meetings: meetings())
        let now = date(2, 10, 9, 55)   // BIO 201 just ended
        let id = "bio#r0#d4:20270210"
        XCTAssertEqual(times(plan(schedule, now: now), .question).first, date(2, 10, 10, 5))
        XCTAssertTrue(plan(schedule, now: now).openQuestions.contains(id))
        let settled: [(inout ClassReminders.Facts) -> Void] = [
            { $0.photographed = [id] }, { $0.settled = [id] }, { $0.cancelled = [id] }, { $0.addedAt = ["bio#r0#d4": now] },
        ]
        for change in settled {
            var facts = ClassReminders.Facts()
            change(&facts)
            let plan = self.plan(schedule, facts, now: now)
            XCTAssertEqual(times(plan, .question).first, date(2, 12, 10, 5))
            XCTAssertFalse(plan.openQuestions.contains(id), "also gone from the Lock Screen")
        }
        var asked = ClassReminders.Facts()
        asked.asked = [id]
        XCTAssertEqual(times(plan(schedule, asked, now: now), .question).first, date(2, 12, 10, 5))
        XCTAssertTrue(plan(schedule, asked, now: now).openQuestions.contains(id), "the one that came stays until it's answered")
        XCTAssertFalse(plan(schedule, now: date(2, 11, 10)).openQuestions.contains(id), "a day later it's too late")
        var off = schedule
        XCTAssertNoThrow(try off.markNotOn(XCTUnwrap(schedule.occurrence(id: id, calendar: calendar)), at: date(2, 10, 8)))
        XCTAssertFalse(plan(off, now: now).openQuestions.contains(id))
    }

    func testAnswersThatCantBeReadLeaveTheQuestionsAlone() {
        var facts = ClassReminders.Facts()
        facts.canTellAnswers = false
        let plan = self.plan(Schedule(places: [], meetings: meetings()), facts, now: date(2, 10, 12))
        XCTAssertTrue(plan.keepsQuestions)
        XCTAssertEqual(times(plan, .question), [])
        XCTAssertLessThanOrEqual(plan.alerts.count, AlertPlan.limit - AlertPlan.questionLimit, "room for the ones that stay")
    }

    func testWhichClassesAreAskedAboutIsRemembered() {
        let now = date(2, 10, 12)
        let before = ["shown": now.timeIntervalSince1970 - 60, "coming": now.timeIntervalSince1970 + 60, "old": now.timeIntervalSince1970 - 8 * 86_400]
        let after = ClassReminders.askedAfter(before, planning: [PlannedAlert(kind: .question, key: "next", fireAt: date(2, 12, 10))], now: now)
        XCTAssertEqual(Set(after.keys), ["shown", "next"], "one that is no longer planned never came")
    }

    func testTheRecapOnlyWhenThereIsOne() {
        let schedule = Schedule(places: [], meetings: meetings()), now = date(2, 10, 12)
        XCTAssertEqual(times(plan(schedule, now: now), .recap), [])
        var facts = ClassReminders.Facts()
        facts.recapWeeks = [date(2, 1), date(2, 8)]
        XCTAssertEqual(times(plan(schedule, facts, now: now), .recap), [date(2, 15, 8, 45)], "last week's time has been")
        XCTAssertEqual(plan(schedule, facts, now: now).openRecaps.count, 2)
        facts.asks = false
        XCTAssertEqual(times(plan(schedule, facts, now: now), .recap), [], "nobody's week")
    }

    func testEachAlertOpensItsOwnThing() throws {
        let schedule = Schedule(places: [], meetings: meetings())
        let occ = try XCTUnwrap(schedule.occurrences(on: date(2, 10), calendar: calendar).first)
        func info(_ kind: PlannedAlert.Kind) throws -> [AnyHashable: Any] {
            let request = try XCTUnwrap(ClassReminders.request(for: PlannedAlert(kind: kind, key: occ.id, fireAt: occ.end), about: occ, calendar: calendar))
            return request.content.userInfo
        }
        XCTAssertEqual(ClassReminders.occurrenceID(from: try info(.classStart)), occ.id)
        XCTAssertNil(ClassReminders.occurrenceID(from: try info(.question)), "no camera: the class is over")
        XCTAssertEqual(try info(.question)[ClassReminders.questionKey] as? String, occ.id)
        XCTAssertNotNil(try info(.recap)[ClassReminders.recapKey])
        XCTAssertTrue(try info(.backToClass).isEmpty, "just opens the app")
    }
}
