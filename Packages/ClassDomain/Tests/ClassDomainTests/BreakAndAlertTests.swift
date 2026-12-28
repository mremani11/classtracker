import XCTest
@testable import ClassDomain

/// "No classes from … to …": which days and classes a break takes off, and what an undo leaves.
final class BreakTests: XCTestCase {
    private let now = at(2027, 2, 10, 12)   // a Wednesday
    private func day(_ m: Int, _ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: m, day: d) }

    private func readingWeek() throws -> ClassBreaks {
        var breaks = ClassBreaks()
        try breaks.add(from: day(2, 15), to: day(2, 19), id: "a", now: now, calendar: newYork)
        return breaks
    }

    func testABreakCoversItsFirstAndLastDay() throws {
        let one = try XCTUnwrap(try readingWeek().list.first)
        XCTAssertEqual([14, 15, 19, 20].map { one.covers(classID: "bio", on: day(2, $0)) }, [false, true, true, false])
    }

    func testItCantStartInThePast() {
        XCTAssertEqual(ClassBreaks.problem(from: day(2, 9), to: day(2, 12), now: now, calendar: newYork), .startsInThePast)
        XCTAssertNil(ClassBreaks.problem(from: day(2, 10), to: day(2, 10), now: now, calendar: newYork), "today is fine")
        XCTAssertEqual(ClassBreaks.problem(from: day(2, 12), to: day(2, 11), now: now, calendar: newYork), .endsBeforeItStarts)
        // Early on Thursday in Amsterdam it's still Wednesday in New York.
        let late = at(2027, 2, 10, 20)
        XCTAssertNil(ClassBreaks.problem(from: day(2, 10), to: day(2, 12), now: late, calendar: newYork))
        XCTAssertEqual(ClassBreaks.problem(from: day(2, 10), to: day(2, 12), now: late, calendar: amsterdam), .startsInThePast)
    }

    func testItsLengthHasALimitAlsoOverAClockChange() {
        // 14 March 2027: the clocks go forward in New York.
        XCTAssertNil(ClassBreaks.problem(from: day(3, 1), to: day(4, 29), now: now, calendar: newYork), "60 days")
        XCTAssertEqual(ClassBreaks.problem(from: day(3, 1), to: day(4, 30), now: now, calendar: newYork), .tooLong)
    }

    func testAClassThatHasStartedCantBeTakenOff() {
        XCTAssertFalse(ClassBreak.canTakeOff(at(2027, 2, 10, 9), at: now), "maybe missed already")
        XCTAssertFalse(ClassBreak.canTakeOff(now, at: now))
        XCTAssertTrue(ClassBreak.canTakeOff(at(2027, 2, 10, 13), at: now))
    }

    func testUndoBeforeItStartsRemovesIt() throws {
        var breaks = try readingWeek()
        breaks.undo("a", now: now, calendar: newYork)
        XCTAssertEqual(breaks.list, [])
    }

    func testUndoHalfwayKeepsTheDaysThatHaveBeen() throws {
        var breaks = try readingWeek()
        breaks.undo("a", now: at(2027, 2, 17, 8), calendar: newYork)
        XCTAssertEqual(breaks.list.map(\.first), [day(2, 15)])
        XCTAssertEqual(breaks.list.map(\.last), [day(2, 16)])
        XCTAssertEqual(breaks.coming(now: at(2027, 2, 17, 8), calendar: newYork), [])
        // Once it's over, an undo changes nothing.
        let after = breaks
        breaks.undo("a", now: at(2027, 3, 1), calendar: newYork)
        XCTAssertEqual(breaks, after)
    }

    func testOneClassCanBeOnAfterAll() throws {
        var breaks = try readingWeek()
        breaks.putBackOn(classID: "bio", on: day(2, 17))
        let saved = try JSONDecoder().decode(ClassBreaks.self, from: JSONEncoder().encode(breaks))
        XCTAssertEqual(saved, breaks)
        XCTAssertFalse(saved.list[0].covers(classID: "bio", on: day(2, 17)))
        XCTAssertTrue(saved.list[0].covers(classID: "bio", on: day(2, 15)))
        XCTAssertTrue(saved.list[0].covers(classID: "econ", on: day(2, 17)))
    }

    func testUndoingABreakLeavesMyOwnMarksAndClassesThatAreOver() throws {
        func occ(_ id: String, _ start: Date) -> TimetableOccurrence {
            TimetableOccurrence(id: id, meetingID: "m", scheduledStart: start, scheduledEnd: start.adding(minutes: 50))
        }
        var marks = NotOnThisWeek()
        try marks.mark(occ("mine", at(2027, 2, 18, 9)), at: now)
        try marks.mark(occ("over", at(2027, 2, 15, 9)), at: now, breakID: "a")
        try marks.mark(occ("coming", at(2027, 2, 18, 11)), at: now, breakID: "a")
        try marks.mark(occ("mine", at(2027, 2, 18, 9)), at: now, breakID: "a")   // already off: stays mine
        XCTAssertEqual(marks.undo(breakID: "a", at: at(2027, 2, 17)).back.map(\.id), ["coming"])
        XCTAssertEqual(marks.occurrenceIDs, ["mine", "over"])
    }

    func testAnotherBreakTakesOverWhatItCoversAlsoAClassThatIsOn() throws {
        var breaks = try readingWeek()
        try breaks.add(from: day(2, 17), to: day(2, 23), id: "b", now: now, calendar: newYork)
        var marks = NotOnThisWeek()
        for d in [15, 16, 17, 18, 19] {
            let start = at(2027, 2, d, 9)
            try marks.mark(TimetableOccurrence(id: "\(d)", meetingID: "bio", scheduledStart: start, scheduledEnd: start.adding(minutes: 50)),
                           at: now, breakID: "a")
        }
        breaks.putBackOn(classID: "bio", on: day(2, 19))   // a class "b" doesn't take off isn't its to keep
        let result = marks.undo(breakID: "a", at: at(2027, 2, 17, 9, 20)) {
            breaks.other(than: "a", covering: $0.meetingID, on: CalendarDay($0.scheduledStart, calendar: newYork))?.id
        }
        XCTAssertEqual(result.back.map(\.id), ["19"])
        XCTAssertEqual(result.stillOff.map(\.id), ["17", "18"], "17 is on right now")
        XCTAssertEqual(marks.entries.map(\.breakID), ["a", "a", "b", "b"], "what is over stays as it was")
    }

    // MARK: What a break does to the rest

    private func off(_ start: Date, classID: String = "bio") -> SessionSummary {
        var s = session(start, present: 0, status: .unverified, classID: classID)
        s.notOnThisWeek = true
        return s
    }

    /// Bio on Mondays, Wednesdays and Fridays, went to all; reading week from 15 to 19 February is off.
    private var aroundReadingWeek: [SessionSummary] {
        let went: [SessionSummary] = [1, 3, 5, 8, 10, 12, 22, 24, 26].map { session(at(2027, 2, $0, 9)) }
        let breakWeek: [SessionSummary] = [15, 17, 19].map { off(at(2027, 2, $0, 9)) }
        return went + breakWeek
    }

    func testStreaksWaitForABreak() {
        let sessions = aroundReadingWeek, after = at(2027, 3, 2), during = at(2027, 2, 20)
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: sessions, at: after).current, 9)
        XCTAssertEqual(Streaks.dayStreak(for: "me", sessions: sessions, calendar: newYork, at: after).current, 9)
        XCTAssertEqual(Standings.weekStreak(for: "me", sessions: sessions, calendar: newYork, at: at(2027, 2, 28)), 3)
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: sessions.filter { $0.scheduledStart < during }, at: during).current, 6,
                       "during the break too")
        let missed: [SessionSummary] = [15, 17, 19].map { session(at(2027, 2, $0, 9), present: 0, status: .missed) }
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: sessions.filter { !$0.notOnThisWeek } + missed, at: after).current, 3,
                       "without the break")
    }

    func testBadgesAcrossABreak() {
        func badges(_ kind: BadgeKind, _ sessions: [SessionSummary]) -> [Date] {
            Badges.earned(by: "me", sessions: sessions, terms: [], calendar: newYork, at: at(2027, 3, 2))
                .filter { $0.kind == kind }.map(\.periodStart)
        }
        XCTAssertEqual(badges(.perfectWeek, aroundReadingWeek), [at(2027, 2, 1), at(2027, 2, 8), at(2027, 2, 22)], "none for a week off")
        XCTAssertEqual(badges(.fullMonth, aroundReadingWeek), [at(2027, 2, 1)], "every class that was on")
        // Half a week off: what is left can still be perfect.
        let half = [session(at(2027, 2, 15, 9)), off(at(2027, 2, 17, 9)), off(at(2027, 2, 19, 9))]
        XCTAssertEqual(badges(.perfectWeek, half), [at(2027, 2, 15)])
    }

    func testMarksFromBeforeBreaksStillRead() throws {
        let json = #"{"entries":[{"id":"a","meetingID":"m","scheduledStart":0,"scheduledEnd":10,"markedAt":0}]}"#
        let marks = try JSONDecoder().decode(NotOnThisWeek.self, from: Data(json.utf8))
        XCTAssertEqual(marks.entries.map(\.breakID), [nil])
    }
}

