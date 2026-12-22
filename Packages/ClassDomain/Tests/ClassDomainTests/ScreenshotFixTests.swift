import XCTest
@testable import ClassDomain

/// Timetables the parser once read wrong without saying so (review of stage 7), and their relatives.
/// What isn't sure must come out empty (`missing`), flagged (`notes`) or left out with a reason.
final class ScreenshotFixTests: XCTestCase {
    // MARK: Drawing a screenshot

    private func line(_ text: String, _ x: Double, _ y: Double, width: Double? = nil) -> RecognizedLine {
        RecognizedLine(text: text, box: TextBox(x: x, y: y, width: width ?? Double(text.count) * 10, height: 20))
    }

    private func centred(_ text: String, _ x: Double, _ y: Double) -> RecognizedLine { line(text, x - Double(text.count) * 5, y) }

    private func cell(_ texts: [String], _ x: Double, _ y: Double) -> [RecognizedLine] {
        texts.enumerated().map { line($1, x, y + Double($0) * 26) }
    }

    private func centredCell(_ texts: [String], _ x: Double, _ y: Double) -> [RecognizedLine] {
        texts.enumerated().map { centred($1, x, y + Double($0) * 26) }
    }

    /// Day headings at `from`, 200 apart; "" leaves one out, as when it wasn't recognised.
    private func header(_ days: [String], from x: Double = 100, step: Double = 200, y: Double = 100) -> [RecognizedLine] {
        days.enumerated().filter { !$1.isEmpty }.map { line($1, x + Double($0) * step, y) }
    }

    private func read(_ lines: [RecognizedLine]) -> TimetableImportResult { ScreenshotTimetable.read(lines) }

    private func text(_ c: ImportedClass) -> String {
        let names = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
        func hm(_ m: Int?) -> String { m.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "?" }
        let days = DayText.mondayFirst(c.weekdays).map { names[$0]! }.joined(separator: " ")
        return "\(c.name) \(days.isEmpty ? "?" : days) \(hm(c.startMinute))-\(hm(c.endMinute))"
    }

    private func summary(_ r: TimetableImportResult) -> [String] { r.classes.map(text) }
    private func found(_ r: TimetableImportResult, _ name: String) -> [ImportedClass] { r.classes.filter { $0.name == name } }

    // MARK: 5. A day heading that wasn't recognised

    private let week = ["Mon", "Tue", "Wed", "Thu", "Fri"]

    /// One class a day, with its time on it.
    private func oneADay(centred isCentred: Bool, from x: Double = 100) -> [RecognizedLine] {
        ["BIO 201", "CHEM 110", "ECON 101", "STAT 230", "HIST 140"].enumerated().flatMap { i, name in
            isCentred ? centredCell([name, "9:00 - 9:50"], x + 15 + Double(i) * 200, 200) : cell([name, "9:00 - 9:50"], x + Double(i) * 200, 200)
        }
    }

    func testAMissedHeadingLeavesTheDayEmpty() {
        for isCentred in [false, true] {
            for missing in week.indices {
                let days = week.enumerated().map { $0 == missing ? "" : $1 }
                let r = read(header(days) + oneADay(centred: isCentred))
                XCTAssertEqual(r.classes.count, 5, "\(week[missing]) \(summary(r))")
                for (i, name) in ["BIO 201", "CHEM 110", "ECON 101", "STAT 230", "HIST 140"].enumerated() {
                    let c = found(r, name).first
                    XCTAssertEqual(c?.weekdays, i == missing ? [] : [i + 2], "\(week[missing]) missing: \(name)")
                    XCTAssertEqual(c?.missing, i == missing ? [.day] : [], "\(week[missing]) missing: \(name)")
                }
            }
        }
    }

    func testAMissedHeadingBesideHours() {
        // Without the time on the class; the hours are left of everything.
        let hours = [line("9:00 - 9:50", 20, 200), line("10:00 - 10:50", 20, 300)]
        for (missing, name) in [(0, "BIO 201"), (2, "ECON 101"), (4, "HIST 140")] {
            let days = week.enumerated().map { $0 == missing ? "" : $1 }
            let r = read(header(days, from: 200) + hours + cell(["BIO 201"], 200, 200) + cell(["CHEM 110"], 400, 300)
                + cell(["ECON 101"], 600, 200) + cell(["STAT 230"], 800, 300) + cell(["HIST 140"], 1000, 200))
            XCTAssertEqual(r.classes.count, 5, "\(summary(r))")
            XCTAssertEqual(r.classes.filter { $0.weekdays.isEmpty }.map(\.name), [name])
            XCTAssertEqual(found(r, name).first?.startMinute, 540)
        }
    }

