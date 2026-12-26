import XCTest
@testable import ClassDomain

/// The rule of importing a class again, day by day (`TimetableMerge`). Day 0 is Monday 4 January 2027.
final class TimetableMergeTests: XCTestCase {
    private let line: DayLine = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return DayLine(from: CalendarDay(year: 2027, month: 1, day: 4), count: 200, calendar: c)
    }()
    private let nine = ClassSlot(start: 540, end: 590), ten = ClassSlot(start: 600, end: 650)
    private let mon = 2, wed = 4, thu = 5

    private func days(_ stretches: (Int, Int, [Int: ClassSlot])...) -> TimetableMerge.Days {
        TimetableMerge.days(stretches.map { .init(from: $0.0, to: $0.1, week: $0.2) }, line: line)
    }

    /// Seen on every one of its days up to `looked`.
    private func series(_ week: [Int: ClassSlot], _ from: Int, _ last: Int?, looked: Int, listed: Bool = false, truly: Int = 999) -> TimetableMerge.Series {
        let seen = (from...max(from, min(looked, last ?? truly))).filter { week[line.weekday($0)] != nil }
        return .init(week: week, from: from, last: last, seen: Set(seen), listed: listed ? Set(week.keys) : [])
    }

    private func after(_ saved: TimetableMerge.Days, _ found: [TimetableMerge.Series], from first: Int = 0, looked: Int = 13) -> TimetableMerge.Days {
        let current = Dictionary(saved.filter { $0.key < 7 }.map { (line.weekday($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        return TimetableMerge.after(saved: saved, current: current, found: found, looked: first...looked, until: 100, line: line)
    }

    func testTheLine() {
        XCTAssertEqual((0..<8).map(line.weekday), [2, 3, 4, 5, 6, 7, 1, 2])
        XCTAssertEqual([line.week(6), line.week(7)], [0, 1])
        XCTAssertEqual(line.number(CalendarDay(year: 2027, month: 3, day: 15)), 70, "past the night the clocks change")
    }

    func testAWeekdayThatWasNotReachedKeepsItsSavedChange() {
        let saved = days((0, 13, [mon: nine, wed: nine]), (14, 100, [mon: ten, wed: ten]))
        // Looked at until Tuesday the 19th: Monday is at ten already, Wednesday wasn't seen at ten.
        let found = [series([mon: nine, wed: nine], 0, nil, looked: 13, listed: true), series([mon: ten], 14, nil, looked: 15, listed: true)]
        XCTAssertEqual(after(saved, found, looked: 15), saved)
        // Nothing saved yet: Wednesday goes on until it's seen.
        XCTAssertEqual(after(days((0, 100, [mon: nine, wed: nine])), found, looked: 15), days((0, 13, [mon: nine, wed: nine]), (14, 100, [mon: ten, wed: nine])))
    }

    func testPutOffEndedAndPaused() {
        let saved = days((0, 13, [mon: nine]), (14, 100, [mon: ten]))
        XCTAssertEqual(after(saved, [series([mon: nine], 0, 20, looked: 13)]), days((0, 20, [mon: nine]), (21, 100, [mon: ten])))
        XCTAssertEqual(after(saved, [series([mon: nine], 0, 13, looked: 30)], looked: 30), days((0, 13, [mon: nine])))
        XCTAssertEqual(after(saved, [series([mon: nine], 0, 13, looked: 30), series([mon: ten], 21, nil, looked: 30)], looked: 30),
                       days((0, 13, [mon: nine]), (21, 100, [mon: ten])))
    }

    func testOneMissingClassIsNoEnd() {
        let saved = days((0, 100, [mon: nine, wed: nine]))
        let wednesdays = series([wed: nine], 0, nil, looked: 13, listed: true)
        XCTAssertEqual(after(saved, [series([mon: nine], 0, nil, looked: 13, listed: true, truly: 6), wednesdays]), saved, "a holiday")
        XCTAssertEqual(after(saved, [wednesdays]), days((0, 100, [wed: nine])), "two of them")
        // A new weekday doesn't say that another one stopped.
        let moved = [series([mon: nine], 0, nil, looked: 13, listed: true), series([wed: nine], 0, nil, looked: 13, listed: true, truly: 6),
                     series([thu: nine], 10, nil, looked: 13, listed: true)]
        XCTAssertEqual(after(saved, moved), days((0, 9, [mon: nine, wed: nine]), (10, 100, [mon: nine, wed: nine, thu: nine])))
    }

    func testDaysBeforeTheFirstOneLookedAtStay() {
        let saved = days((0, 100, [wed: nine]))
        XCTAssertEqual(after(saved, [series([thu: nine], 21, nil, looked: 33)], from: 20, looked: 33), days((0, 19, [wed: nine]), (20, 100, [thu: nine])))
    }

    func testATemporaryTime() {
        let saved = days((0, 13, [mon: nine]), (14, 27, [mon: ten]), (28, 100, [mon: nine]))
        XCTAssertEqual(after(saved, [series([mon: nine], 0, 13, looked: 13)]), saved, "the rest wasn't looked at")
        // It really ends: what was saved after it is only the same class going on.
        let always = days((0, 100, [mon: nine]))
        XCTAssertEqual(after(always, [series([mon: nine], 0, 13, looked: 14)], looked: 14), days((0, 13, [mon: nine])))
        // Not looked at after it: nobody knows.
        XCTAssertEqual(after(always, [series([mon: nine], 0, 13, looked: 13)]), always)
        // One class at another time doesn't change a repeating event.
        let once = TimetableMerge.Series(week: [mon: ten], from: 7, last: nil, seen: [7], listed: [mon])
        XCTAssertEqual(after(days((0, 100, [mon: nine])), [.init(week: [mon: nine], from: 0, last: nil, seen: [0]), once]),
                       days((0, 6, [mon: nine]), (7, 13, [mon: ten]), (14, 100, [mon: nine])))
    }

    func testOneClassAtAnotherTimeEndsWithItsSeries() {
        // The last class of a series was at ten, once.
        let once = TimetableMerge.Series(week: [mon: ten], from: 14, last: nil, seen: [14], listed: [mon])
        let all = [TimetableMerge.Series(week: [mon: nine], from: 0, last: 15, seen: [0, 7]), once]
        XCTAssertEqual(after(days((0, 100, [mon: nine])), all, looked: 27), days((0, 13, [mon: nine]), (14, 20, [mon: ten])))
    }

    func testAWeekdayWhoseNewTimeWasNotSeenStays() {
        // Both end on the 17th. Mondays are at ten after that; Wednesday the 20th wasn't looked at.
        let saved = days((0, 100, [mon: nine, wed: nine]))
        let ended = [series([mon: nine], 0, 13, looked: 14), series([wed: nine], 0, 13, looked: 14)]
        XCTAssertEqual(after(saved, ended + [series([mon: ten], 14, nil, looked: 14)], looked: 14),
                       days((0, 13, [mon: nine, wed: nine]), (14, 100, [mon: ten, wed: nine])))
        // Only Wednesdays end: that counts once Wednesday the 20th was looked at.
        XCTAssertEqual(after(saved, [series([mon: nine], 0, nil, looked: 14), series([wed: nine], 0, 13, looked: 14)], looked: 14), saved)
        XCTAssertEqual(after(saved, [series([mon: nine], 0, nil, looked: 16), series([wed: nine], 0, 13, looked: 16)], looked: 16),
                       days((0, 13, [mon: nine, wed: nine]), (14, 100, [mon: nine])))
        // Both end, and Monday the 18th has nothing: the class is over, also on Wednesdays.
        XCTAssertEqual(after(saved, ended, looked: 14), days((0, 13, [mon: nine, wed: nine])))
    }

    func testAPictureLeavesAChangeInItsOwnWeek() {
        let saved = days((0, 2, [mon: nine, thu: nine]), (3, 100, [mon: nine, thu: ten]))
        let picture = TimetableMerge.Series(week: [mon: ten, thu: nine], from: 0, last: nil, seen: [])
        let after = TimetableMerge.after(saved: saved, current: [mon: nine, thu: nine], found: [picture], looked: nil, until: 100, line: line)
        XCTAssertEqual(after, days((0, 100, [mon: ten, thu: ten])))
    }

    func testStretches() {
        let all = days((0, 13, [mon: nine, wed: nine]), (14, 50, [mon: ten, wed: nine]), (70, 90, [mon: ten]))
        let stretches = TimetableMerge.stretches(all, until: 100, line: line, ends: [92])
        XCTAssertEqual(stretches.map(\.from), [0, 14, 70])
        XCTAssertEqual(stretches.last?.to, 90, "to the day before the next one it isn't on")
        XCTAssertEqual(TimetableMerge.days(stretches, line: line), all)
        XCTAssertEqual(TimetableMerge.stretches([:], until: 100, line: line), [])
    }
}
