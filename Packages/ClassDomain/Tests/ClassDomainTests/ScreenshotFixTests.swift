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

    func testCodedRoomsBesideTitles() {
        // "SCI 101" looks like a course, but it's where Biology is. Never two subjects under one room's name.
        let agenda = list(["Monday", "9:00 - 9:50 Biology SCI 101", "10:00 - 10:50 World History KRB 220", "Tuesday", "9:00 - 9:50 Maths SCI 101"])
        XCTAssertEqual(summary(agenda), ["Biology Mon 9:00-9:50", "World History Mon 10:00-10:50", "Maths Tue 9:00-9:50"])
        XCTAssertEqual(agenda.classes.map(\.room), ["SCI 101", "KRB 220", "SCI 101"])
        let cards = read(cell(["Biology", "SCI 101", "MWF 9:00 - 9:50"], 20, 100) + cell(["World History", "TTh 9:00 - 9:50", "SCI 220"], 20, 220))
        XCTAssertEqual(summary(cards), ["Biology Mon Wed Fri 9:00-9:50", "World History Tue Thu 9:00-9:50"])
        XCTAssertEqual(cards.classes.map(\.room), ["SCI 101", "SCI 220"])
        let grid = read(header(["Mon", "Tue", "Wed"]) + cell(["Biology", "SCI 101", "9:00 - 9:50"], 100, 200) + cell(["SCI 101", "Maths", "9:00 - 9:50"], 300, 200))
        XCTAssertEqual(summary(grid), ["Biology Mon 9:00-9:50", "Maths Tue 9:00-9:50"])
        // A code that comes first is the class, and its title follows. Only a look when we don't know the prefix.
        let zoology = read(header(["Mon", "Tue", "Wed"]) + cell(["ZOL 201", "Invertebrates", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(summary(zoology), ["ZOL 201 Mon 9:00-9:50"])
        XCTAssertTrue(zoology.classes[0].notes.contains(.checkName))
        let title = read(header(["Mon", "Tue", "Wed"]) + cell(["Introduction to Biology", "BIO 201", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(summary(title), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(title.classes[0].notes, [])
    }

    func testARoomHasDifferentClassesInIt() {
        // KRB is with two different subjects: it's the building.
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["KRB 101", "ZOL 201", "9:00 - 9:50"], 100, 200) + cell(["KRB 120", "QUA 110", "9:00 - 9:50"], 300, 200))
        XCTAssertEqual(summary(r), ["ZOL 201 Mon 9:00-9:50", "QUA 110 Tue 9:00-9:50"])
        XCTAssertEqual(r.classes.map(\.room), ["KRB 101", "KRB 120"])
    }

    // MARK: Relatives of the above, found while fixing

    private func list(_ texts: [String]) -> TimetableImportResult { read(texts.enumerated().map { line($1, 20, 100 + Double($0) * 40) }) }

    func testAMissedHeadingInAnAgenda() {
        // The time goes back: another day has started.
        let back = list(["Monday", "9:00 - 9:50 BIO 201", "11:00 - 11:50 CHEM 110", "8:00 - 8:50 ECON 101", "Wednesday", "9:00 - 9:50 ART 110"])
        XCTAssertEqual(summary(back), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-11:50", "ART 110 Wed 9:00-9:50", "ECON 101 ? 8:00-8:50"])
        // Room for a heading, and the next one skips a day.
        func agenda(_ next: String) -> [RecognizedLine] {
            [line("Monday", 20, 100), line("9:00 - 9:50 BIO 201", 20, 140), line("13:00 - 13:50 ART 110", 20, 240), line(next, 20, 300),
             line("9:00 - 9:50 CHEM 110", 20, 340)]
        }
        XCTAssertEqual(found(read(agenda("Wednesday")), "ART 110").map(\.weekdays), [[]])
        XCTAssertEqual(found(read(agenda("Tuesday")), "ART 110").map(\.weekdays), [[2]], "a long lunch")
        // The first one missed.
        XCTAssertEqual(list(["9:00 - 9:50 Biology", "Tuesday", "9:00 - 9:50 Art history"]).classes.map(\.weekdays), [[3], []])
    }

    func testTheDaysAboveOneDayAreNotAGrid() {
        // Calendar apps show the week as a strip to choose a day from. What is under "Mon" isn't on Monday.
        let strip = header(week, from: 20, step: 80, y: 60)
        let agenda = read(strip + [line("9:00 - 9:50 BIO 201", 20, 140), line("11:00 - 11:50 CHEM 110", 20, 180)])
        XCTAssertEqual(summary(agenda), ["BIO 201 ? 9:00-9:50", "CHEM 110 ? 11:00-11:50"])
        let cards = read(strip + cell(["BIO 201", "SCI 101", "9:00 - 9:50"], 20, 140) + cell(["CHEM 110", "SCI 120", "11:00 - 11:50"], 20, 260))
        XCTAssertEqual(summary(cards), ["BIO 201 ? 9:00-9:50", "CHEM 110 ? 11:00-11:50"])
        let named = read(strip + [line("Wednesday, January 13", 20, 100), line("9:00 - 9:50 BIO 201", 20, 140)])
        XCTAssertEqual(summary(named), ["BIO 201 Wed 9:00-9:50"])
        // The iPhone's own day view.
        let letters = header(["S", "M", "T", "W", "T", "F", "S"], from: 30, step: 55, y: 60)
        let hours = ["9 AM", "10 AM", "11 AM", "12 PM", "1 PM"].enumerated().map { line($1, 10, 200 + Double($0) * 60) }
        let events = cell(["BIO 201"], 75, 205) + cell(["CHEM 110"], 75, 330)
        XCTAssertEqual(summary(read(letters + hours + events)), ["BIO 201 ? 9:00-?", "CHEM 110 ? 11:00-?"])
        XCTAssertEqual(summary(read(letters + [line("Wednesday - Jan 13, 2027", 80, 130)] + hours + events)), ["BIO 201 Wed 9:00-?", "CHEM 110 Wed 11:00-?"])
    }

    func testAllOnOneDayIsWorthALook() {
        let r = read(header(week) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + cell(["CHEM 110", "10:00 - 10:50"], 100, 300))
        XCTAssertTrue(r.classes.allSatisfy { $0.notes.contains(.checkDays) })
    }

    func testDaysOnACard() {
        let r = read(cell(["BIO 201"], 20, 100) + header(["Mon", "Wed", "Fri"], from: 20, step: 80, y: 130) + cell(["9:00 - 9:50"], 20, 160)
            + cell(["CHEM 110"], 20, 260) + header(["Tue", "Thu"], from: 20, step: 80, y: 290) + cell(["11:00 - 11:50"], 20, 320))
        XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50", "CHEM 110 Tue Thu 11:00-11:50"])
    }

    func testHoursOnBothSides() {
        func hours(_ x: Double) -> [RecognizedLine] { ["9:00", "10:00", "11:00"].enumerated().map { line($1, x, 200 + Double($0) * 100) } }
        let r = read(header(week, from: 200) + hours(20) + hours(1200) + cell(["BIO 201"], 200, 200) + cell(["HIST 140"], 1000, 300))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-?", "HIST 140 Fri 10:00-?"])
    }

    func testCardsBesideEachOther() {
        for names in [["BIO 201", "CHEM 110"], ["Maths", "History"]] {
            let r = read(cell([names[0], "Mon, Wed", "9:00 - 9:50"], 20, 100) + cell([names[1], "Tue, Thu", "11:00 - 12:15"], 400, 100))
            XCTAssertEqual(summary(r), ["\(names[0]) Mon Wed 9:00-9:50", "\(names[1]) Tue Thu 11:00-12:15"])
        }
    }

    func testDayLettersInARow() {
        XCTAssertEqual(list(["BIO 201 M T W T F 9:00 - 9:50"]).classes.map(\.weekdays), [[2, 3, 4, 5, 6]])
        XCTAssertEqual(list(["BIO 201 T T 9:00 - 9:50"]).classes.map(\.weekdays), [[3, 5]])
        XCTAssertEqual(list(["BIO 201 S M T W T F S 9:00 - 9:50"]).classes.map(\.weekdays), [[]], "only the letters to choose from")
    }

    func testNamesThatLookLikeDays() {
        XCTAssertEqual(list(["CHEM 110 Dr. Sun 10:00 AM - 10:50 AM"]).classes.map(\.weekdays), [[]])
        XCTAssertEqual(list(["SAT prep MWF 4:00 PM - 5:00 PM"]).classes.map(\.weekdays), [[2, 4, 6]])
        XCTAssertEqual(list(["BIO 201 WS 10:00 AM - 10:50 AM"]).classes.map(\.weekdays), [[]], "a workshop")
    }

    func testASectionColumn() {
        let r = read([line("Course", 20, 60), line("Sec", 200, 60), line("Days", 300, 60), line("CHEM 110", 20, 100), line("W", 200, 100),
                      line("F", 300, 100), line("9:00 - 9:50", 450, 100)])
        XCTAssertEqual(summary(r), ["CHEM 110 Fri 9:00-9:50"])
        let bare = read([line("CHEM 110", 20, 100), line("W", 200, 100), line("F", 300, 100), line("9:00 - 9:50", 450, 100)])
        XCTAssertTrue(bare.classes[0].notes.contains(.checkDays))
    }

    func testTheDateOfAnExamBesideAClass() {
        for exam in ["Dec 14 10:00 AM - 12:00 PM", "Mon 12/14 10:00 AM - 12:00 PM"] {
            let r = read([line("BIO 201", 20, 100), line("MWF 9:00 AM - 9:50 AM", 200, 100), line(exam, 600, 100)])
            XCTAssertEqual(summary(r), ["BIO 201 Mon Wed Fri 9:00-9:50"], exam)
            XCTAssertEqual(r.leftOut.map(\.name), ["BIO 201 exam"], exam)
        }
    }

    func testNotesWithoutFullTimes() {
        // "9" isn't a time we trust; "Chem" must not end up as another day of "Bio".
        let r = list(["Bio Monday 9", "Chem Tuesday 11-12:15"])
        XCTAssertEqual(summary(r), ["Bio Mon ?-?", "Chem Tue 11:00-12:15"])
    }

    func testOneDayOfACalendar() {
        let hours = ["9 AM", "10 AM", "11 AM", "12 PM"].enumerated().map { line($1, 20, 200 + Double($0) * 100) }
        let r = read([line("Wednesday, January 13", 200, 40)] + hours + cell(["BIO 201"], 200, 210) + cell(["CHEM 110"], 200, 460))
        XCTAssertEqual(summary(r), ["BIO 201 Wed 9:00-?", "CHEM 110 Wed 11:30-?"])
        XCTAssertTrue(r.classes.allSatisfy { $0.notes.contains(.timeFromPosition) })
    }

    func testARoomFurtherUnderItsClass() {
        let r = read(header(week, from: 200) + [line("9:00 - 9:50", 20, 200), line("10:00 - 10:50", 20, 300)] + [line("BIO 201", 200, 190), line("SCI 101", 200, 230)])
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(r.classes[0].room, "SCI 101")
    }

    func testAPlaceThatLooksLikeACodeAboveATitle() {
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["Main 12", "History", "9:00 - 9:50"], 100, 200))
        XCTAssertEqual(r.classes.map(\.nameChoices), [["History", "Main 12"]])
    }

    func testTwoWeeks() {
        // Beside each other.
        let wide = read(header(week + week) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + cell(["BIO 201", "9:00 - 9:50"], 1100, 200)
            + cell(["CHEM 110", "9:00 - 9:50"], 300, 200))
        XCTAssertEqual(summary(wide), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Tue 9:00-9:50"])
        XCTAssertEqual(wide.classes.map(\.missing), [[], [.howOften]])
        // Under each other, with a heading missed in the second one.
        let tall = read(header(week) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + header(["Mon", "Tue", "", "Thu", "Fri"], y: 540)
            + cell(["BIO 201", "9:00 - 9:50"], 100, 640) + cell(["CHEM 110", "9:00 - 9:50"], 500, 640))
        XCTAssertEqual(summary(tall), ["BIO 201 Mon 9:00-9:50", "CHEM 110 ? 9:00-9:50"])
        XCTAssertEqual(tall.classes.map(\.missing), [[], [.day, .howOften]])
        // Headings in a list.
        let headed = list(["Week A", "Monday", "9:00 - 9:50 BIO 201", "Tuesday", "9:00 - 9:50 CHEM 110"])
        XCTAssertEqual(headed.classes.map(\.missing), [[.howOften], [.howOften]])
    }

    func testDroppedCoursesAndDatesOfTheirOwn() {
        let r = list(["BIO 201 - Intro Biology", "Status: Dropped", "MWF 9:00AM - 9:50AM", "CHEM 110 - General Chemistry", "Status: Enrolled", "TTh 9:00AM - 9:50AM"])
        XCTAssertEqual(summary(r), ["CHEM 110 Tue Thu 9:00-9:50"])
        XCTAssertEqual(r.leftOut.map(\.name), ["BIO 201"])
        for dates in ["01/04/2027 - 02/12/2027", "until Feb 12", "starts Jan 18"] {
            XCTAssertTrue(list(["BIO 201 MWF 9:00AM - 9:50AM \(dates)"]).classes[0].notes.contains(.ownDates), dates)
        }
    }

    // MARK: Many timetables

    /// The same ones every time.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }

    /// Week grids of all sorts, most with one or two day headings that weren't recognised. No class may end up
    /// on a wrong day, and none may disappear: under a missed heading its day is asked.
    func testNoClassMovesOrDisappearsUnderAMissedHeading() {
        let subjects = [["BIO 201", "CHEM 110", "ECON 101", "STAT 230", "HIST 140"], ["Biology", "Maths", "History", "French", "Physics"]]
        let weeks = [["Mon", "Tue", "Wed", "Thu", "Fri"], ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"], ["M", "T", "W", "T", "F"],
                     ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], ["MON 11", "TUE 12", "WED 13", "THU 14", "FRI 15"]]
        let slots = [("9:00 - 9:50", 540), ("10:00 - 10:50", 600), ("11:00 - 11:50", 660), ("13:00 - 13:50", 780), ("14:00 - 14:50", 840)]
        for seed in 1...800 {
            var dice = Dice(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
            let names = subjects.randomElement(using: &dice)!, week = weeks.randomElement(using: &dice)!
            let step = Double.random(in: 90...260, using: &dice), isCentred = Bool.random(using: &dice), hasTimes = Bool.random(using: &dice)
            let letter = min(10, step / 13), left = hasTimes && Bool.random(using: &dice) ? 30.0 : 150.0
            func put(_ text: String, _ column: Int, _ y: Double) -> RecognizedLine {
                let width = Double(text.count) * letter, x = left + Double(column) * step
                return line(text, isCentred ? x + step * 0.4 - width / 2 : x, y, width: width)
            }
            let missed = Set((0..<Int.random(in: 0...2, using: &dice)).map { _ in Int.random(in: 0..<week.count, using: &dice) })
            var lines = week.indices.filter { !missed.contains($0) }.map { put(week[$0], $0, 60) }
            if !hasTimes { lines += slots.enumerated().map { line($1.0, 10, 150 + Double($0) * 110, width: Double($1.0.count) * min(letter, 9)) } }
            let room = [nil, "SCI 101", "Room 12"].randomElement(using: &dice)!
            var drawn: [(name: String, day: Int, start: Int)] = []
            for column in week.indices {
                for (row, slot) in slots.enumerated() where Double.random(in: 0...1, using: &dice) < 0.45 {
                    let name = names.randomElement(using: &dice)!
                    drawn.append((name, week.count == 7 ? column + 1 : column + 2, slot.1))
                    // On every third one a length instead of an end.
                    let when = seed % 3 == 0 ? [slot.0.components(separatedBy: " ")[0], ["50m", "50 min", "0:50 h"][seed % 9 / 3]] : [slot.0]
                    let texts = [name] + (hasTimes ? when : []) + (room.map { [$0] } ?? [])
                    let y = 150 + Double(row) * 110 - (hasTimes ? 0 : Double(texts.count - 1) * 12)
                    lines += texts.enumerated().map { put($1, column, y + Double($0) * 24) }
                }
            }
            let found = read(lines)
            // Rows after each other with the same class are one long class.
            func covers(_ c: ImportedClass, _ start: Int) -> Bool { c.startMinute == start || (c.startMinute ?? 1440) < start && start < (c.endMinute ?? 0) }
            for c in found.classes {
                for day in c.weekdays {
                    XCTAssertTrue(drawn.contains { $0.name == c.name && $0.day == day && $0.start == c.startMinute }, "\(seed): \(text(c)) isn't there")
                }
            }
            for d in drawn {
                XCTAssertTrue(found.classes.contains { $0.name == d.name && covers($0, d.start) && ($0.weekdays.contains(d.day) || $0.weekdays.isEmpty) }
                    || found.unplaced.contains(d.name), "\(seed): \(d) is lost")
            }
        }
    }

    /// Lists of all sorts, with the days and times written in many ways and other words around them: every
    /// class comes out with its own name, days and time. Agendas sometimes miss a day heading.
    func testListsWrittenInManyWays() {
        let someDays: [([Int], [String])] = [
            ([2, 4, 6], ["MWF", "Mon, Wed, Fri", "M W F", "MoWeFr", "Mon/Wed/Fri", "M, W and F", "Mon W F", "Mon, Wed and Fri"]),
            ([3, 5], ["TTh", "Tue, Thu", "TR", "TuTh", "T Th", "Tues & Thurs", "T and Th", "Tu and Th"]),
            ([2, 3, 4, 5], ["M to Th", "MTWR", "Mon to Thu", "Mon Tue Wed Th", "Mon through Thu"]),
            ([2], ["M", "Mon", "Monday"]), ([5], ["R", "Th", "Thu"]), ([6], ["F", "Fri"]), ([2, 4], ["MW", "Mon Wed"]), ([4], ["W", "Wednesday"]),
        ]
        let times: [(start: Int, end: Int, texts: [String])] = [
            (540, 590, ["9:00 AM - 9:50 AM", "9:00-9:50 AM", "9:00am-9:50am", "09:00 AM – 09:50 AM", "9:00 AM 50m", "9:00 AM (50 min)"]),
            (660, 735, ["11:00 AM - 12:15 PM", "11:00am-12:15pm", "11:00 AM 1h 15m", "11:00 AM, 75 min", "11:00 AM 1 hr 15 min"]),
            (780, 830, ["1:00 PM - 1:50 PM", "1:00 - 1:50 PM", "1:00 PM 50 min"]), (870, 990, ["2:30 PM - 4:30 PM", "2:30-4:30pm", "2:30 PM 2h", "2:30 PM 2 hrs"]),
            (1080, 1155, ["6:00 PM - 7:15 PM", "6:00 PM 1h15"]),
        ]
        let headings = [2: "Monday", 3: "Tuesday", 4: "Wednesday", 5: "Thursday", 6: "Friday"]
        for seed in 1...1600 {
            var dice = Dice(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
            let names = [["BIO 201", "CHEM 110", "ECON 101", "STAT 230", "HIST 140"], ["Biology", "World History", "Maths", "French", "Physics"]].randomElement(using: &dice)!
                .shuffled(using: &dice)
            let extra = ["", "Room 12", "SCI 101", "Sec F", "Section R", "Block T", "Dr. Vega", "J. Smith", "Lecture"].randomElement(using: &dice)!
            let dayStyle = Int.random(in: 0..<8, using: &dice), timeStyle = Int.random(in: 0..<6, using: &dice)
            var y = 60.0, lines: [RecognizedLine] = [], drawn: [(name: String, days: Set<Int>, start: Int, end: Int, isUnderMissed: Bool)] = []
            func add(_ text: String, _ step: Double = 30) {
                guard !text.isEmpty else { return }
                lines.append(line(text, 20, y))
                y += step
            }
            let kind = seed % 10
            if kind >= 7 {
                // The day left of its events (some not recognised), or above them; the time over its length, or
                // name and time beside or under each other.
                let days = [2, 3, 4, 5, 6].shuffled(using: &dice).prefix(Int.random(in: 3...5, using: &dice)).sorted()
                let missed = Int.random(in: 0..<8, using: &dice), isBeside = kind > 7, form = Int.random(in: 0..<4, using: &dice), isDated = Bool.random(using: &dice)
                for (i, day) in days.enumerated() {
                    if isBeside {
                        if i != missed {
                            lines.append(line(String(headings[day]!.prefix(3)), 20, y))
                            if isDated { lines.append(line("\(day + 9)", 20, y + 24)) }
                        }
                    } else if i == missed { y += 34 } else { add(headings[day]!, 34) }
                    for time in times.shuffled(using: &dice).prefix(Int.random(in: 1...3, using: &dice)).sorted(by: { $0.start < $1.start }) {
                        let name = names.randomElement(using: &dice)!, when = time.texts[timeStyle % time.texts.count], x = isBeside ? 140.0 : 20
                        drawn.append((name, [day], time.start, time.end, i == missed))
                        switch form {
                        case 0:
                            let hour = time.start / 60, length = [50: "50m", 75: "1h 15m", 120: "2h"][time.end - time.start]!
                            lines += [line(String(format: "%d:%02d %@", hour > 12 ? hour - 12 : hour, time.start % 60, hour < 12 ? "AM" : "PM"), x, y),
                                      line(length, x, y + 24), line(name, x + 160, y)]
                            if extra.count > 1 { lines.append(line(extra, x + 160, y + 24)) }
                            y += 74
                        case 1: lines += [line(name, x, y), line(when, x + 220, y)]; y += 40
                        case 2: lines += [line(when, x, y), line(name, x + 280, y)]; y += 40
                        default: lines += [line(name, x, y), line(when, x, y + 24)]; y += 74
                        }
                    }
                    y += 40
                }
            } else if kind < 2 {
                let days = [2, 3, 4, 5, 6].shuffled(using: &dice).prefix(3).sorted(), missed = Int.random(in: 0..<6, using: &dice)
                for (i, day) in days.enumerated() {
                    if i == missed { y += 30 } else { add(headings[day]!) }
                    for time in times.shuffled(using: &dice).prefix(Int.random(in: 1...3, using: &dice)).sorted(by: { $0.start < $1.start }) {
                        let name = names.randomElement(using: &dice)!, when = time.texts[timeStyle % time.texts.count]
                        drawn.append((name, [day], time.start, time.end, i == missed))
                        if kind == 0 { add("\(when) \(name) \(extra)") } else { [when, name].forEach { add($0, 24) }; add(extra) }
                    }
                    y += 20
                }
            } else {
                for name in names.prefix(Int.random(in: 2...5, using: &dice)) {
                    let days = someDays.randomElement(using: &dice)!, time = times.randomElement(using: &dice)!
                    let on = days.1[dayStyle % days.1.count], at = time.texts[timeStyle % time.texts.count]
                    drawn.append((name, Set(days.0), time.start, time.end, false))
                    switch kind {
                    case 2: add("\(name) \(extra) \(on) \(at)")
                    case 3: add("\(on) \(at) \(name) \(extra)")
                    case 4: [name, extra, on, at].forEach { add($0, 24) }; y += 30
                    case 5: [name, "\(on) \(at)", extra].forEach { add($0, 24) }; y += 30
                    default:
                        lines += [line(name, 20, y), line(on, 300, y), line(at, 480, y)] + (extra.isEmpty ? [] : [line(extra, 760, y)])
                        y += 36
                    }
                }
            }
            let found = read(lines).classes
            for d in drawn {
                XCTAssertTrue(found.contains { c in
                    c.name == d.name && c.startMinute == d.start && c.endMinute == d.end && (c.weekdays.isSuperset(of: d.days) || (d.isUnderMissed && c.weekdays.isEmpty))
                }, "\(seed): \(d) isn't in \(found.map(text))")
            }
            for c in found {
                for day in c.weekdays {
                    XCTAssertTrue(drawn.contains { $0.name == c.name && $0.days.contains(day) && $0.start == c.startMinute }, "\(seed): \(text(c)) isn't there")
                }
            }
        }
    }
}
