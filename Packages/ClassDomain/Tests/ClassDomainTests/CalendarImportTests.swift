import XCTest
@testable import ClassDomain

/// Finding classes among calendar events, duplicates against the timetable, and the days an
/// every-2-weeks or exact-days class falls on.
final class CalendarImportTests: XCTestCase {
    // Mon 4 Jan 2027 … Thu 7 and 21 Jan are the mockup's lab days.

    private func event(_ title: String, _ day: Date, _ from: (Int, Int), minutes: Int, rule: CalendarEvent.Rule? = nil,
                       seriesEnd: Date? = nil, allDay: Bool = false, cancelled: Bool = false, detached: Bool = false,
                       from original: Date? = nil, location: String? = nil, _ calendar: Calendar = newYork) -> CalendarEvent {
        let start = calendar.date(bySettingHour: from.0, minute: from.1, second: 0, of: day)!
        return CalendarEvent(title: title, location: location, start: start, end: start.adding(minutes: Double(minutes)),
                             isAllDay: allDay, isCancelled: cancelled, isDetached: detached, originalStart: original, rule: rule,
                             seriesEnd: seriesEnd)
    }

    private func range(_ from: Date, weeks: Int, _ calendar: Calendar = newYork) -> DateInterval {
        DateInterval(start: from, end: calendar.date(byAdding: .day, value: weeks * 7, to: from)!)
    }

    private func find(_ events: [CalendarEvent], weeks: Int = 2, from: Date = at(2027, 1, 4),
                      _ calendar: Calendar = newYork) -> [CalendarCandidate] {
        CalendarRepetition.candidates(events, in: range(from, weeks: weeks, calendar), calendar: calendar)
    }

    private func jan(_ day: Int) -> CalendarDay { CalendarDay(year: 2027, month: 1, day: day) }

    // MARK: Rules