    func testTheSameClassOnAMissedDayStaysAQuestion() {
        // Mon, Wed and Fri, but "Wed" wasn't recognised: never quietly a Monday and Friday class.
        let r = read(header(["Mon", "Tue", "", "Thu", "Fri"]) + [100.0, 500, 900].flatMap { cell(["BIO 201", "9:00 - 9:50"], $0, 200) })
        XCTAssertEqual(summary(r), ["BIO 201 Mon Fri 9:00-9:50", "BIO 201 ? 9:00-9:50"])
    }

    func testMissedHeadingsWithNoNeighboursToMeasureBy() {
        // Tue and Thu both missed: Mon, Wed, Fri are evenly spread, but the classes between them aren't theirs.
        let r = read(header(["Mon", "", "Wed", "", "Fri"]) + oneADay(centred: false))
        XCTAssertEqual(r.classes.map(\.weekdays), [[2], [4], [6], [], []], "\(summary(r))")
    }

    func testATimetableWithoutSomeDaysIsStillSure() {
        // Only Mon, Wed and Fri are shown, or Wednesday is left out: evenly spread, everything under its heading.
        let mwf = read(header(["Mon", "Wed", "Fri"]) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + cell(["CHEM 110", "9:00 - 9:50"], 300, 200))
        XCTAssertEqual(summary(mwf), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Wed 9:00-9:50"])
        let gap = read(header(["Mon", "Tue", "Thu", "Fri"]) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + cell(["CHEM 110", "9:00 - 9:50"], 500, 200))
        XCTAssertEqual(summary(gap), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Thu 9:00-9:50"])
    }

    func testTextLeftOfTheFirstDayIsListed() {
        let r = read(header(week, from: 300) + [line("9:00 - 9:50", 20, 200), line("10:00 - 10:50", 20, 260)] + cell(["BIO 201"], 300, 200)
            + [line("PHYS 150", 20, 400)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(r.unplaced, ["PHYS 150"])
    }

    func testAMissedLetterHeading() {
        let r = read(header(["M", "T", "", "T", "F"]) + cell(["BIO 201", "9:00 - 9:50"], 500, 200) + cell(["CHEM 110", "9:00 - 9:50"], 700, 200))
        XCTAssertEqual(summary(r), ["CHEM 110 Thu 9:00-9:50", "BIO 201 ? 9:00-9:50"])
    }

    func testAMissedDayDownTheSide() {
        for missing in 0..<4 {
            let days = ["Monday", "Tuesday", "Wednesday", "Thursday"].enumerated().filter { $0.offset != missing }.map { line($1, 10, 200 + Double($0) * 100) }
            let r = read([line("9:00", 200, 100), line("10:00", 400, 100), line("11:00", 600, 100)] + days
                + cell(["BIO 201"], 200, 200) + cell(["CHEM 110"], 400, 300) + cell(["ECON 101"], 600, 400) + cell(["STAT 230"], 200, 500))
            XCTAssertEqual(r.classes.count, 4, "\(summary(r))")
            XCTAssertEqual(r.classes.filter { $0.weekdays.isEmpty }.map(\.name), [["BIO 201", "CHEM 110", "ECON 101", "STAT 230"][missing]])
        }
    }

    func testOnlyTwoHeadingsRecognised() {
        let r = read(header(["Mon", "", "", "", "Fri"]) + oneADay(centred: false))
        XCTAssertEqual(found(r, "BIO 201").first?.weekdays, [2], "\(summary(r))")
        XCTAssertEqual(found(r, "HIST 140").first?.weekdays, [6])
        for name in ["CHEM 110", "ECON 101", "STAT 230"] { XCTAssertEqual(found(r, name).first?.weekdays, [], name) }
    }

    func testOneHeadingRecognisedIsNotEveryonesDay() {
        let r = read(header(["Mon", "", "", "", ""]) + oneADay(centred: false))
        for c in r.classes where c.name != "BIO 201" { XCTAssertEqual(c.weekdays, [], text(c)) }
    }

    // MARK: 6. A section or block letter isn't a weekday

    func testSectionLettersAreNotDays() {
        XCTAssertEqual(summary(read([line("CHEM 110 Sec R 11:00 AM - 12:15 PM", 20, 100)])), ["CHEM 110 ? 11:00-12:15"])
        XCTAssertEqual(summary(read(cell(["Monday", "BIO 201 Section F 9:00 - 9:50"], 20, 100))), ["BIO 201 Mon 9:00-9:50"])
        let block = read([line("Maths Block F 9:00 - 9:50", 20, 100), line("History Block A MWF 10:00 - 10:50", 20, 140)])
        XCTAssertEqual(block.classes.map(\.weekdays), [[2, 4, 6], []])
        for label in ["Sec", "Sec.", "SECTION", "Block", "Group", "Grp", "Period", "Room", "Rm", "Set", "Stream", "Section:"] {
            for letter in ["M", "T", "W", "R", "F", "S"] {
                let r = read([line("CHEM 110 \(label) \(letter) 11:00 AM - 12:15 PM", 20, 100)])
                XCTAssertEqual(r.classes.map(\.weekdays), [[]], "\(label) \(letter)")
                let days = read([line("CHEM 110 \(label) \(letter) TTh 11:00 AM - 12:15 PM", 20, 100)])
                XCTAssertEqual(days.classes.map(\.weekdays), [[3, 5]], "\(label) \(letter) TTh")
            }
        }
    }

    func testAHeadingWinsOverASingleLetter() {
        let r = read(cell(["Monday", "BIO 201 F 9:00 - 9:50", "Tuesday", "CHEM 110 R 11:00 - 12:15"], 20, 100))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Tue 11:00-12:15"])
    }

    func testASingleLetterBesideDayCodes() {
        // Section R in a column of its own, next to the real days.
        let r = read([line("BIO 201", 20, 100), line("R", 200, 100), line("MWF", 300, 100), line("9:00 - 9:50", 450, 100)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50"])
        // Without any other sign that letters are days, one letter is worth a look.
        let alone = read([line("BIO 201 F 9:00 - 9:50", 20, 100)])
        XCTAssertTrue(alone.classes[0].notes.contains(.checkDays))
    }

    // MARK: 7. Exams, office hours and cancelled classes

    func testACancelledCellIsLeftOutAndSaysSo() {
        for word in ["Cancelled", "CANCELED", "Class cancelled", "No class"] {
            let r = read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50", word], 100, 200) + cell(["BIO 201", "9:00 - 9:50"], 500, 200))
            XCTAssertEqual(summary(r), ["BIO 201 Wed 9:00-9:50"], word)
            XCTAssertEqual(r.leftOut.map(text), ["BIO 201 Mon 9:00-9:50"], word)
            XCTAssertEqual(r.leftOut.first?.notes.contains(.cancelled), true, word)
        }
    }

    func testExamsAndOfficeHoursAreLeftOutAndSaySo() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + cell(["BIO 201 Midterm", "14:00 - 15:50"], 300, 400)
            + cell(["BIO 201", "Office hours", "11:00 - 11:50"], 500, 300) + cell(["Final exam", "Maths", "16:00 - 17:50"], 100, 600))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(r.leftOut.map(text), ["Final exam Mon 16:00-17:50", "BIO 201 midterm Tue 14:00-15:50", "BIO 201 office hours Wed 11:00-11:50"])
        XCTAssertTrue(r.leftOut.allSatisfy { $0.notes.contains(.notAClass) })
    }

    func testExamsOfficeHoursAndCancelledRowsInAList() {
        let r = read([line("BIO 201", 20, 100), line("MWF 9:00 AM - 9:50 AM", 20, 126), line("Office hours: Thu 2:00 PM - 3:00 PM", 20, 152),
                      line("Final exam: Fri 10:00 AM - 12:00 PM", 20, 178),
                      line("CHEM 110 TTh 11:00 AM - 12:15 PM Cancelled", 20, 260)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50"])
        XCTAssertEqual(r.leftOut.map(text), ["CHEM 110 Tue Thu 11:00-12:15", "BIO 201 office hours Thu 14:00-15:00", "BIO 201 final exam Fri 10:00-12:00"])
    }

    // MARK: 8. Times and rhythms that aren't sure

    func testEveningHoursAtTheSideAreFlagged() {
        let evening = read(header(["Mon", "Tue", "Wed"], from: 200) + [line("6:00 - 7:15", 20, 200), line("7:30 - 8:45", 20, 300)]
            + cell(["BIO 201"], 200, 200) + cell(["CHEM 110"], 400, 300))
        XCTAssertEqual(summary(evening), ["BIO 201 Mon 18:00-19:15", "CHEM 110 Tue 19:30-20:45"])
        XCTAssertTrue(evening.classes.allSatisfy { $0.notes.contains(.amOrPm) })
        // The rows below settle it.
        let morning = read(header(["Mon", "Tue", "Wed"], from: 200) + [line("6:00 - 7:15", 20, 200), line("8:00 - 9:15", 20, 300), line("12:00 - 1:15", 20, 400)]
            + cell(["BIO 201"], 200, 200) + cell(["CHEM 110"], 400, 400))
        XCTAssertEqual(summary(morning), ["BIO 201 Mon 6:00-7:15", "CHEM 110 Tue 12:00-13:15"])
        XCTAssertFalse(morning.classes[0].notes.contains(.amOrPm))
    }

    func testEveryTimeTakenFromARowIsFlagged() {
        let rows = [line("9:00 - 9:50", 20, 200), line("10:00 - 10:50", 20, 300), line("11:00 - 11:50", 20, 400)]
        // Centred over three periods, at the top of two, and in one row: they look the same to us.
        for y in [300.0, 200, 400] {
            let r = read(header(["Mon", "Tue", "Wed"], from: 200) + rows + cell(["BIO 201"], 200, y))
            XCTAssertEqual(r.classes.map { $0.notes.contains(.timeFromPosition) }, [true], "\(y)")
        }
        let turned = read([line("9:00 - 9:50", 200, 100), line("10:00 - 10:50", 400, 100), line("11:00 - 11:50", 600, 100)]
            + [line("Monday", 10, 200), line("Tuesday", 10, 300), line("Wednesday", 10, 400)] + cell(["BIO 201"], 200, 200))
        XCTAssertTrue(turned.classes[0].notes.contains(.timeFromPosition))
    }

    func testWeekWordsAreAskedAbout() {
        for words in ["A week", "Weeks 1, 3, 5", "(odd)", "Week A", "Wk 2", "even", "B-week", "Weeks 1-6", "Fortnightly", "Odd weeks", "Week 1/3"] {
            let grid = read(header(["Mon", "Tue", "Wed"]) + cell(["CHEM 110", "9:00 - 9:50", words], 100, 200))
            XCTAssertEqual(summary(grid), ["CHEM 110 Mon 9:00-9:50"], words)
            XCTAssertEqual(grid.classes.first?.missing, [.howOften], words)
            let list = read([line("CHEM 110 Mon 9:00 - 9:50 \(words)", 20, 100)])
            XCTAssertEqual(list.classes.first?.missing, [.howOften], "list: \(words)")
        }
        for words in ["Weekly", "Every week"] {
            let r = read(header(["Mon", "Tue", "Wed"]) + cell(["CHEM 110", "9:00 - 9:50", words], 100, 200))
            XCTAssertEqual(r.classes.first?.recurrence, .weekly, words)
        }
    }

    func testOneOfTwoWeeksOnTheWholePicture() {
        // "Week A" above the only grid: everything in it may be every other week.
        let r = read([line("Week A", 20, 40)] + header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(r.classes.first?.missing, [.howOften])
        // The number of the week is just where we are in the term.
        let week = read([line("Week 3", 20, 40)] + header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(week.classes.first?.missing, [])
    }

    // MARK: 15. Two codes that compete

    func testARoomAboveTheCourse() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["SCI 101", "BIO 201", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(r.classes[0].room, "SCI 101")
        XCTAssertTrue(r.classes[0].notes.contains(.tookAsRoom("SCI 101")))
        let list = read(cell(["SCI 101", "BIO 201", "MWF 9:00 - 9:50"], 20, 100) + cell(["CHEM 110", "SCI 120", "TTh 11:00 - 12:15"], 20, 260))
        XCTAssertEqual(summary(list), ["BIO 201 Mon Wed Fri 9:00-9:50", "CHEM 110 Tue Thu 11:00-12:15"])
        XCTAssertEqual(list.classes.map(\.room), ["SCI 101", "SCI 120"])
    }

    func testTwoCodesThatCompeteAreAskedAbout() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["KRB 101", "ZOL 201", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(r.classes.count, 1)
        XCTAssertEqual(r.classes[0].name, "")
        XCTAssertEqual(r.classes[0].nameChoices, ["KRB 101", "ZOL 201"])
        XCTAssertEqual(r.classes[0].missing, [.name])
        let list = read(cell(["KRB 101", "ZOL 201", "MWF 9:00 - 9:50"], 20, 100))
        XCTAssertEqual(list.classes.map(\.nameChoices), [["KRB 101", "ZOL 201"]])
    }

    func testARoomHasDifferentClassesInIt() {
        // KRB is with two different subjects: it's the building.
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["KRB 101", "ZOL 201", "9:00 - 9:50"], 100, 200) + cell(["KRB 120", "QUA 110", "9:00 - 9:50"], 300, 200))
        XCTAssertEqual(summary(r), ["ZOL 201 Mon 9:00-9:50", "QUA 110 Tue 9:00-9:50"])
        XCTAssertEqual(r.classes.map(\.room), ["KRB 101", "KRB 120"])
    }
}
