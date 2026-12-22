import XCTest
@testable import ClassDomain

/// Reading times, days and names out of recognised text.
final class ImportTextTests: XCTestCase {
    // MARK: Times

    private func read(_ text: String, _ style: ClockStyle? = nil) -> [String] {
        ClockText.spans(in: text, joinNeighbours: true)
            .map { $0.resolved(style: style ?? ClockStyle.of([text])) }
            .map { r in
                let end = r.end.map(hm) ?? "?"
                return "\(r.start.map(hm) ?? "?")-\(end)" + (r.guessed ? " guessed" : "")
            }
    }

    private func hm(_ m: Int) -> String { String(format: "%d:%02d", m / 60, m % 60) }

    func testTwelveHourTimes() {
        XCTAssertEqual(read("9:00 AM - 9:50 AM"), ["9:00-9:50"])
        XCTAssertEqual(read("9:00AM–9:50AM"), ["9:00-9:50"])
        XCTAssertEqual(read("1:00 p.m. to 2:15 p.m."), ["13:00-14:15"])
        XCTAssertEqual(read("12:00pm-12:50pm"), ["12:00-12:50"])
        XCTAssertEqual(read("11:30a - 12:45p"), ["11:30-12:45"])
        XCTAssertEqual(read("9am-10am"), ["9:00-10:00"])
    }

    func testOneMeridiemCoversBothEnds() {
        XCTAssertEqual(read("9:00 - 9:50 AM"), ["9:00-9:50"])
        XCTAssertEqual(read("9-10am"), ["9:00-10:00"])
        XCTAssertEqual(read("11-1pm"), ["11:00-13:00"])
        XCTAssertEqual(read("1:00-2:15 PM"), ["13:00-14:15"])
        XCTAssertEqual(read("9:00 AM - 1:00"), ["9:00-13:00"])
    }

    func testTwentyFourHourTimes() {
        XCTAssertEqual(read("14:30 to 16:30"), ["14:30-16:30"])
        XCTAssertEqual(read("09:00-09:50"), ["9:00-9:50"])
        XCTAssertEqual(read("14h30 - 16h30"), ["14:30-16:30"])
        XCTAssertEqual(read("9.00 - 10.30"), ["9:00-10:30"])
        XCTAssertEqual(read("1430-1620"), ["14:30-16:20"])
        XCTAssertEqual(read("930-1045"), ["9:30-10:45"])
    }

    func testNoMeridiemIsReadAsDaytimeAndFlaggedOnlyWhenBothArePossible() {
        XCTAssertEqual(read("9:00-9:50"), ["9:00-9:50"])
        XCTAssertEqual(read("1:00-1:50"), ["13:00-13:50"], "nobody has class at 1 am")
        XCTAssertEqual(read("11:00-1:00"), ["11:00-13:00"])
        XCTAssertEqual(read("7:00-8:15"), ["7:00-8:15 guessed"], "could be the evening")
        XCTAssertEqual(read("9:00-9:50", .twelveHour), ["9:00-9:50 guessed"], "the others say AM or PM, this one doesn't")
    }

    func testMissingEndStaysMissing() {
        XCTAssertEqual(read("9:00 AM"), ["9:00-?"])
        XCTAssertEqual(read("14:30"), ["14:30-?"])
        XCTAssertEqual(read("9:00 AM - "), ["9:00-?"])
    }

    func testStackedStartAndEnd() {
        XCTAssertEqual(read("9:00 AM\n9:50 AM"), ["9:00-9:50"])
        XCTAssertEqual(read("9:00 AM -\n9:50 AM"), ["9:00-9:50"])
    }

    func testMisreadDigits() {
        XCTAssertEqual(read("1O:3O AM - 11:2O AM"), ["10:30-11:20"])
        XCTAssertEqual(read("l0:30 - 11:I5"), ["10:30-11:15"])
        XCTAssertEqual(read("llam - 12:15pm"), ["11:00-12:15"])
        XCTAssertEqual(read("lpm"), ["13:00-?"])
        XCTAssertEqual(read("1Oam"), ["10:00-?"])
        XCTAssertEqual(read("team - 3pm"), ["15:00-?"])
    }

    func testAnUnreadableStartIsNotReplacedByTheEnd() {
        XCTAssertEqual(read("1coo - 12:15pm"), ["?-12:15"])
        XCTAssertEqual(read("BIO 201 - 9:00 AM"), ["9:00-?"])
    }

    func testThingsThatAreNotTimes() {
        for text in ["BIO 201", "2026-2027", "3.00", "Room 9-10", "Sec 2", "12/01 - 04/15", "BIO 201-001", "CRN 40213",
                     "Units: 3.00", "Week 3", "3A"] {
            XCTAssertEqual(read(text), [], text)
        }
        XCTAssertEqual(read("Sec 2 - 9:00 AM"), ["9:00-?"])
    }

    func testAnEndBeforeTheStartIsNotUsed() {
        XCTAssertEqual(read("9:00 AM - 9:00 AM"), ["9:00-?"])
    }

    // MARK: Days

    private func days(_ text: String, codes: Bool = true) -> [Int] { DayText.days(in: text, allowCodes: codes).days }

    func testDayNamesAndAbbreviations() {
        XCTAssertEqual(days("Monday, Wednesday and Friday"), [2, 4, 6])
        XCTAssertEqual(days("Mon, Wed, Fri"), [2, 4, 6])
        XCTAssertEqual(days("Tues/Thurs"), [3, 5])
        XCTAssertEqual(days("Tuesdays & Thursdays"), [3, 5])
        XCTAssertEqual(days("SAT"), [7])
        XCTAssertEqual(days("Sun"), [1])
        XCTAssertEqual(days("MonWedFri"), [2, 4, 6])
    }