    func testWeeklyRuleOnSeveralDays() {
        let days = [at(2027, 1, 4), at(2027, 1, 6), at(2027, 1, 11), at(2027, 1, 13)]
        let found = find(days.map {
            event("BIO 201 - Introduction to Biology", $0, (9, 0), minutes: 50, rule: .weekly(1), location: "SCI 101")
        })
        XCTAssertEqual(found.count, 1)
        let c = found[0].classes[0]
        XCTAssertEqual(found[0].classes.count, 1)
        XCTAssertEqual(c.name, "BIO 201")
        XCTAssertEqual(c.weekdays, [2, 4])
        XCTAssertEqual([c.startMinute, c.endMinute], [540, 590])
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.room, "SCI 101")
        XCTAssertEqual(c.daysOff, [])
        XCTAssertEqual(c.missing, [])
        XCTAssertTrue(found[0].looksLikeClass)
    }

    func testEveryTwoWeeksRuleKeepsTheRightWeek() {
        let found = find([event("BIO lab", at(2027, 1, 14), (14, 30), minutes: 120, rule: .weekly(2))])
        let c = found[0].classes[0]
        guard case .everyTwoWeeks = c.recurrence else { return XCTFail("\(String(describing: c.recurrence))") }
        XCTAssertFalse(c.recurrence!.includes(at(2027, 1, 7), calendar: newYork))
        XCTAssertTrue(c.recurrence!.includes(at(2027, 1, 14), calendar: newYork))
        XCTAssertTrue(c.recurrence!.includes(at(2027, 1, 28), calendar: newYork))
    }

    func testDailyRuleIsAWeeklyClassOnThoseDays() {
        let days = [4, 5, 6, 7, 8, 11, 12, 13, 14, 15].map { at(2027, 1, $0) }
        let c = find(days.map { event("Maths", $0, (8, 0), minutes: 60, rule: .weekly(1)) })[0].classes[0]
        XCTAssertEqual(c.weekdays, [2, 3, 4, 5, 6])
        XCTAssertEqual(c.recurrence, .weekly)
    }

    func testAMonthlyRuleBecomesExactDays() {
        let c = find([event("Seminar", at(2027, 1, 6), (9, 0), minutes: 60, rule: .other)])[0].classes[0]
        XCTAssertEqual(c.recurrence, .exactDates([jan(6)]))
        XCTAssertTrue(c.notes.contains(.onlyChosenDates))
    }

    func testTheEndOfTheSeriesIsKept() {
        let c = find([4, 11].map {
            event("BIO 201", at(2027, 1, $0), (9, 0), minutes: 50, rule: .weekly(1), seriesEnd: at(2027, 4, 9))
        })[0].classes[0]
        XCTAssertEqual(c.lastDay, CalendarDay(year: 2027, month: 4, day: 9))
    }

    // MARK: No rule, as in calendars a school publishes

    func testRepeatedEventsAreWeekly() {
        let c = find([4, 11].map { event("CHEM 110", at(2027, 1, $0), (11, 0), minutes: 75) })[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.notes, [])
    }

    func testEveryOtherWeekWithoutARule() {
        let days = [at(2027, 1, 7), at(2027, 1, 21), at(2027, 2, 4)]
        let c = find(days.map { event("BIO lab", $0, (14, 30), minutes: 120) }, weeks: 5)[0].classes[0]
        guard case .everyTwoWeeks = c.recurrence else { return XCTFail("\(String(describing: c.recurrence))") }
        XCTAssertTrue(c.recurrence!.includes(at(2027, 1, 21), calendar: newYork))
        XCTAssertFalse(c.recurrence!.includes(at(2027, 1, 14), calendar: newYork))
    }

    func testTwiceTwoWeeksApartIsAskedAbout() {
        let c = find([7, 21].map { event("BIO lab", at(2027, 1, $0), (14, 30), minutes: 120) }, weeks: 3)[0].classes[0]
        XCTAssertNil(c.recurrence)
        XCTAssertEqual(c.missing, [.howOften])
        XCTAssertTrue(c.notes.contains(.twoWeeksApart))
        XCTAssertEqual(c.seenOn, jan(7))
    }

    func testSeenOnceIsAskedAbout() {
        let found = find([event("BIO lab", at(2027, 1, 7), (14, 30), minutes: 120),
                          event("Dentist", at(2027, 1, 8), (10, 0), minutes: 30)])
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(found.allSatisfy { $0.classes[0].recurrence == nil })
        XCTAssertTrue(found[0].classes[0].notes.contains(.seenOnce))
        XCTAssertEqual(found.map(\.looksLikeClass), [false, false], "only events with a course code are ticked")
    }

    func testNoPatternBecomesExactDays() {
        let days = [at(2027, 1, 4), at(2027, 1, 25), at(2027, 2, 1)]
        let c = find(days.map { event("Field course", $0, (9, 0), minutes: 180) }, weeks: 8)[0].classes[0]
        XCTAssertEqual(c.recurrence, .exactDates([jan(4), jan(25), CalendarDay(year: 2027, month: 2, day: 1)]))
        XCTAssertTrue(c.notes.contains(.irregular))
        XCTAssertEqual(c.missing, [])
    }

    // MARK: Cancelled, moved and odd events

    func testOneClassDeletedFromTheSeriesIsADayOff() {
        let c = find([4, 11, 25].map { event("BIO 201", at(2027, 1, $0), (9, 0), minutes: 50, rule: .weekly(1)) }, weeks: 4)[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.daysOff, [jan(18)])
    }

    func testOneClassMarkedCancelledIsADayOff() {
        let c = find([4, 11].map {
            event("BIO 201", at(2027, 1, $0), (9, 0), minutes: 50, rule: .weekly(1), cancelled: $0 == 11)
        })[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.cancelledDays, [jan(11)])
        XCTAssertEqual(c.daysOff, [], "cancelled is something else than not there")
    }

    func testACancelledClassWithoutARule() {
        let c = find([4, 11, 25].map { event("BIO 201", at(2027, 1, $0), (9, 0), minutes: 50) }, weeks: 4)[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.daysOff, [jan(18)])
    }

    func testASeriesStartsOnItsOwnFirstDay() {
        // Nothing on 4 January: no day off, and no class either.
        let c = find([11, 18].map { event("BIO 201", at(2027, 1, $0), (9, 0), minutes: 50, rule: .weekly(1)) }, weeks: 3)[0].classes[0]
        XCTAssertEqual(c.firstDay, jan(11))
        XCTAssertEqual(c.daysOff, [])
    }

    func testOneMovedClassStaysASingleDay() {
        let found = find([event("BIO 201", at(2027, 1, 4), (9, 0), minutes: 50, rule: .weekly(1)),
                          event("BIO 201", at(2027, 1, 12), (13, 0), minutes: 50, rule: .weekly(1), detached: true,
                                from: at(2027, 1, 11, 9))])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].classes.count, 1)
        XCTAssertEqual(found[0].classes[0].daysOff, [], "moved, not off")
        XCTAssertEqual(found[0].classes[0].moves, [ImportedMove(from: jan(11), to: jan(12), startMinute: 780, endMinute: 830)])
    }

    func testAllDayVeryLongAndEmptyEventsAreLeftOut() {
        XCTAssertEqual(find([event("Reading week", at(2027, 1, 4), (0, 0), minutes: 1440, allDay: true),
                             event("Festival", at(2027, 1, 5), (9, 0), minutes: 700),
                             event("Reminder", at(2027, 1, 5), (9, 0), minutes: 0)]), [])
    }

    func testTheSameEventInTwoCalendarsCountsOnce() {
        let twice = find([4, 11, 4, 11].map { event("BIO 201", at(2027, 1, $0), (9, 0), minutes: 50) })
        XCTAssertEqual(twice[0].classes.count, 1)
        XCTAssertEqual(twice[0].classes[0].recurrence, .weekly)
    }

    func testDifferentTimesAreDifferentClasses() {
        let found = find([event("BIO 201", at(2027, 1, 4), (9, 0), minutes: 50, rule: .weekly(1)),
                          event("BIO 201", at(2027, 1, 7), (14, 30), minutes: 50, rule: .weekly(1))])
        XCTAssertEqual(found.count, 1, "one name to tick")
        XCTAssertEqual(found[0].classes.map(\.startMinute), [540, 870])
    }

    // MARK: Daylight saving

    func testDaylightSavingKeepsTheClockTime() {
        // New York moves its clocks on 14 March 2027: 9:00 stays 9:00 and that week is an hour short.
        let weekly = find([at(2027, 3, 8), at(2027, 3, 15), at(2027, 3, 22)].map { event("BIO 201", $0, (9, 0), minutes: 50) },
                          weeks: 3, from: at(2027, 3, 8))
        XCTAssertEqual(weekly[0].classes.count, 1)
        XCTAssertEqual(weekly[0].classes[0].startMinute, 540)
        XCTAssertEqual(weekly[0].classes[0].recurrence, .weekly)

        let labs = find([at(2027, 3, 4), at(2027, 3, 18), at(2027, 4, 1)].map { event("BIO lab", $0, (14, 30), minutes: 120) },
                        weeks: 5, from: at(2027, 3, 1))
        XCTAssertTrue(labs[0].classes[0].recurrence!.includes(at(2027, 4, 15), calendar: newYork))
        XCTAssertFalse(labs[0].classes[0].recurrence!.includes(at(2027, 4, 8), calendar: newYork))
    }

    func testAutumnClockChangeInEurope() {
        let days = [at(2027, 10, 25, 0, 0, amsterdam), at(2027, 11, 1, 0, 0, amsterdam)]
        let c = find(days.map { event("Maths", $0, (9, 0), minutes: 50, amsterdam) }, from: days[0], amsterdam)[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.startMinute, 540)
    }

    // MARK: Duplicates

    private let bio = ExistingClass(id: "bio", name: "Bio 201", weekdays: [2, 4], startMinute: 540, endMinute: 590,
                                    firstDay: CalendarDay(year: 2027, month: 1, day: 4), lastDay: CalendarDay(year: 2027, month: 4, day: 9))

    private func imported(_ name: String, _ days: Set<Int>, _ start: Int?, _ end: Int?,
                          _ r: MeetingRecurrence? = .weekly) -> ImportedClass {
        ImportedClass(name: name, weekdays: days, startMinute: start, endMinute: end, recurrence: r)
    }

    private func match(_ i: ImportedClass, _ existing: [ExistingClass]? = nil) -> ImportMatch {
        TimetableImport.match(i, against: existing ?? [bio], calendar: newYork)
    }

    func testDuplicatesAreFound() {
        XCTAssertEqual(match(imported("BIO201", [2, 4], 540, 590)), .duplicate(existingID: "bio"))
        XCTAssertEqual(match(imported("BIO 201", [2, 4], 540, nil)), .duplicate(existingID: "bio"), "the end is known already")
        XCTAssertEqual(match(imported("CHEM 110", [2, 4], 540, 590)), .new)
        XCTAssertEqual(match(imported("", [2, 4], 540, 590)), .new)
    }

    func testAChangedClassIsAskedAbout() {
        XCTAssertEqual(match(imported("BIO 201", [2, 4], 600, 650)), .differs(existingID: "bio"))
        XCTAssertEqual(match(imported("BIO 201", [2, 4, 6], 540, 590)), .differs(existingID: "bio"))
        let thursday = ExistingClass(id: "thu", name: "BIO 201", weekdays: [5], startMinute: 870, endMinute: 990,
                                     firstDay: jan(4), lastDay: CalendarDay(year: 2027, month: 4, day: 9))
        XCTAssertEqual(match(imported("BIO 201", [5], 900, 990), [bio, thursday]), .differs(existingID: "thu"), "the closest one")
    }

    func testRhythmIsPartOfADuplicate() {
        func two(_ day: Int) -> MeetingRecurrence { .everyTwoWeeks(anchor: jan(day)) }
        let lab = ExistingClass(id: "lab", name: "BIO lab", weekdays: [5], startMinute: 870, endMinute: 990, recurrence: two(7),
                                firstDay: jan(4), lastDay: CalendarDay(year: 2027, month: 4, day: 9))
        XCTAssertEqual(match(imported("BIO lab", [5], 870, 990, two(21)), [lab]), .duplicate(existingID: "lab"))
        XCTAssertEqual(match(imported("BIO lab", [5], 870, 990, two(14)), [lab]), .differs(existingID: "lab"))
        XCTAssertEqual(match(imported("BIO lab", [5], 870, 990, .weekly), [lab]), .differs(existingID: "lab"))
        XCTAssertEqual(match(imported("BIO lab", [5], 870, 990, nil), [lab]), .duplicate(existingID: "lab"))
    }

    // MARK: Days

    func testMonthGridStartsOnMonday() {
        let january = MonthGrid(year: 2027, month: 1)
        let cells = january.cells(calendar: newYork)
        XCTAssertEqual(cells.prefix(5).map { $0?.day }, [nil, nil, nil, nil, 1])
        XCTAssertEqual(cells.count, 35)
        XCTAssertEqual(cells.compactMap { $0 }.last, jan(31))
        XCTAssertEqual(MonthGrid(year: 2026, month: 12).next, january)
        XCTAssertEqual(january.previous, MonthGrid(year: 2026, month: 12))
        XCTAssertEqual(MonthGrid(year: 2027, month: 2).cells(calendar: newYork).count, 28, "February 2027 starts on a Monday")
        XCTAssertLessThan(MonthGrid(year: 2026, month: 12), january)
        var sundayFirst = newYork
        sundayFirst.firstWeekday = 1
        XCTAssertEqual(january.cells(calendar: sundayFirst), cells, "Monday first, whatever the phone says")
    }

    func testNextDays() {
        func days(_ r: MeetingRecurrence, _ weekdays: Set<Int> = [5]) -> [Int] {
            ClassDays.next(3, weekdays: weekdays, recurrence: r, from: at(2027, 1, 5), calendar: newYork).map { $0.month * 100 + $0.day }
        }
        XCTAssertEqual(days(.weekly), [107, 114, 121])
        XCTAssertEqual(days(.everyTwoWeeks(anchor: jan(14))), [114, 128, 211])
        XCTAssertEqual(days(.exactDates([jan(2), jan(23)])), [123])
        XCTAssertEqual(days(.weekly, []), [])
    }
}
