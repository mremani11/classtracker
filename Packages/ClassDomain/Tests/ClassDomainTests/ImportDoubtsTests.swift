import XCTest
@testable import ClassDomain

/// What the check after an import asks about, and the reason it gives.
final class ImportDoubtsTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ m: Int, _ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: m, day: d) }

    private func doubt(_ seen: [CalendarDay], notes: [ImportNote] = [], looked: ClosedRange<CalendarDay>?, today: CalendarDay? = nil) -> HowOftenDoubt {
        var lab = ImportedClass(name: "CHEM 110 Lab", weekdays: [5], startMinute: 870, endMinute: 990, recurrence: nil, notes: notes)
        lab.seenDays = seen
        return TimetableImport.howOftenDoubt(lab, lookedAt: looked, today: today ?? day(1, 4), calendar: calendar)
    }

    func testTwiceThisMonthWhenTheWholeMonthWasLookedAt() {
        // Thursdays in January 2027: 7, 14, 21, 28.
        XCTAssertEqual(doubt([day(1, 21), day(1, 7)], looked: day(1, 4)...day(1, 31)), .thisMonth(times: 2), "no Thursday before the 4th")
        XCTAssertEqual(doubt([day(1, 7), day(1, 21)], looked: day(1, 1)...day(2, 28)), .thisMonth(times: 2))
    }

    func testTheDaysWhenTheMonthIsNotTheWholeTruth() {
        XCTAssertEqual(doubt([day(1, 7), day(1, 21)], looked: day(1, 4)...day(1, 27)), .seen([day(1, 7), day(1, 21)]), "the 28th wasn't looked at")
        XCTAssertEqual(doubt([day(1, 21), day(2, 4)], looked: day(1, 4)...day(2, 28)), .seen([day(1, 21), day(2, 4)]))
        XCTAssertEqual(doubt([day(2, 4), day(2, 18)], looked: day(1, 4)...day(2, 28)), .seen([day(2, 4), day(2, 18)]), "that isn't this month")
        XCTAssertEqual(doubt([day(1, 14), day(1, 28)], looked: day(1, 11)...day(2, 7), today: day(1, 11)), .seen([day(1, 14), day(1, 28)]), "the 7th wasn't looked at")
        XCTAssertEqual(doubt([day(1, 7)], looked: day(1, 4)...day(1, 31)), .seen([day(1, 7)]))
    }

    func testAPictureAndWhatItSays() {
        XCTAssertEqual(doubt([], looked: nil), .notSaid)
        XCTAssertEqual(doubt([], notes: [.everyOtherWeek], looked: nil), .saysEveryOther)
        XCTAssertEqual(doubt([], notes: [.someWeeks], looked: nil), .saysSomeWeeks)
    }

    func testWhichNotesAreChecked() {
        let checked: [ImportNote] = [.amOrPm, .timeFromPosition, .hardToRead, .checkName, .checkDays, .tookAsRoom("KRB 101"), .joinedRows, .ownDates,
                                     .irregular, .onlyChosenDates, .movedOnce, .seriesNotSeen, .otherNames]
        XCTAssertEqual(checked.filter { !$0.needsCheck }, [])
        // Each of these has a question of its own.
        let others: [ImportNote] = [.sameTime("ECON 101"), .everyOtherWeek, .someWeeks, .seenOnce, .twoWeeksApart, .stopsAfter(day(1, 18)),
                                    .maybeNotAClass, .cancelled, .notAClass]
        XCTAssertEqual(others.filter(\.needsCheck), [])
    }
}