/// When the phone speaks up, and who gets one of iOS's places.
final class AlertPlanTests: XCTestCase {
    private let now = at(2027, 2, 10, 12)

    private func alerts(_ kind: PlannedAlert.Kind, _ count: Int, every hours: Double, from start: Double = 1) -> [PlannedAlert] {
        (0..<count).map { PlannedAlert(kind: kind, key: "\($0)", fireAt: now.adding(hours: start + Double($0) * hours)) }
    }

    private func count(_ plan: [PlannedAlert], _ kind: PlannedAlert.Kind) -> Int { plan.filter { $0.kind == kind }.count }

    func testNeverMoreThanIOSKeepsAndSoonestFirst() {
        let all = alerts(.classStart, 200, every: 5) + alerts(.question, 200, every: 5, from: 2)
            + alerts(.recap, 2, every: 168, from: 2000) + alerts(.backToClass, 1, every: 1, from: 3000)
        let plan = AlertPlan.choose(all, now: now)
        XCTAssertEqual(plan.count, AlertPlan.limit)
        XCTAssertLessThan(AlertPlan.limit, 64)
        XCTAssertEqual(plan, plan.sorted { $0.fireAt < $1.fireAt })
        XCTAssertEqual(count(plan, .recap), 2, "far away, but they get their place")
        XCTAssertEqual(count(plan, .backToClass), 1)
        XCTAssertEqual(count(plan, .question), AlertPlan.questionLimit)
        XCTAssertEqual(count(plan, .classStart), 60 - 3 - 3)
        XCTAssertEqual(plan.first { $0.kind == .classStart }?.key, "0", "the nearest")
    }

