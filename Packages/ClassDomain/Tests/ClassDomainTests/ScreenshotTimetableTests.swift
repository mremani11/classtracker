import XCTest
@testable import ClassDomain

/// Reading a timetable out of recognised text with positions, as Vision gives it. The layouts copy real
/// kinds of timetables: week grids from calendars and school sites, registration lists, day agendas.
final class ScreenshotTimetableTests: XCTestCase {
    // MARK: Drawing a screenshot

    /// A line of text: 20 pt high, 10 pt per letter, unless given.
    private func line(_ text: String, _ x: Double, _ y: Double, width: Double? = nil, height: Double = 20,
                      confidence: Double = 1) -> RecognizedLine {
        RecognizedLine(text: text, box: TextBox(x: x, y: y, width: width ?? Double(text.count) * 10, height: height),
                       confidence: confidence)
    }

    /// A line centred on `x`.
    private func centred(_ text: String, _ x: Double, _ y: Double) -> RecognizedLine {
        line(text, x - Double(text.count) * 5, y)
    }

    /// Several lines under each other (26 pt apart), from the left edge.
    private func cell(_ texts: [String], _ x: Double, _ y: Double) -> [RecognizedLine] {
        texts.enumerated().map { line($1, x, y + Double($0) * 26) }
    }

    /// Rows of cells in columns at 20, 300, 500, 650 and 800.
    private func table(_ rows: [(y: Double, cells: [String])]) -> [RecognizedLine] {
        let columns: [Double] = [20, 300, 500, 650, 800]
        return rows.flatMap { row in zip(columns, row.cells).map { line($1, $0, row.y) } }
    }

    private func header(_ days: [String], from x: Double = 100, step: Double = 200, y: Double = 100) -> [RecognizedLine] {
        days.enumerated().map { line($1, x + Double($0) * step, y) }
    }

    private func read(_ lines: [RecognizedLine]) -> TimetableImportResult { ScreenshotTimetable.read(lines) }

    /// "BIO 201 Mon Wed 9:00-9:50" per class, to compare in one go.
    private func summary(_ r: TimetableImportResult) -> [String] {
        let names = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
        func hm(_ m: Int?) -> String { m.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "?" }
        return r.classes.map { c in
            let days = DayText.mondayFirst(c.weekdays).map { names[$0]! }.joined(separator: " ")
            return "\(c.name) \(days.isEmpty ? "?" : days) \(hm(c.startMinute))-\(hm(c.endMinute))"
        }
    }

    // MARK: Week grids

    func testGridWithTimesOnTheClasses() {
        let r = read(header(["Mon", "Tue", "Wed", "Thu", "Fri"])
            + cell(["BIO 201", "9:00 - 9:50 AM", "SCI 101"], 100, 200) + cell(["BIO 201", "9:00 - 9:50 AM", "SCI 101"], 500, 200)
            + cell(["CHEM 110", "11:00 AM - 12:15 PM", "HALL 2"], 300, 330) + cell(["CHEM 110", "11:00 AM - 12:15 PM"], 700, 330)
            + cell(["STAT 230", "2:00 - 2:50 PM"], 900, 600))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-9:50", "CHEM 110 Tue Thu 11:00-12:15", "STAT 230 Fri 14:00-14:50"])
        XCTAssertEqual(r.classes[0].room, "SCI 101")
        XCTAssertTrue(r.classes.allSatisfy { $0.missing.isEmpty && $0.recurrence == .weekly })
        XCTAssertEqual(r.classes[1].notes, [])
        XCTAssertEqual(r.unplaced, [])
    }

    func testStatusBarTitleAndButtonsAreIgnored() {
        let r = read([line("9:41", 40, 10), line("Fall 2026 Timetable", 300, 40), line("Print", 900, 40)]
            + header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "14:30 - 16:20"], 100, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 14:30-16:20"])
    }

    func testGridWithPeriodRows() {
        // A table: the row says when, the cell only what. Labels and cells centred in their row.
        let r = read(header(["Monday", "Tuesday", "Wednesday"], from: 200)
            + [line("8:30 - 9:20", 20, 200), line("9:30 - 10:20", 20, 300), line("1:00 - 1:50", 20, 400)]
            + cell(["BIO 201"], 200, 200) + cell(["CHEM 110"], 400, 300) + cell(["BIO 201"], 600, 200)
            + cell(["ECON 101"], 600, 400))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 8:30-9:20", "CHEM 110 Tue 9:30-10:20", "ECON 101 Wed 13:00-13:50"])
    }

