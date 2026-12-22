import XCTest
@testable import ClassDomain

/// Calendars the import once read wrong without saying so (review of stage 7), and their relatives: first
/// and last days, cancelled and moved classes, exams and private events, and duplicates of saved classes.
final class CalendarImportFixTests: XCTestCase {
    // Mon 4 Jan 2027 is "today" in most of these.

    private func event(_ title: String, _ day: Date, _ from: (Int, Int) = (9, 0), minutes: Int = 50, rule: CalendarEvent.Rule? = .weekly(1),
                       weekdays: Set<Int> = [], start: Date? = nil, until: Date? = nil, count: Int? = nil, cancelled: Bool = false,
                       movedFrom original: Date? = nil) -> CalendarEvent {
        let begin = newYork.date(bySettingHour: from.0, minute: from.1, second: 0, of: day)!
        return CalendarEvent(title: title, start: begin, end: begin.adding(minutes: Double(minutes)), isCancelled: cancelled,
                             isDetached: original != nil, originalStart: original ?? begin, rule: rule, ruleWeekdays: weekdays,
                             seriesStart: start, seriesEnd: until, count: count)
    }

    private func find(_ events: [CalendarEvent], weeks: Int = 2, from: Date = at(2027, 1, 4)) -> [CalendarCandidate] {
        let range = DateInterval(start: from, end: newYork.date(byAdding: .day, value: weeks * 7, to: from)!)
        return CalendarRepetition.candidates(events, in: range, calendar: newYork)
    }

    private func jan(_ day: Int) -> CalendarDay { CalendarDay(year: 2027, month: 1, day: day) }
    private func day(_ month: Int, _ day: Int) -> CalendarDay { CalendarDay(year: 2027, month: month, day: day) }

    // MARK: 1. First and last days

    func testAClassHasItsOwnFirstDay() {
        let c = find([11].map { event("BIO 201", at(2027, 1, $0)) })[0].classes[0]
        XCTAssertEqual(c.firstDay, jan(11), "not 4 January, when it was imported")
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertNil(c.lastDay)
        XCTAssertFalse(c.asksLastDay, "the series goes on: the term's last day")
    }

    func testACancelledFirstClassIsADayOff() {
        let c = find([4, 11].map { event("BIO 201", at(2027, 1, $0), cancelled: $0 == 4) })[0].classes[0]
        XCTAssertEqual(c.firstDay, jan(4))
        XCTAssertEqual(c.cancelledDays, [jan(4)])
        XCTAssertEqual(c.recurrence, .weekly)
        // Also in a calendar that lists each class.
        let listed = find([4, 11].map { event("BIO 201", at(2027, 1, $0), rule: nil, cancelled: $0 == 4) })[0].classes[0]
        XCTAssertEqual(listed.cancelledDays, [jan(4)])
        XCTAssertEqual(listed.recurrence, .weekly)
    }

    func testASeriesThatEndsAfterANumberOfTimes() {
        let c = find([4, 11].map { event("BIO 201", at(2027, 1, $0), start: at(2027, 1, 4, 9), count: 3) })[0].classes[0]
        XCTAssertEqual(c.lastDay, jan(18))
        XCTAssertFalse(c.asksLastDay)
        // Three days a week, already running.
        let mwf = find([4, 6, 8].map { event("BIO 201", at(2027, 1, $0), weekdays: [2, 4, 6], start: at(2026, 12, 30, 9), count: 7) })[0].classes[0]
        XCTAssertEqual(mwf.lastDay, jan(13), "30 Dec, 1, 4, 6, 8, 11, 13 Jan")
        XCTAssertEqual(mwf.weekdays, [2, 4, 6])
        let lab = find([7].map { event("BIO 201 Lab", at(2027, 1, $0), rule: .weekly(2), start: at(2027, 1, 7, 9), count: 4) })[0].classes[0]
        XCTAssertEqual(lab.lastDay, day(2, 18))
    }