    func testClassStartsGetAllTheRoomThatIsLeft() {
        let few = AlertPlan.choose(alerts(.classStart, 100, every: 5) + alerts(.question, 1, every: 5), now: now)
        XCTAssertEqual([count(few, .question), count(few, .classStart)], [1, 59])
        let rare = AlertPlan.choose(alerts(.classStart, 100, every: 5) + alerts(.question, 9, every: 5) + alerts(.backToClass, 9, every: 200), now: now)
        XCTAssertEqual([count(rare, .question), count(rare, .backToClass), count(rare, .classStart)], [3, 4, 53])
        XCTAssertEqual(AlertPlan.choose(alerts(.question, 9, every: 5) + alerts(.classStart, 9, every: 5), now: now, limit: 0), [])
    }

    // MARK: How many questions

    private func question(_ day: Int, _ hour: Int) -> PlannedAlert {
        PlannedAlert(kind: .question, key: "\(day)-\(hour)", fireAt: at(2027, 2, day, hour))
    }

    private func questions(_ all: [PlannedAlert], asked: [Date] = [], opened: Date?, now: Date? = nil) -> [String] {
        AlertPlan.questions(all, asked: asked, opened: opened, now: now ?? self.now, calendar: newYork).map(\.key)
    }

    func testAtMostTwoQuestionsADayForItsLastClasses() {
        let today = [question(10, 13), question(10, 14), question(10, 15), question(10, 17)]
        XCTAssertEqual(questions(today, opened: now), ["10-15", "10-17"])
        // One came at 15:00: the last one is left. After two, nothing more.
        let evening = at(2027, 2, 10, 16)
        XCTAssertEqual(questions(today, asked: [at(2027, 2, 10, 15)], opened: now, now: evening), ["10-17"])
        XCTAssertEqual(questions(today, asked: [at(2027, 2, 10, 14), at(2027, 2, 10, 15)], opened: now, now: evening), [])
        XCTAssertEqual(questions(today, asked: [at(2027, 2, 10, 14), at(2027, 2, 10, 15)], opened: evening, now: evening), [],
                       "opening the app doesn't make it more than two a day")
    }

    func testNoneAfterThreeWithoutAnAnswerUntilTheAppIsOpened() {
        let week = (10...14).flatMap { [question($0, 14), question($0, 16)] }
        XCTAssertEqual(questions(week, opened: now), ["10-14", "10-16", "11-16"], "whoever doesn't open the app gets three")
        let asked = [at(2027, 2, 10, 14), at(2027, 2, 10, 16), at(2027, 2, 11, 16)], friday = at(2027, 2, 12, 8)
        XCTAssertEqual(questions(week, asked: asked, opened: now, now: friday), [])
        XCTAssertEqual(questions(week, asked: asked, opened: nil, now: friday), [], "never opened, as far as known")
        XCTAssertEqual(questions(week, asked: asked, opened: friday, now: friday), ["12-14", "12-16", "13-16"])
    }

    func testWhatHasBeenIsLeftOut() {
        XCTAssertEqual(AlertPlan.choose([PlannedAlert(kind: .question, key: "a", fireAt: now)], now: now), [])
    }

    // MARK: Never in class, never at night

    private func classes(_ times: [(Date, Double)]) -> [DateInterval] {
        times.map { DateInterval(start: $0.0, end: $0.0.adding(minutes: $0.1)) }
    }