    func testGridWithHourLinesOnlyFlagsTheTimeAndAsksForTheEnd() {
        let hours = ["9 AM", "10 AM", "11 AM", "12 PM", "1 PM"].enumerated().map { line($1, 10, 200 + Double($0) * 100) }
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + hours
            + cell(["BIO 201"], 200, 220) + cell(["CHEM 110"], 400, 520) + cell(["ECON 101"], 600, 370))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-?", "CHEM 110 Tue 12:00-?", "ECON 101 Wed 10:30-?"])
        for c in r.classes {
            XCTAssertTrue(c.notes.contains(.timeFromPosition), c.name)
            XCTAssertEqual(c.missing, [.end], c.name)
        }
    }

    func testBareHoursGoOnAfterNoon() {
        let hours = ["8", "9", "10", "11", "12", "1", "2"].enumerated().map { line($1, 10, 200 + Double($0) * 100) }
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + hours + cell(["ECON 101"], 200, 720))
        XCTAssertEqual(summary(r), ["ECON 101 Mon 13:00-?"])
    }

    func testClassOverSeveralPeriodRowsIsJoinedAndFlagged() {
        let r = read(header(["Mon", "Tue", "Wed"], from: 200)
            + [line("9:00 - 9:50", 20, 200), line("10:00 - 10:50", 20, 300), line("11:00 - 11:50", 20, 400)]
            + cell(["ART 110"], 200, 200) + cell(["ART 110"], 200, 300) + cell(["BIO 201"], 400, 400))
        XCTAssertEqual(summary(r), ["ART 110 Mon 9:00-10:50", "BIO 201 Tue 11:00-11:50"])
        XCTAssertTrue(r.classes[0].notes.contains(.joinedRows))
        XCTAssertFalse(r.classes[1].notes.contains(.joinedRows))
    }

    func testMergedHeaderAndMergedCells() {
        // Text recognition often returns one line for a whole row.
        let r = read([line("Mon Tue Wed", 100, 100, width: 430), line("BIO 201 CHEM 110", 100, 200, width: 280),
                      line("9:00-9:50 11:00-11:50", 100, 226, width: 290)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Tue 11:00-11:50"])
    }

    func testWordPositionsSplitMergedTitles() {
        let header = header(["Mon", "Tue", "Wed"])
        func word(_ t: String, _ x: Double, _ y: Double) -> RecognizedWord {
            RecognizedWord(text: t, box: TextBox(x: x, y: y, width: Double(t.count) * 10, height: 20))
        }
        let merged = RecognizedLine(text: "Organic Chemistry Physics", box: TextBox(x: 100, y: 200, width: 270, height: 20),
                                    words: [word("Organic", 100, 200), word("Chemistry", 173, 200), word("Physics", 300, 200)])
        let r = read(header + [merged, line("9:00-9:50", 100, 226), line("9:00-9:50", 300, 226)])
        XCTAssertEqual(summary(r), ["Organic Chemistry Mon 9:00-9:50", "Physics Tue 9:00-9:50"])
    }

    func testMergedWordsAndMisreadLetters() {
        let r = read(header(["MON", "TUE", "WED"]) + cell(["BIO201", "9:00AM-9:50AM"], 100, 200)
            + cell(["BI0 201", "9:0OAM-9:5OAM"], 500, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-9:50"])
    }

    func testTwoClassesInOneSlotSideBySide() {
        let r = read(header(["Mon", "Tue", "Wed"], step: 260) + cell(["BIO 201", "9:00-9:50"], 100, 200)
            + cell(["CHEM 110", "9:00-9:50"], 210, 200) + cell(["ECON 101", "9:00-9:50"], 360, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 9:00-9:50", "ECON 101 Tue 9:00-9:50"])
        XCTAssertEqual(r.classes[0].notes, [.sameTime("CHEM 110")])
        XCTAssertEqual(r.classes[1].notes, [.sameTime("BIO 201")])
        XCTAssertEqual(r.classes[2].notes, [])
    }

    func testTwoClassesInOneCell() {
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + [line("9:00-9:50", 20, 213), line("10:00-10:50", 20, 330)]
            + cell(["BIO 201", "CHEM 110"], 200, 200) + cell(["CHEM 110"], 400, 330))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 9:00-9:50", "CHEM 110 Tue 10:00-10:50"])
        XCTAssertTrue(r.classes[0].notes.contains(.sameTime("CHEM 110")))
    }

    func testBackToBackClassesWithoutAGap() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00-9:50", "SCI 101", "CHEM 110", "10:00-10:50", "SCI 120"], 100, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 10:00-10:50"])
        XCTAssertEqual(r.classes.map(\.room), ["SCI 101", "SCI 120"])
    }

    func testTimeAboveTheName() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["9:00-9:50", "BIO 201", "10:00-10:50", "CHEM 110"], 100, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 10:00-10:50"])
    }

    func testOtherWeekdayOrders() {
        XCTAssertEqual(summary(read(header(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], step: 150)
            + cell(["BIO 201", "9:00-9:50"], 250, 200) + cell(["ART 110", "10:00-11:50"], 1000, 200))),
            ["BIO 201 Mon 9:00-9:50", "ART 110 Sat 10:00-11:50"])
        XCTAssertEqual(summary(read(header(["Wed", "Thu", "Fri", "Mon", "Tue"]) + cell(["BIO 201", "9:00-9:50"], 700, 200))),
                       ["BIO 201 Mon 9:00-9:50"])
    }

    func testDatesInTheHeader() {
        let r = read(["MON 12", "TUE 13", "WED 14", "THU 15"].enumerated().map { centred($1, 150 + Double($0) * 200, 100) }
            + [centred("BIO 201", 550, 200), centred("9:00-9:50", 550, 226)])
        XCTAssertEqual(summary(r), ["BIO 201 Wed 9:00-9:50"])
    }

    func testSingleLetterHeader() {
        let r = read(header(["M", "T", "W", "T", "F"]) + cell(["BIO 201", "9:00-9:50"], 700, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Thu 9:00-9:50"])
    }

    func testMultiLineTitles() {
        let r = read(header(["Mon", "Tue", "Wed"], step: 180)
            + cell(["Introduction to", "Organic", "Chemistry", "9:00 - 9:50", "Room 204", "Dr. Vega"], 100, 200)
            + cell(["World History", "11:00 - 11:50", "Dr. Vega"], 280, 200))
        XCTAssertEqual(summary(r), ["Introduction to Organic Chemistry Mon 9:00-9:50", "World History Tue 11:00-11:50"])
        XCTAssertEqual(r.classes[0].notes, [])
        XCTAssertEqual(r.classes[0].room, "Room 204")
        XCTAssertEqual(r.classes[1].notes, [])
    }

    func testASecondLineThatMayBelongToTheNameIsFlagged() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["Maths", "Ana", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(summary(r), ["Maths Mon 9:00-9:50"])
        XCTAssertEqual(r.classes[0].notes, [.checkName])
    }

    func testNarrowPhoneColumns() {
        // Codes and times broken over two lines.
        let r = read(header(["Mon", "Tue", "Wed", "Thu", "Fri"], step: 90)
            + cell(["BIO", "201", "9:00 -", "9:50"], 100, 200) + cell(["CHEM", "110", "11:00", "–12:15"], 190, 330)
            + cell(["BIO", "201", "9:00 -", "9:50"], 280, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-9:50", "CHEM 110 Tue 11:00-12:15"])
    }

    func testHalfHourStartsBetweenTheHourLines() {
        // As in calendar apps: text at the top of a block, a missing hour label, a block over several hours.
        let hours = ["09:00", "10:00", "11:00", "14:00", "15:00"]
        let at: [Double] = [200, 324, 448, 820, 944]
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + zip(hours, at).map { line($0, 20, $1) }
            + cell(["BIO 201", "Lab"], 200, 903) + cell(["CHEM 110", "Hall 2"], 400, 655) + cell(["ECON 101"], 600, 221))
        XCTAssertEqual(summary(r), ["BIO 201 lab Mon 14:30-?", "CHEM 110 Tue 12:30-?", "ECON 101 Wed 9:00-?"])
    }

    func testTallCellsInAHalfHourTable() {
        let hours = ["9:00", "9:30", "10:00", "10:30", "11:00", "11:30"].enumerated().map { line($1, 20, 200 + Double($0) * 68) }
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + hours
            + cell(["BIO 201", "Lecture", "SCI 101"], 200, 208)
            + cell(["BIO 201", "Lecture", "SCI 101"], 600, 208))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-?"])
        XCTAssertEqual(r.classes[0].room, "SCI 101")
    }

    func testRoomsInBrackets() {
        let r = read(cell(["Monday", "08:30 - 10:10 Calculus 1 (Aula 3)", "10:30 - 12:10 Linear Algebra (Room 2.14)", "Tuesday",
                           "13:30 - 15:10 Physics Lab (Lab 4)"], 20, 100))
        XCTAssertEqual(summary(r), ["Calculus 1 Mon 8:30-10:10", "Linear Algebra Mon 10:30-12:10", "Physics Lab Tue 13:30-15:10"])
        XCTAssertEqual(r.classes[1].room, "Room 2.14")
        XCTAssertEqual(r.classes[2].missing, [.howOften])
    }

    func testAnHourAndItsCellReadAsOneLine() {
        // Apple's recogniser joined "10:15 - 10:35" with the cell next to it.
        let r = read(header(["Monday", "Tuesday", "Wednesday"], from: 296, step: 286)
            + [line("8:30 - 9:20", 11, 159), line("9:25 - 10:15", 11, 220), line("10:15 - 10:35 Break", 11, 284, width: 305),
               line("10:35 - 11:25 Biology", 11, 365, width: 330)] + cell(["Maths"], 226, 159) + cell(["History"], 514, 365))
        XCTAssertEqual(summary(r), ["Maths Mon 8:30-9:20", "Biology Mon 10:35-11:25", "History Tue 10:35-11:25"])
    }

    func testAPlaceUnderAWrappedTitle() {
        let r = read(header(["Mon", "Tue", "Wed"], step: 90) + cell(["World", "History", "Main 12", "9:00-9:50"], 100, 200))
        XCTAssertEqual(summary(r), ["World History Mon 9:00-9:50"])
        XCTAssertEqual(r.classes[0].room, "Main 12")
    }

    func testTableBordersReadAsBars() {
        let r = read(table([(100, ["CHEM 110 - General Chemistry"]), (140, ["LEC 002", "TuTh", "11:00AM - 12:15PM", "", "Hall 2 | Tom Reed | 01/04/2027"])])
            .filter { !$0.text.isEmpty })
        XCTAssertEqual(summary(r), ["CHEM 110 Tue Thu 11:00-12:15"])
        XCTAssertEqual(r.classes[0].room, "Hall 2")
    }

    func testLabsAreAskedAbout() {
        let r = read(header(["Mon", "Tue", "Wed", "Thu"]) + cell(["BIO 201 LAB 02", "14:30 - 16:30"], 700, 200)
            + cell(["BIO 201", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "BIO 201 lab Thu 14:30-16:30"])
        XCTAssertEqual(r.classes[0].recurrence, .weekly)
        XCTAssertNil(r.classes[1].recurrence)
        XCTAssertEqual(r.classes[1].missing, [.howOften])
    }

    func testOddWeeksAreAskedAbout() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["CHEM 110", "9:00 - 9:50", "Week A"], 100, 200))
        XCTAssertEqual(summary(r), ["CHEM 110 Mon 9:00-9:50"])
        XCTAssertNil(r.classes[0].recurrence)
        XCTAssertTrue(r.classes[0].notes.contains(.everyOtherWeek))
    }

    func testLunchIsNotAClass() {
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + [line("9:00-9:50", 20, 200), line("12:00-12:50", 20, 300)]
            + cell(["Maths"], 200, 200) + cell(["Lunch"], 200, 300) + cell(["Lunch"], 400, 300))
        XCTAssertEqual(summary(r), ["Maths Mon 9:00-9:50"])
    }

    func testAClassListUnderTheGridAddsNothing() {
        let r = read(header(["Mon", "Tue", "Wed"], from: 200) + [line("9:00-9:50", 20, 200), line("10:00-10:50", 20, 300)]
            + cell(["BIO 201"], 200, 200) + cell(["BIO 201 Introduction to Biology", "PHYS 150 Mechanics"], 200, 700))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(r.unplaced, ["PHYS 150"])
    }

    func testHardToReadTextIsFlagged() {
        let r = read(header(["Mon", "Tue", "Wed"]) + [line("BIO 201", 100, 200, confidence: 0.3), line("9:00-9:50", 100, 226)])
        XCTAssertEqual(r.classes[0].notes, [.hardToRead])
    }

    func testOneTimeWithoutMeridiemAmongOthersIsFlagged() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 AM - 9:50 AM"], 100, 200) + cell(["ECON 101", "8:00 - 9:15"], 300, 200))
        XCTAssertEqual(r.classes.map(\.notes), [[], [.amOrPm]])
    }

    func testDaysDownTheSide() {
        let r = read([line("9:00", 200, 100), line("10:00", 400, 100), line("11:00", 600, 100)]
            + [line("Monday", 10, 200), line("Tuesday", 10, 300), line("Wednesday", 10, 400)]
            + cell(["BIO 201"], 200, 200) + cell(["CHEM 110"], 600, 300) + cell(["BIO 201"], 200, 400))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-?", "CHEM 110 Tue 11:00-?"])
        XCTAssertTrue(r.classes[0].notes.contains(.timeFromPosition))
    }

    // MARK: Lists

    func testOneLinePerClass() {
        let r = read([line("BIO 201 MWF 9:00 AM - 9:50 AM SCI 101", 20, 100), line("CHEM 110 TTh 11:00 AM - 12:15 PM", 20, 140),
                      line("ECON 101 M 1:00 PM - 1:50 PM", 20, 180)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50", "ECON 101 Mon 13:00-13:50", "CHEM 110 Tue Thu 11:00-12:15"])
        XCTAssertEqual(r.classes[0].room, "SCI 101")
    }

    func testRegistrationTable() {
        // Columns: section, days, start, end, room; the course above its rows.
        let r = read(table([
            (60, ["Course", "Days", "Start", "End", "Room"]),
            (100, ["BIO 201 - Introduction to Biology"]),
            (140, ["LEC 001", "MoWeFr", "9:00AM", "9:50AM", "SCI 101"]),
            (180, ["LAB 004", "Th", "2:30PM", "4:30PM", "SCI 220"]),
            (240, ["CHEM 110 - General Chemistry"]),
            (280, ["LEC 002", "TuTh", "11:00AM", "12:15PM"]),
        ]))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50", "CHEM 110 Tue Thu 11:00-12:15", "BIO 201 lab Thu 14:30-16:30"])
        XCTAssertEqual(r.classes.map(\.room), ["SCI 101", nil, "SCI 220"])
    }

    func testCards() {
        let r = read(cell(["BIO 201", "Introduction to Biology", "Mon, Wed, Fri", "9:00 AM - 9:50 AM", "Science Hall 101"], 20, 100)
            + cell(["CHEM 110", "General Chemistry", "Tue, Thu", "11:00 AM - 12:15 PM", "Science Hall 120"], 20, 260))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50", "CHEM 110 Tue Thu 11:00-12:15"])
        XCTAssertEqual(r.classes.map(\.room), ["Science Hall 101", "Science Hall 120"])
    }

    func testCardsWithoutCodes() {
        let r = read(cell(["Organic Chemistry", "MWF 9:00 AM - 9:50 AM", "Room 12"], 20, 100)
            + cell(["World History", "TTh 11:00 AM - 12:15 PM", "Room 9"], 20, 200))
        XCTAssertEqual(summary(r), ["Organic Chemistry Mon Wed Fri 9:00-9:50", "World History Tue Thu 11:00-12:15"])
    }

    func testDifferentTimesOnDifferentDays() {
        let r = read([line("BIO 201", 20, 100), line("Mon 9:00 - 9:50, Thu 14:30 - 15:20", 20, 130)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "BIO 201 Thu 14:30-15:20"])
    }

    func testAgendaByDay() {
        let r = read([line("Monday", 20, 100), line("9:00 - 9:50 BIO 201", 20, 140), line("11:00 - 11:50 CHEM 110", 20, 180),
                      line("Tuesday, January 12", 20, 240), line("13:00 - 13:50 ECON 101", 20, 280),
                      line("Wednesday", 20, 340), line("9:00 - 9:50 BIO 201", 20, 380)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-9:50", "CHEM 110 Mon 11:00-11:50", "ECON 101 Tue 13:00-13:50"])
        XCTAssertTrue(r.classes.allSatisfy(\.notes.isEmpty))
    }

    func testAgendaWithTheTimeAboveTheName() {
        let r = read(cell(["Monday", "9:00 - 9:50", "BIO 201", "Room 12", "11:00 - 11:50", "CHEM 110", "Tuesday", "13:00 - 13:50", "ECON 101"], 20, 100))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-11:50", "ECON 101 Tue 13:00-13:50"])
        XCTAssertEqual(r.classes[0].room, "Room 12")
    }

    func testCalendarAgendaWithTheEndUnderTheStart() {
        // The iPhone calendar's list: name left, start and end stacked on the right.
        let r = read([line("Monday Jan 12", 20, 100),
                      line("BIO 201", 20, 140), line("9:00 AM", 600, 140), line("Room 12", 20, 166), line("9:50 AM", 600, 166),
                      line("CHEM 110", 20, 220), line("11:00 AM", 600, 220), line("12:15 PM", 600, 246)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-12:15"])
    }

    func testCalendarAgendaWithTimesBetweenTheLines() {
        // The same list, but the times don't line up with the names.
        func item(_ name: String, _ place: String, _ start: String, _ end: String, _ y: Double) -> [RecognizedLine] {
            [line(name, 20, y + 20), line(place, 20, y + 62), line(start, 800, y), line(end, 800, y + 43)]
        }
        var lines = [line("Monday — Jan 11", 20, 30), line("Tuesday — Jan 12", 20, 350), line("Wednesday — Jan 13", 20, 540)]
        lines += item("BIO 201", "SCI 101", "9:00 AM", "9:50 AM", 90)
        lines += item("ECON 101", "Main 4", "1:00 PM", "1:50 PM", 220)
        lines += item("CHEM 110", "SCI 120", "11:00 AM", "12:15 PM", 410)
        lines += item("BIO 201", "SCI 101", "9:00 AM", "9:50 AM", 600)
        let r = read(lines)
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-9:50", "ECON 101 Mon 13:00-13:50", "CHEM 110 Tue 11:00-12:15"])
        XCTAssertEqual(r.classes.map(\.room), ["SCI 101", "Main 4", "SCI 120"])
        XCTAssertTrue(r.classes.allSatisfy { $0.missing.isEmpty && $0.notes.isEmpty })
    }

    func testAMissingDayIsFlaggedNotGuessed() {
        let r = read([line("BIO 201 MWF 9:00 AM - 9:50 AM", 20, 100), line("CHEM 110 11:00 AM - 12:15 PM", 20, 140)])
        XCTAssertEqual(summary(r).last, "CHEM 110 ? 11:00-12:15")
        XCTAssertEqual(r.classes.last?.missing, [.day])
    }

    func testAMissingTimeIsFlaggedNotGuessed() {
        let r = read([line("BIO 201 Mon Wed 9:00 AM - 9:50 AM", 20, 100), line("CHEM 110 Tue Thu", 20, 140), line("ECON 101 Fri 1:00 PM", 20, 180)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed 9:00-9:50", "CHEM 110 Tue Thu ?-?", "ECON 101 Fri 13:00-?"])
        XCTAssertEqual(r.classes[1].missing, [.start, .end])
        XCTAssertEqual(r.classes[2].missing, [.end])
    }

    func testCoursesWithoutADayOrTimeAreMentioned() {
        let r = read([line("BIO 201 MWF 9:00 AM - 9:50 AM", 20, 100), line("PHYS 150 Online TBA", 20, 160)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50"])
        XCTAssertEqual(r.unplaced, ["PHYS 150"])
    }

    func testNotesTypedByHand() {
        let r = read(cell(["My classes", "BIO 201 MWF 9-9:50am", "STAT 230 MWF 2-2:50pm", "Bio lab R 2:30-4:30 every other week"], 20, 100))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50", "STAT 230 Mon Wed Fri 14:00-14:50", "Bio lab Thu 14:30-16:30"])
        XCTAssertEqual(r.classes[2].missing, [.howOften])
        XCTAssertTrue(r.classes[2].notes.contains(.everyOtherWeek))
    }

    func testATitleAboveARoomThatLooksLikeACode() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["World History", "9:00-9:50", "Main 12"], 100, 200) + cell(["PE", "9:00-9:50"], 300, 200))
        XCTAssertEqual(summary(r), ["World History Mon 9:00-9:50", "PE Tue 9:00-9:50"])
    }

    func testNothingToFind() {
        XCTAssertEqual(read([]), TimetableImportResult())
        XCTAssertEqual(read([line("Hello there", 20, 100), line("9:41", 20, 10), line("See you at 5:00 PM", 20, 140)]).classes, [])
    }
}