    func testDayCodes() {
        XCTAssertEqual(days("MWF"), [2, 4, 6])
        XCTAssertEqual(days("TTh"), [3, 5])
        XCTAssertEqual(days("TuTh"), [3, 5])
        XCTAssertEqual(days("TTH"), [3, 5])
        XCTAssertEqual(days("TR"), [3, 5])
        XCTAssertEqual(days("MoWeFr"), [2, 4, 6])
        XCTAssertEqual(days("MTWRF"), [2, 3, 4, 5, 6])
        XCTAssertEqual(days("MTWTF"), [2, 3, 4, 5, 6])
        XCTAssertEqual(days("M W F"), [2, 4, 6])
        XCTAssertEqual(days("M, W, F"), [2, 4, 6])
        XCTAssertEqual(days("R"), [5])
        XCTAssertEqual(days("MWF", codes: false), [])
    }

    func testDayRanges() {
        XCTAssertEqual(days("Mon-Fri"), [2, 3, 4, 5, 6])
        XCTAssertEqual(days("Monday to Friday"), [2, 3, 4, 5, 6])
        XCTAssertEqual(days("M-F"), [2, 3, 4, 5, 6])
        let pair = DayText.days(in: "Tue-Thu", allowCodes: true)
        XCTAssertEqual(pair.days, [3, 5])
        XCTAssertTrue(pair.unsure, "\"to\" or \"and\"? Only the two we saw, and flagged")
    }

    func testThingsThatAreNotDays() {
        for text in ["TUT", "Money", "Sunset Hall", "Friendly", "SUM", "Lecture", "Wedge", "Statistics", "US", "Room F"] {
            XCTAssertEqual(days(text), [], text)
        }
    }

    func testDayHeadings() {
        XCTAssertEqual(DayText.heading("Monday"), 2)
        XCTAssertEqual(DayText.heading("MON 12"), 2)
        XCTAssertEqual(DayText.heading("Mon, Jan 12"), 2)
        XCTAssertEqual(DayText.heading("Wednesday, January 14, 2027"), 4)
        XCTAssertEqual(DayText.heading("14 Thu"), 5)
        XCTAssertEqual(DayText.heading("Fri 1/16"), 6)
        XCTAssertNil(DayText.heading("Mon 9:00"))
        XCTAssertNil(DayText.heading("Mon Wed"))
        XCTAssertNil(DayText.heading("BIO 201"))
    }

    // MARK: Names

    private func codes(_ text: String) -> [String] { CourseText.codes(in: text).map(\.name) }

    func testCourseCodes() {
        XCTAssertEqual(codes("BIO 201"), ["BIO 201"])
        XCTAssertEqual(codes("BIO201"), ["BIO 201"])
        XCTAssertEqual(codes("BIO-201-001"), ["BIO 201"])
        XCTAssertEqual(codes("CS 61A Lecture"), ["CS 61A"])
        XCTAssertEqual(codes("Bio 101: Cells"), ["Bio 101"])
        XCTAssertEqual(codes("COMP SCI 101"), ["COMP SCI 101"])
        XCTAssertEqual(codes("BIO 201 / CHEM 110"), ["BIO 201", "CHEM 110"])
    }

    func testMisreadCourseCodes() {
        XCTAssertEqual(codes("BI0 201"), ["BIO 201"])
        XCTAssertEqual(codes("BIO 2O1"), ["BIO 201"])
        XCTAssertEqual(codes("CHEM 11O"), ["CHEM 110"])
    }

    func testThingsThatAreNotCourseCodes() {
        for text in ["Room 204", "LEC 001", "Lab 02", "Week 3", "Jan 12", "Fall 2026", "Sec 01", "Mon 12", "Term 1", "CRN 40213",
                     "Units 3", "Bldg 12", "of 12"] {
            XCTAssertEqual(codes(text), [], text)
        }
    }

    func testComponents() {
        XCTAssertEqual(CourseText.component(in: "BIO 201 LAB 02"), "lab")
        XCTAssertEqual(CourseText.component(in: "Laboratory"), "lab")
        XCTAssertEqual(CourseText.component(in: "TUT 01"), "tutorial")
        XCTAssertEqual(CourseText.component(in: "Discussion"), "discussion")
        XCTAssertNil(CourseText.component(in: "LEC 001"))
        XCTAssertNil(CourseText.component(in: "Labour history"))
    }

    func testRooms() {
        XCTAssertEqual(CourseText.room(in: "Room 204"), "Room 204")
        XCTAssertEqual(CourseText.room(in: "Rm. B12"), "Rm. B12")
        XCTAssertEqual(CourseText.room(in: "Science Building 101"), "Science Building 101")
        XCTAssertEqual(CourseText.room(in: "Smith Hall"), "Smith Hall")
        XCTAssertNil(CourseText.room(in: "Organic Chemistry"))
    }

    func testOddWeeks() {
        for text in ["Week A", "every 2 weeks", "Biweekly", "Odd weeks", "every other week", "Alternate weeks", "Fortnightly", "(Wk B)"] {
            XCTAssertTrue(CourseText.isEveryOtherWeek(text), text)
        }
        for text in ["Week 3", "Weekly", "Week at a glance", "BIO 201"] {
            XCTAssertFalse(CourseText.isEveryOtherWeek(text), text)
        }
    }
}