    private func questionTime(_ end: Date, _ classes: [DateInterval] = []) -> Date? {
        AlertPlan.questionTime(scheduledEnd: end, classes: classes, calendar: newYork)
    }

    func testTheQuestionComesAfterClassButNotAtNight() {
        XCTAssertEqual(questionTime(at(2027, 2, 10, 9, 50)), at(2027, 2, 10, 10, 5))
        XCTAssertEqual(questionTime(at(2027, 2, 10, 21, 44)), at(2027, 2, 10, 21, 59))
        XCTAssertEqual(questionTime(at(2027, 2, 10, 21, 50)), at(2027, 2, 11, 9))
        XCTAssertEqual(questionTime(at(2027, 2, 11, 0, 30)), at(2027, 2, 11, 9))
        // The night the clocks go forward.
        XCTAssertEqual(questionTime(at(2027, 3, 13, 22)), at(2027, 3, 14, 9))
    }

    func testTheQuestionWaitsUntilNoClassIsOn() {
        let day = classes([(at(2027, 2, 10, 9), 50), (at(2027, 2, 10, 10), 50), (at(2027, 2, 10, 10, 55), 50), (at(2027, 2, 10, 14), 50)])
        XCTAssertEqual(questionTime(at(2027, 2, 10, 9, 50), day), at(2027, 2, 10, 11, 50), "over the next two, and 5 minutes for a photo")
        XCTAssertEqual(questionTime(at(2027, 2, 10, 9, 40), classes([(at(2027, 2, 10, 9, 55), 50)])), at(2027, 2, 10, 10, 50), "also at its first minute")
        // In the morning there is a class at 9:00.
        XCTAssertEqual(questionTime(at(2027, 2, 10, 21, 50), classes([(at(2027, 2, 11, 9), 50)])), at(2027, 2, 11, 9, 55))
        // The class it waited for ends at night.
        XCTAssertEqual(questionTime(at(2027, 2, 10, 20, 50), classes([(at(2027, 2, 10, 21), 90)])), at(2027, 2, 11, 9))
    }

    func testBetterNoQuestionThanOneThatIsTooLateToAnswer() {
        let end = at(2027, 2, 10, 9, 50)
        XCTAssertNil(questionTime(end, classes([(at(2027, 2, 10, 10), 1_440)])))
        for minutes in stride(from: 0.0, to: 1_440.0, by: 10.0) {
            let time = questionTime(end.adding(minutes: minutes))
            XCTAssertTrue(Attendance.canAnswer(scheduledEnd: end.adding(minutes: minutes), at: time ?? .distantFuture), "ends \(minutes) later")
        }
    }

    func testAnswersAreAcceptedForADay() {
        let end = at(2027, 2, 10, 9, 50)
        XCTAssertTrue(Attendance.canAnswer(scheduledEnd: end, at: end.adding(hours: 23.9)))
        XCTAssertFalse(Attendance.canAnswer(scheduledEnd: end, at: end.adding(hours: 24)))
    }

    func testTheRecapComesOnMondayMorningOrAfterClass() {
        func time(_ day: Date, _ classes: [DateInterval] = [], _ calendar: Calendar = newYork) -> Date? {
            AlertPlan.recapTime(forWeekOf: day, classes: classes, calendar: calendar)
        }
        XCTAssertEqual(time(at(2027, 2, 10, 12)), at(2027, 2, 15, 8, 45))
        XCTAssertEqual(time(at(2027, 3, 14, 12)), at(2027, 3, 15, 8, 45), "clock change on Sunday")
        XCTAssertEqual(time(at(2027, 2, 10, 12, 0, amsterdam), [], amsterdam), at(2027, 2, 15, 8, 45, amsterdam))
        XCTAssertEqual(time(at(2027, 2, 10, 12), classes([(at(2027, 2, 15, 8, 30), 50)])), at(2027, 2, 15, 9, 25))
    }

    func testClassesAreBackTheEveningBefore() {
        func time(_ first: Date, _ classes: [DateInterval] = []) -> Date? {
            AlertPlan.backTime(firstClass: first, classes: classes, calendar: newYork)
        }
        XCTAssertEqual(time(at(2027, 2, 22, 9)), at(2027, 2, 21, 18))
        XCTAssertEqual(time(at(2027, 3, 15, 9)), at(2027, 3, 14, 18))
        XCTAssertEqual(time(at(2027, 2, 22, 9), classes([(at(2027, 2, 21, 17, 30), 60)])), at(2027, 2, 21, 18, 35))
        XCTAssertNil(time(at(2027, 2, 22, 9), classes([(at(2027, 2, 21, 17, 30), 300)])), "a day later, tomorrow is wrong")
    }
}