    func testASeriesWithAnUnknownEndIsAsked() {
        let c = find([4, 11].map { event("BIO 201", at(2027, 1, $0), count: 3) })[0].classes[0]
        XCTAssertNil(c.lastDay)
        XCTAssertEqual(c.missing, [.lastDay])
    }

    func testASplitSeriesIsTwoClassesOneAfterTheOther() {
        // 9:00 until 11 January, 10:00 from the 18th. iOS ends the old series just before the new one starts.
        for until in [at(2027, 1, 11, 23, 59), at(2027, 1, 18, 8, 59), at(2027, 1, 17, 23, 59), at(2027, 1, 11, 9)] {
            let found = find([4, 11].map { event("BIO 201", at(2027, 1, $0), until: until) } + [18, 25].map { event("BIO 201", at(2027, 1, $0), (10, 0)) }, weeks: 4)
            XCTAssertEqual(found.count, 1)
            let classes = found[0].classes
            XCTAssertEqual(classes.map(\.startMinute), [540, 600])
            XCTAssertEqual(classes.map(\.firstDay), [jan(4), jan(18)])
            XCTAssertLessThan(classes[0].lastDay!, jan(18), "\(until)")
            XCTAssertEqual(classes.map(\.daysOff), [[], []])
            XCTAssertEqual(classes.map(\.notes), [[], []])
        }
    }

    func testTwoSeriesInOneSlot() {
        // Made again after a break: it goes on, and the break is a gap.
        let c = find([4].map { event("BIO 201", at(2027, 1, $0), until: at(2027, 1, 5)) } + [18, 25].map { event("BIO 201", at(2027, 1, $0)) }, weeks: 4)[0].classes[0]
        XCTAssertNil(c.lastDay, "the second one has no end")
        XCTAssertEqual(c.daysOff, [jan(11)])
    }

    func testTwoSeriesThatTakeTurnsAreEveryWeek() {
        let c = find([4, 11, 18, 25].map { event("BIO 201", at(2027, 1, $0), rule: .weekly(2)) }, weeks: 4)[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.daysOff, [])
    }

    func testDaysThatStartLaterAreAClassOfTheirOwn() {
        // Monday from the 4th, Wednesday only from the 20th: together, Wednesday the 6th would count.
        let found = find([4, 11, 18, 25].map { event("BIO 201", at(2027, 1, $0)) } + [20, 27].map { event("BIO 201", at(2027, 1, $0)) }, weeks: 4)
        XCTAssertEqual(found[0].classes.map(\.weekdays), [[2], [4]])
        XCTAssertEqual(found[0].classes.map(\.firstDay), [jan(4), jan(20)])
        // A series that starts on a Wednesday is still one class.
        let one = find([6, 13].map { event("BIO 201", at(2027, 1, $0)) } + [11].map { event("BIO 201", at(2027, 1, $0)) })
        XCTAssertEqual(one[0].classes.map(\.weekdays), [[2, 4]])
        XCTAssertEqual(one[0].classes[0].firstDay, jan(6))
    }

    func testAListedClassThatStopsIsAsked() {
        // A school calendar with each class in it; six weeks, but it stops after three.
        let c = find([4, 11, 18].map { event("BIO 201", at(2027, 1, $0), rule: nil) }, weeks: 6)[0].classes[0]
        XCTAssertEqual(c.recurrence, .weekly)
        XCTAssertEqual(c.missing, [.lastDay])
        XCTAssertTrue(c.notes.contains(.stopsAfter(jan(18))))
    }

    // MARK: 2. Cancelled and moved

    func testAMovedClassKnowsTheDayItReplaces() {
        let found = find([event("BIO 201", at(2027, 1, 4)), event("BIO 201", at(2027, 1, 12), (13, 0), movedFrom: at(2027, 1, 11, 9)),
                          event("BIO 201", at(2027, 1, 18))], weeks: 3)
        let c = found[0].classes[0]
        XCTAssertEqual(found[0].classes.count, 1)
        XCTAssertEqual(c.moves, [ImportedMove(from: jan(11), to: jan(12), startMinute: 780, endMinute: 830)])
        XCTAssertEqual(c.daysOff, [])
        XCTAssertEqual(c.weekdays, [2])
    }

