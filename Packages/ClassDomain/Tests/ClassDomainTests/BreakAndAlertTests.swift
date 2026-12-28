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
        XCTAssertEqual(marks.undo(breakID: "a", at: at(2027, 2, 17)).map(\.id), ["coming"])
        XCTAssertEqual(marks.occurrenceIDs, ["mine", "over"])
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
        XCTAssertEqual(count(plan, .classStart), 60 - 3 - 16)
        XCTAssertEqual(plan.first { $0.kind == .classStart }?.key, "0", "the nearest")
    }

    func testRoomThatOneKindLeavesGoesToTheOther() {
        let few = AlertPlan.choose(alerts(.classStart, 100, every: 5) + alerts(.question, 3, every: 5), now: now)
        XCTAssertEqual([count(few, .question), count(few, .classStart)], [3, 57])
        let many = AlertPlan.choose(alerts(.classStart, 10, every: 5) + alerts(.question, 100, every: 5), now: now)
        XCTAssertEqual([count(many, .question), count(many, .classStart)], [50, 10])
    }

    func testWhatHasBeenIsLeftOut() {
        XCTAssertEqual(AlertPlan.choose([PlannedAlert(kind: .question, key: "a", fireAt: now)], now: now), [])
    }

    func testTheQuestionComesAfterClassButNotAtNight() {
        XCTAssertEqual(AlertPlan.questionTime(scheduledEnd: at(2027, 2, 10, 9, 50), calendar: newYork), at(2027, 2, 10, 10, 5))
        XCTAssertEqual(AlertPlan.questionTime(scheduledEnd: at(2027, 2, 10, 21, 44), calendar: newYork), at(2027, 2, 10, 21, 59))
        XCTAssertEqual(AlertPlan.questionTime(scheduledEnd: at(2027, 2, 10, 21, 50), calendar: newYork), at(2027, 2, 11, 9))
        XCTAssertEqual(AlertPlan.questionTime(scheduledEnd: at(2027, 2, 11, 0, 30), calendar: newYork), at(2027, 2, 11, 9))
        // The night the clocks go forward.
        XCTAssertEqual(AlertPlan.questionTime(scheduledEnd: at(2027, 3, 13, 22), calendar: newYork), at(2027, 3, 14, 9))
    }

    func testTheRecapComesOnMondayMorning() {
        XCTAssertEqual(AlertPlan.recapTime(forWeekOf: at(2027, 2, 10, 12), calendar: newYork), at(2027, 2, 15, 8, 45))
        XCTAssertEqual(AlertPlan.recapTime(forWeekOf: at(2027, 3, 14, 12), calendar: newYork), at(2027, 3, 15, 8, 45), "clock change on Sunday")
        XCTAssertEqual(AlertPlan.recapTime(forWeekOf: at(2027, 2, 10, 12, 0, amsterdam), calendar: amsterdam), at(2027, 2, 15, 8, 45, amsterdam))
    }

    func testClassesAreBackTheEveningBefore() {
        XCTAssertEqual(AlertPlan.backTime(firstClass: at(2027, 2, 22, 9), calendar: newYork), at(2027, 2, 21, 18))
        XCTAssertEqual(AlertPlan.backTime(firstClass: at(2027, 3, 15, 9), calendar: newYork), at(2027, 3, 14, 18))
    }
}