    func testAClassMovedOutOfTheDatesIsStillAMove() {
        let c = find([event("BIO 201", at(2027, 1, 4)), event("BIO 201", at(2027, 1, 20), (13, 0), movedFrom: at(2027, 1, 11, 9))])[0].classes[0]
        XCTAssertEqual(c.moves.map(\.to), [jan(20)])
        XCTAssertEqual(c.daysOff, [])
    }

    func testAMovedClassOnItsOwn() {
        // Its series isn't in the chosen dates.
        let c = find([event("BIO 201", at(2027, 1, 12), (13, 0), movedFrom: at(2027, 1, 11, 9))])[0].classes[0]
        XCTAssertEqual(c.recurrence, .exactDates([jan(12)]))
        XCTAssertEqual(c.replaces, jan(11))
        XCTAssertTrue(c.notes.contains(.movedOnce))
    }

    func testMovedAndThenCancelledIsOffOnItsOwnDay() {
        let c = find([event("BIO 201", at(2027, 1, 4)), event("BIO 201", at(2027, 1, 12), (13, 0), cancelled: true, movedFrom: at(2027, 1, 11, 9))])[0].classes
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].cancelledDays, [jan(11)])
        XCTAssertEqual(c[0].moves, [])
    }

    func testAChangedRoomIsNotAMove() {
        let c = find([event("BIO 201", at(2027, 1, 4)), event("BIO 201", at(2027, 1, 11), movedFrom: at(2027, 1, 11, 9))])[0].classes
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].moves, [])
        XCTAssertEqual(c[0].notes, [])
    }

    // MARK: 7. Exams, office hours, cancelled titles

    func testExamsAndOfficeHoursAreApartAndNotTicked() {
        for extra in ["BIO 201 Office hours", "BIO 201 Midterm", "BIO 201 - Final exam", "BIO 201 Quiz 2", "BIO 201 Lab report due",
                      "BIO 201 study group", "Exam: BIO 201", "BIO 201 Pizza with the TAs"] {
            let found = find([4, 11].map { event("BIO 201 - Introduction to Biology", at(2027, 1, $0)) } + [event(extra, at(2027, 1, 7), (14, 0), rule: nil)])
            XCTAssertEqual(found.count, 2, extra)
            XCTAssertEqual(found.map(\.looksLikeClass), [true, false], extra)
            XCTAssertEqual(found[0].name, "BIO 201", extra)
            XCTAssertEqual(found[0].classes.map(\.weekdays), [[2]], extra)
            XCTAssertEqual(found[1].name, extra)
        }
        // Also when there is nothing else of that course, every week, or at the time of the class.
        XCTAssertEqual(find([4, 11].map { event("BIO 201 Office hours", at(2027, 1, $0)) }).map(\.looksLikeClass), [false])
        let inClass = find([4, 18].map { event("BIO 201", at(2027, 1, $0)) } + [event("BIO 201 Midterm", at(2027, 1, 11), rule: nil)], weeks: 3)
        XCTAssertEqual(inClass.map(\.name), ["BIO 201", "BIO 201 Midterm"])
        XCTAssertEqual(inClass[0].classes[0].cancelledDays, [], "the class isn't cancelled")
        XCTAssertEqual(inClass[0].classes[0].daysOff, [jan(11)], "asked, and off by default")
    }

    func testACancelledTitleIsCancelled() {
        for title in ["Canceled: BIO 201", "Cancelled: BIO 201 - Introduction to Biology", "BIO 201 (CANCELLED)", "BIO 201 - no class", "CANCELED BIO 201"] {
            let found = find([event("BIO 201 - Introduction to Biology", at(2027, 1, 4)), event(title, at(2027, 1, 11))])
            XCTAssertEqual(found.count, 1, title)
            XCTAssertEqual(found[0].classes.count, 1, title)
            XCTAssertEqual(found[0].classes[0].cancelledDays, [jan(11)], title)
        }
    }

    func testACancelledCourseIsNotTicked() {
        let found = find([4, 11].map { event("Canceled: BIO 201", at(2027, 1, $0)) })
        XCTAssertEqual(found.map(\.looksLikeClass), [false])
        XCTAssertEqual(found.map(\.isCancelled), [true])
        XCTAssertEqual(found[0].classes[0].cancelledDays, [jan(4), jan(11)], "to mark them on a class that's already saved")
    }

    func testTopicsInTheTitleAreOneClass() {
        // A course site that names every meeting.
        let topics = [(4, "Cells"), (6, "Tissue"), (11, "Genes"), (13, "Mitosis")]
        let found = find(topics.map { event("BIO 201: \($1)", at(2027, 1, $0), rule: nil) })
        XCTAssertEqual(found.map(\.name), ["BIO 201"])
        XCTAssertEqual(found[0].classes.map(\.weekdays), [[2, 4]])
        XCTAssertTrue(found[0].looksLikeClass)
    }

    func testTheFullTitleInAnotherCalendarIsTheSameClass() {
        let found = find([4, 11].flatMap { [event("BIO 201", at(2027, 1, $0)), event("BIO 201 - Introduction to Biology", at(2027, 1, $0))] })
        XCTAssertEqual(found.map(\.name), ["BIO 201"])
        XCTAssertEqual(found[0].classes.count, 1)
    }

    // MARK: 9. Private events

    func testOnlyEventsWithACourseCodeAreTicked() {
        for title in ["Therapy", "Gym", "Maths", "Lunch with Sam", "Dr. Kim, Suite 204", "Therapy STE 300", "Flight KL 1234", "Lab", "Seminar"] {
            XCTAssertEqual(find([4, 11].map { event(title, at(2027, 1, $0)) }).map(\.looksLikeClass), [false], title)
        }
        for title in ["BIO 201", "BIO201", "Bio 201: Cells", "BIO 201 Lab", "Lecture BIO 201", "Introduction to Biology (BIO 201)", "MATH 51"] {
            XCTAssertEqual(find([4, 11].map { event(title, at(2027, 1, $0)) }).map(\.looksLikeClass), [true], title)
        }
        XCTAssertEqual(find([4, 11].map { event("Therapy STE 300", at(2027, 1, $0)) })[0].name, "Therapy STE 300", "all of the title, to choose by")
    }

    // MARK: 3 and 4. Classes already in the timetable

    private func saved(_ name: String = "BIO 201", _ days: Set<Int> = [2], _ start: Int = 540, first: CalendarDay? = nil, last: CalendarDay,
                       _ r: MeetingRecurrence = .weekly) -> ExistingClass {
        ExistingClass(id: "old", name: name, weekdays: days, startMinute: start, endMinute: start + 50, recurrence: r,
                      firstDay: first ?? CalendarDay(year: 2026, month: 9, day: 7), lastDay: last)
    }

    private func imported(_ name: String = "BIO 201", _ days: Set<Int> = [2], _ start: Int = 540, first: CalendarDay? = nil, last: CalendarDay?,
                          _ r: MeetingRecurrence? = .weekly) -> ImportedClass {
        var c = ImportedClass(name: name, weekdays: days, startMinute: start, endMinute: start + 50, recurrence: r)
        c.firstDay = first ?? jan(4)
        c.lastDay = last
        return c
    }

    private func match(_ i: ImportedClass, _ e: ExistingClass, sure: Bool = false) -> ImportMatch {
        TimetableImport.match(i, against: [e], knowsLastDay: sure, calendar: newYork)
    }

    func testTheSameClassInANewTermIsNew() {
        XCTAssertEqual(match(imported(last: day(4, 9)), saved(last: CalendarDay(year: 2026, month: 12, day: 18))), .new)
        // Another time in the old term is history too, not a changed class.
        XCTAssertEqual(match(imported(last: day(4, 9)), saved("BIO 201", [3], 600, last: CalendarDay(year: 2026, month: 12, day: 18))), .new)
    }

    func testATermThatEndsEarlierIsAskedAbout() {
        XCTAssertEqual(match(imported(last: day(4, 9)), saved(last: day(1, 29))), .otherDates(existingID: "old"))
        XCTAssertEqual(match(imported(last: day(4, 9)), saved(last: day(4, 5))), .duplicate(existingID: "old"), "no Monday in between")
        XCTAssertEqual(match(imported(last: nil), saved(last: day(1, 29))), .duplicate(existingID: "old"), "the end isn't answered yet")
        // Starts earlier than ours.
        XCTAssertEqual(match(imported(last: day(4, 9)), saved(first: jan(18), last: day(4, 9))), .otherDates(existingID: "old"))
    }

    func testASeriesThatStopsBeforeOursIsAskedAbout() {
        XCTAssertEqual(match(imported(last: jan(11)), saved(last: day(4, 9)), sure: true), .otherDates(existingID: "old"))
        XCTAssertEqual(match(imported(last: jan(11)), saved(last: day(4, 9))), .duplicate(existingID: "old"), "only when the calendar says so")
    }

    private func clash(_ i: ImportedClass, _ e: ExistingClass) -> Bool { !TimetableImport.clashes(i, with: [e], calendar: newYork).isEmpty }

    func testAnotherNameAtTheSameTimeIsAClash() {
        let bio = saved(last: day(4, 9))
        XCTAssertEqual(match(imported("Introduction to Biology", last: day(4, 9)), bio), .new)
        XCTAssertTrue(clash(imported("Introduction to Biology", last: day(4, 9)), bio))
        XCTAssertTrue(clash(imported("Introduction to Biology", [2, 4], 570, last: day(4, 9)), bio), "half of it")
        XCTAssertFalse(clash(imported("CHEM 110", [2], 590, last: day(4, 9)), bio), "right after it")
        XCTAssertFalse(clash(imported("CHEM 110", [3], last: day(4, 9)), bio))
        XCTAssertFalse(clash(imported("CHEM 110", last: day(4, 9)), saved(last: CalendarDay(year: 2026, month: 12, day: 18))), "last term")
        XCTAssertFalse(clash(imported("CHEM 110", last: day(4, 9), .everyTwoWeeks(anchor: jan(4))),
                             saved(last: day(4, 9), .everyTwoWeeks(anchor: jan(11)))), "in the other week")
        XCTAssertTrue(clash(imported("CHEM 110", last: day(4, 9), nil), saved(last: day(4, 9), .everyTwoWeeks(anchor: jan(11)))), "maybe")
        XCTAssertTrue(clash(imported("CHEM 110", last: nil, .exactDates([jan(11)])), bio))
        XCTAssertFalse(clash(imported("CHEM 110", last: nil, .exactDates([jan(12)])), bio))
    }

    func testClassesOneAfterTheOtherAreNotAtTheSameTime() {
        let a = imported(last: jan(11)), b = imported("BIO 201", [2], 570, first: jan(18), last: day(4, 9))
        XCTAssertEqual(TimetableImport.markSameTimes([a, b]).map(\.notes), [[], []])
        XCTAssertEqual(TimetableImport.markSameTimes([imported(last: day(4, 9)), b]).map { $0.notes.count }, [1, 1])
        func together(_ a: ImportedClass, _ b: ImportedClass) -> Bool { TimetableImport.meetTogether(a, b, calendar: newYork) }
        XCTAssertFalse(together(a, b))
        XCTAssertTrue(together(imported(last: nil), b))
        XCTAssertFalse(together(imported(last: nil, .everyTwoWeeks(anchor: jan(4))), imported(last: nil, .everyTwoWeeks(anchor: jan(11)))))
        XCTAssertTrue(together(imported(last: nil, .everyTwoWeeks(anchor: jan(4))), imported(last: nil, .exactDates([jan(18)]))))
        XCTAssertFalse(together(imported(last: nil), imported("CHEM 110", [2], 590, last: nil)), "right after it")
    }
}
