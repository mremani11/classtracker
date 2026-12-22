import XCTest
@testable import ClassDomain

/// What the second review of the timetable import found, and its relatives: lengths read as clock times,
/// agendas with the day beside its events, days written with words between them, rhythms in a grid's cell,
/// and private events in a calendar.
final class ImportSecondFixTests: XCTestCase {
    // MARK: Drawing a screenshot

    private func line(_ text: String, _ x: Double, _ y: Double) -> RecognizedLine {
        RecognizedLine(text: text, box: TextBox(x: x, y: y, width: Double(text.count) * 10, height: 20))
    }

    private func cell(_ texts: [String], _ x: Double, _ y: Double) -> [RecognizedLine] {
        texts.enumerated().map { line($1, x, y + Double($0) * 26) }
    }

    private func list(_ texts: [String]) -> TimetableImportResult { read(texts.enumerated().map { line($1, 20, 100 + Double($0) * 40) }) }

    private func header(_ days: [String]) -> [RecognizedLine] { days.enumerated().map { line($1, 100 + Double($0) * 200, 100) } }

    private func read(_ lines: [RecognizedLine]) -> TimetableImportResult { ScreenshotTimetable.read(lines) }

    private func text(_ c: ImportedClass) -> String {
        let names = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
        func hm(_ m: Int?) -> String { m.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "?" }
        let days = DayText.mondayFirst(c.weekdays).map { names[$0]! }.joined(separator: " ")
        return "\(c.name) \(days.isEmpty ? "?" : days) \(hm(c.startMinute))-\(hm(c.endMinute))"
    }

    private func summary(_ r: TimetableImportResult) -> [String] { r.classes.map(text) }
    private func found(_ r: TimetableImportResult, _ name: String) -> ImportedClass? { r.classes.first { $0.name == name } }

    // MARK: 1. Lengths

    private func times(_ text: String) -> [String] {
        ClockText.spans(in: text, joinNeighbours: true).map { $0.resolved(style: ClockStyle.of([text])) }.map { r in
            func hm(_ m: Int?) -> String { m.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "?" }
            return "\(hm(r.start))-\(hm(r.end))" + (r.guessed ? " guessed" : "")
        }
    }

    func testALengthIsNotATime() {
        for text in ["50m", "50 min", "1h", "1 hr", "1h 15m", "1h15m", "1 h 15 min", "1 hour 15 minutes", "1 hour and 15 minutes", "90 min", "90 mins",
                     "1.5 hrs", "1,5 h", "1:15 hrs", "(50 min)", "2 hours", "1H 15M", "lh 15m", "5O min"] {
            XCTAssertEqual(times(text), [], text)
        }
        // And these are no lengths.
        XCTAssertEqual(times("14h30 - 16h30"), ["14:30-16:30"])
        XCTAssertEqual(times("8h00 - 9h15"), ["8:00-9:15"])
        XCTAssertEqual(times("LEC 10 M 9:00 AM"), ["9:00-?"])
        XCTAssertEqual(times("ECON 101 M 1:00 PM - 1:50 PM"), ["13:00-13:50"])
    }

    func testALengthGivesTheEnd() {
        let lengths = [("50m", 50), ("50 min", 50), ("1h", 60), ("1 hr", 60), ("1h 15m", 75), ("1h15m", 75), ("1h15", 75), ("1h 15", 75), ("1 hr 15 min", 75),
                       ("1 hour 15 minutes", 75), ("90 min", 90), ("1.5 hrs", 90), ("1.5h", 90), ("2 hours", 120), ("(1h 15m)", 75), ("· 50 min", 50),
                       (", 50 min", 50), ("for 1 hour", 60), ("1:15 hrs", 75), ("1H 15M", 75)]
        for (length, minutes) in lengths {
            let end = 540 + minutes
            XCTAssertEqual(times("9:00 AM \(length)"), ["9:00-\(end / 60):" + String(format: "%02d", end % 60)], length)
        }
        XCTAssertEqual(times("14:30 2h"), ["14:30-16:30"])
        XCTAssertEqual(times("9:00 AM 50m, 2:00 PM 1h"), ["9:00-9:50", "14:00-15:00"])
        XCTAssertEqual(times("9:00 AM - 9:50 AM (50 min)"), ["9:00-9:50"])
        XCTAssertEqual(times("6:00 1h 15m"), ["18:00-19:15 guessed"], "still morning or evening")
        // Not how long it is.
        for text in ["9:00 AM, 10 min before", "9:00 AM 3 hrs per week", "9:00 AM, 15 min walk", "9:00 AM 5 min"] { XCTAssertEqual(times(text), ["9:00-?"], text) }
    }

    /// Outlook on a phone: the start with the length under it, the name and the room beside them.
    private func outlook(_ items: [(time: String, length: String, name: String, room: String)], from y: Double = 100, gap: Double = 26, step: Double = 90) -> [RecognizedLine] {
        items.enumerated().flatMap { i, item -> [RecognizedLine] in
            let top = y + Double(i) * step
            return [line(item.time, 20, top), line(item.length, 20, top + gap), line(item.name, 200, top), line(item.room, 200, top + gap)]
        }
    }

    func testAnAgendaWithLengths() {
        for gap in [22.0, 26, 34, 44] {
            let r = read([line("Monday, January 11", 20, 50)]
                + outlook([("9:00 AM", "50m", "BIO 201", "SCI 101"), ("11:00 AM", "1h 15m", "CHEM 110", "SCI 102")], gap: gap))
            XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-12:15"], "\(gap)")
            XCTAssertEqual(r.classes.map(\.room), ["SCI 101", "SCI 102"], "\(gap)")
        }
        // Without a heading, with other lengths, and with titles.
        let bare = read(outlook([("9:00 AM", "1 hr", "BIO 201", "SCI 101"), ("11:00 AM", "90 min", "CHEM 110", "SCI 102"), ("2:00 PM", "1h15", "ECON 101", "SCI 103")]))
        XCTAssertEqual(summary(bare), ["BIO 201 ? 9:00-10:00", "CHEM 110 ? 11:00-12:30", "ECON 101 ? 14:00-15:15"])
        let titles = read([line("Monday", 20, 50)] + outlook([("9:00 AM", "50 min", "Biology", "Room 12"), ("11:00 AM", "90 min", "World History", "Room 9")]))
        XCTAssertEqual(summary(titles), ["Biology Mon 9:00-9:50", "World History Mon 11:00-12:30"])
    }

    func testLengthsInOtherLayouts() {
        XCTAssertEqual(summary(list(["BIO 201 MWF 9:00 AM 1h 15m", "CHEM 110 TTh 11:00 AM 50m"])), ["BIO 201 Mon Wed Fri 9:00-10:15", "CHEM 110 Tue Thu 11:00-11:50"])
        XCTAssertEqual(summary(list(["BIO 201 MWF 9:00 AM SCI 101 50 min"])), ["BIO 201 Mon Wed Fri 9:00-9:50"])
        XCTAssertEqual(summary(list(["BIO 201 3 hrs MWF 9:00 AM"])), ["BIO 201 Mon Wed Fri 9:00-?"], "credit hours: asked")
        let grid = read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 AM", "1h 15m"], 100, 200) + cell(["CHEM 110", "11:00 AM (50 min)"], 300, 200)
            + cell(["Maths", "9:00 AM", "50 min", "Room 12"], 500, 200))
        XCTAssertEqual(summary(grid), ["BIO 201 Mon 9:00-10:15", "CHEM 110 Tue 11:00-11:50", "Maths Wed 9:00-9:50"])
        let cards = read(cell(["BIO 201", "Mon, Wed", "9:00 AM", "50 min"], 20, 100) + cell(["CHEM 110", "Tue, Thu", "11:00 AM", "75 minutes"], 20, 280))
        XCTAssertEqual(summary(cards), ["BIO 201 Mon Wed 9:00-9:50", "CHEM 110 Tue Thu 11:00-12:15"])
        let timeFirst = read(cell(["Monday", "9:00 AM", "50 min", "BIO 201", "11:00 AM", "1h 15m", "CHEM 110"], 20, 100))
        XCTAssertEqual(summary(timeFirst), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-12:15"])
        // Four on the hour, evenly spaced: not the hours of a day view.
        let four = read([line("Monday", 20, 50)] + outlook([("9:00 AM", "50m", "BIO 201", "SCI 101"), ("10:00 AM", "50m", "CHEM 110", "SCI 102"),
                                                            ("11:00 AM", "50m", "ECON 101", "SCI 103"), ("1:00 PM", "50m", "HIST 140", "SCI 104")]))
        XCTAssertEqual(summary(four), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 10:00-10:50", "ECON 101 Mon 11:00-11:50", "HIST 140 Mon 13:00-13:50"])
        XCTAssertTrue(four.classes.allSatisfy { !$0.notes.contains(.timeFromPosition) })
    }

    // MARK: 2. The day left of its events

    /// Per day its label (nil = not recognised) and its events: `parts` beside each other, or under each other.
    private func dayLeft(_ days: [(label: [String]?, events: [[String]])], stacked: Bool = false) -> [RecognizedLine] {
        var y = 100.0, out: [RecognizedLine] = []
        for day in days {
            out += (day.label ?? []).enumerated().map { line($1, 20, y + Double($0) * 26) }
            for event in day.events {
                if stacked {
                    out += cell(event, 140, y)
                    y += Double(event.count) * 26 + 24
                } else {
                    var x = 140.0
                    for part in event {
                        out.append(line(part, x, y))
                        x += 200
                    }
                    y += 40
                }
            }
            y += 30
        }
        return out
    }

    private let week: [(name: String, day: Int, events: [(name: String, time: String, start: Int)])] = [
        ("Mon", 2, [("BIO 201", "9:00 - 9:50", 540), ("CHEM 110", "13:00 - 13:50", 780)]),
        ("Tue", 3, [("ENGL 102", "13:00 - 13:50", 780), ("PHYS 150", "15:00 - 15:50", 900)]),
        ("Wed", 4, [("HIST 140", "9:00 - 9:50", 540)]),
        ("Thu", 5, [("MATH 141", "13:00 - 13:50", 780), ("ECON 101", "16:00 - 16:50", 960)]),
    ]

    func testTheDayLeftOfItsEvents() {
        // Every order of name and time, beside or under each other; the first day, another or none missed.
        for missed in [nil, 0, 1, 3] as [Int?] {
            for (timeFirst, stacked, dated) in [(false, false, false), (true, false, false), (false, true, false), (true, true, false), (false, false, true), (false, true, true)] {
                let r = read(dayLeft(week.enumerated().map { i, d in
                    (label: i == missed ? nil : dated ? [d.name, "\(10 + d.day)"] : [d.name], events: d.events.map { timeFirst ? [$0.time, $0.name] : [$0.name, $0.time] })
                }, stacked: stacked))
                let what = "missed \(String(describing: missed)), time first \(timeFirst), stacked \(stacked), dated \(dated): \(summary(r))"
                XCTAssertEqual(r.classes.count, 7, what)
                for (i, d) in week.enumerated() {
                    for e in d.events {
                        let c = found(r, e.name)
                        XCTAssertEqual(c?.startMinute, e.start, "\(e.name), \(what)")
                        if i == missed {
                            XCTAssertTrue(c?.weekdays.isEmpty == true, "\(e.name), \(what)")
                        } else {
                            XCTAssertEqual(c?.weekdays, [d.day], "\(e.name), \(what)")
                        }
                    }
                }
            }
        }
    }

    func testTheDayOnTheSameLine() {
        // As one line each, without columns to go by.
        let r = list(["BIO 201 9:00 - 9:50", "CHEM 110 13:00 - 13:50", "Tue ENGL 102 13:00 - 13:50", "PHYS 150 15:00 - 15:50", "Thu MATH 141 13:00 - 13:50"])
        XCTAssertEqual(summary(r), ["ENGL 102 Tue 13:00-13:50", "PHYS 150 Tue 15:00-15:50", "MATH 141 Thu 13:00-13:50", "BIO 201 ? 9:00-9:50", "CHEM 110 ? 13:00-13:50"])
        XCTAssertTrue(found(r, "PHYS 150")!.notes.contains(.checkDays))
        XCTAssertEqual(summary(list(["BIO 201 9:00 - 9:50", "Mon, Wed ENGL 102 13:00 - 13:50", "MWF MATH 141 11:00 - 11:50"])),
                       ["MATH 141 Mon Wed Fri 11:00-11:50", "ENGL 102 Mon Wed 13:00-13:50", "BIO 201 ? 9:00-9:50"])
    }

    func testARoomAfterADayAndTimeStaysARoom() {
        let r = read(cell(["BIO 201", "Mon 9:00 - 9:50 SCI 101", "Thu 14:30 - 15:20 SCI 220"], 20, 100))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "BIO 201 Thu 14:30-15:20"])
        XCTAssertEqual(r.classes.map(\.room), ["SCI 101", "SCI 220"])
    }

    // MARK: 5. Days with words between them

    func testWrittenDays() {
        let sure: [(String, [Int])] = [
            ("T and Th", [3, 5]), ("Tu and Th", [3, 5]), ("M and W", [2, 4]), ("M, W and F", [2, 4, 6]), ("M, W, and F", [2, 4, 6]), ("M to Th", [2, 3, 4, 5]),
            ("M to F", [2, 3, 4, 5, 6]), ("Mon to Thu", [2, 3, 4, 5]), ("Tue through Thu", [3, 4, 5]), ("Mon W F", [2, 4, 6]), ("Mon Tue Wed Th", [2, 3, 4, 5]),
            ("Mon, W, F", [2, 4, 6]), ("Mon and W and F", [2, 4, 6]), ("Tue & Th", [3, 5]), ("Mon T W T F", [2, 3, 4, 5, 6]), ("Mon and Wed", [2, 4]),
        ]
        for (text, days) in sure {
            let found = DayText.days(in: text, allowCodes: true)
            XCTAssertEqual(found.days, days, text)
            for row in ["BIO 201 \(text) 9:00 AM - 9:50 AM", "Physics \(text) 9:00 AM - 9:50 AM"] {
                let r = list([row, "CHEM 110 MWF 11:00 AM - 11:50 AM"].prefix(row.hasPrefix("BIO") ? 2 : 1).map { $0 })
                XCTAssertEqual(r.classes.first { $0.startMinute == 540 }?.weekdays, Set(days), row)
            }
            let card = read(cell(["Physics", text, "9:00 AM - 9:50 AM"], 20, 100))
            XCTAssertEqual(card.classes.map(\.weekdays), [Set(days)], "card: \(text)")
            XCTAssertEqual(card.classes.map(\.name), ["Physics"], "card: \(text)")
        }
        XCTAssertFalse(DayText.days(in: "Mon W F", allowCodes: true).unsure)
        XCTAssertFalse(DayText.days(in: "T and Th", allowCodes: true).unsure)
    }

    func testADayThatIsThrownAwayIsSaid() {
        // "W" could be a day or a section: whichever it is, it isn't dropped quietly.
        for text in ["Monday Lab W", "W Lab Monday", "Fri M", "MWF R", "Mon Physics R"] {
            XCTAssertTrue(DayText.days(in: text, allowCodes: true).unsure, text)
        }
        let r = list(["M Physics W F 9:00 AM - 9:50 AM"])
        XCTAssertTrue(r.classes[0].notes.contains(.checkDays), "\(summary(r))")
    }

    func testLettersThatSpellOneDayTogether() {
        // "T U" isn't "Tu"; it once read past the end of a list.
        for text in ["T U", "S U", "S A", "M T U", "T H"] { _ = DayText.days(in: text, allowCodes: true) }
        _ = list(["BIO 201 T U 9:00 - 9:50", "CHEM 110 S U 9:00 - 9:50"])
    }

    // MARK: 9. How often, in a cell

    func testRhythmsInACellAreAskedAbout() {
        for words in ["Jan 25 only", "Only Jan 25", "1/25 only", "Jan 25", "Once a month", "Every 14 days", "Rotating", "Day A", "A day", "B-Day", "Day 3", "A/B days",
                      "Every 3 weeks", "Twice a month", "Every month", "Every 10 days", "One time only"] {
            for texts in [["BIO 201", "9:00 - 9:50", words], ["BIO 201", words, "9:00 - 9:50"], ["Biology", "9:00 - 9:50", words]] {
                let r = read(header(["Mon", "Tue", "Wed"]) + cell(texts, 100, 200) + cell([texts[0], "9:00 - 9:50"], 500, 200))
                XCTAssertEqual(r.classes.filter { $0.missing == [.howOften] }.map(text), ["\(texts[0]) Mon 9:00-9:50"], "\(texts)")
            }
            // In a list, a lone date is often a column with the first day.
            let row = list(["BIO 201 Mon 9:00 - 9:50 \(words)"]).classes.first
            if words == "Jan 25" { XCTAssertEqual(row?.notes, [.ownDates]) } else { XCTAssertEqual(row?.missing, [.howOften], "list: \(words)") }
        }
        XCTAssertTrue(read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50", "Every 14 days"], 100, 200)).classes[0].notes.contains(.everyOtherWeek))
        for words in ["Every day", "Every 7 days", "Weekly", "Room 12", "Twice a week"] {
            XCTAssertEqual(read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50", words], 100, 200)).classes.first?.missing, [], words)
        }
        // The date under the heading isn't the class's.
        let dated = read(header(["Mon", "Tue", "Wed"]) + cell(["Jan 11", "BIO 201", "9:00 - 9:50"], 100, 126) + [line("Jan 12", 300, 126), line("Jan 13", 500, 126)])
        XCTAssertEqual(dated.classes.map(\.missing), [[]])
    }

    // MARK: 11. A weekday that isn't in the agenda

    func testTheLastClassBeforeASkippedDayIsWorthALook() {
        func notes(_ next: String) -> [String] {
            list(["Monday", "9:00 - 9:50 BIO 201", "11:00 - 11:50 CHEM 110", next, "9:00 - 9:50 ART 110"]).classes.filter { $0.notes.contains(.checkDays) }.map(\.name)
        }
        XCTAssertEqual(notes("Wednesday"), ["CHEM 110"], "it could be Tuesday's")
        XCTAssertEqual(notes("Tuesday"), [])
        let friday = list(["Friday", "9:00 - 9:50 BIO 201", "11:00 - 11:50 CHEM 110", "Monday", "9:00 - 9:50 ART 110"])
        XCTAssertEqual(friday.classes.flatMap(\.notes), [], "a weekend")
        // The only one is right under its heading.
        XCTAssertEqual(list(["Monday", "9:00 - 9:50 BIO 201", "Wednesday", "9:00 - 9:50 ART 110"]).classes.flatMap(\.notes), [])
        // The name above the time, and the time above the name.
        for texts in [["BIO 201", "9:00 - 9:50", "CHEM 110", "11:00 - 11:50"], ["9:00 - 9:50", "BIO 201", "11:00 - 11:50", "CHEM 110"]] {
            let r = read(cell(["Monday"] + texts + ["Wednesday"] + texts.prefix(2).reversed().reversed(), 20, 100))
            XCTAssertEqual(r.classes.filter { $0.notes.contains(.checkDays) }.map(\.name), ["CHEM 110"], "\(texts)")
        }
    }

    // MARK: Relatives, found while fixing

    func testAnEndFurtherUnderItsStart() {
        // Rooms beside the ends once became classes of their own.
        for gap in [26.0, 34, 44, 50] {
            func item(_ start: String, _ end: String, _ name: String, _ room: String, _ y: Double) -> [RecognizedLine] {
                [line(start, 20, y), line(end, 20, y + gap), line(name, 200, y), line(room, 200, y + gap)]
            }
            let r = read([line("Monday", 20, 40)] + item("9:00 AM", "9:50 AM", "BIO 201", "SCI 101", 100) + item("11:00 AM", "12:15 PM", "CHEM 110", "SCI 102", 140 + 2 * gap))
            XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-12:15"], "\(gap)")
        }
        // Alone, nothing shows that they belong together: said, not guessed.
        let alone = read([line("9:00 AM", 20, 100), line("9:50 AM", 20, 160), line("BIO 201", 200, 100), line("SCI 101", 200, 160)])
        XCTAssertEqual(found(alone, "SCI 101")?.notes, [.checkName])
    }

    func testStartsAndLengthsInColumns() {
        // Two starts under each other aren't a start and an end.
        func row(_ cells: [String], _ y: Double) -> [RecognizedLine] { zip([20.0, 200, 300, 420, 560], cells).map { line($1, $0, y) } }
        let table = read(row(["Course", "Days", "Start", "Duration", "Room"], 60) + row(["BIO 201", "MWF", "9:00 AM", "50 min", "SCI 101"], 100)
            + row(["CHEM 110", "TTh", "11:00 AM", "75 min", "SCI 102"], 140))
        XCTAssertEqual(summary(table), ["BIO 201 Mon Wed Fri 9:00-9:50", "CHEM 110 Tue Thu 11:00-12:15"])
        XCTAssertEqual(table.classes.map(\.room), ["SCI 101", "SCI 102"])
        let starts = read(row(["BIO 201", "MWF", "9:00 AM"], 100) + row(["CHEM 110", "TTh", "11:00 AM"], 140))
        XCTAssertEqual(summary(starts), ["BIO 201 Mon Wed Fri 9:00-?", "CHEM 110 Tue Thu 11:00-?"])
    }

    func testTwoClassesOnOneRow() {
        XCTAssertEqual(summary(list(["BIO 201 Mon 9:00-9:50 CHEM 110 Tue 11:00-12:15"])), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Tue 11:00-12:15"])
        XCTAssertEqual(summary(list(["Monday", "9:00-9:50 BIO 201 11:00-12:15 CHEM 110"])), ["BIO 201 Mon 9:00-9:50", "CHEM 110 Mon 11:00-12:15"])
        for names in [["BIO 201", "CHEM 110", "ENGL 102", "MATH 141"], ["Biology", "History", "Maths", "French"]] {
            let r = read([line("Mon", 20, 100), line("\(names[0]) 9:00-9:50", 120, 100), line("\(names[1]) 11:00-12:15", 400, 100),
                          line("Tue", 20, 150), line("\(names[2]) 9:00-9:50", 120, 150), line("\(names[3]) 11:00-12:15", 400, 150)])
            XCTAssertEqual(summary(r), ["\(names[0]) Mon 9:00-9:50", "\(names[1]) Mon 11:00-12:15", "\(names[2]) Tue 9:00-9:50", "\(names[3]) Tue 11:00-12:15"])
        }
    }

    func testDaysBeforeATitle() {
        XCTAssertEqual(summary(list(["Mon and Wed Biology 9-10am", "T and Th Maths 9-10am", "M to Th Art 1-2pm"])),
                       ["Biology Mon Wed 9:00-10:00", "Art Mon Tue Wed Thu 13:00-14:00", "Maths Tue Thu 9:00-10:00"])
    }

    func testADayOfARotationAboveItsClasses() {
        for texts in [["Day A", "BIO 201 9:00 - 9:50", "CHEM 110 10:00 - 10:50", "Day B", "ART 110 9:00 - 9:50"],
                      ["Day A", "9:00 - 9:50", "BIO 201", "10:00 - 10:50", "CHEM 110", "Day B", "9:00 - 9:50", "ART 110"]] {
            let r = list(texts)
            XCTAssertEqual(r.classes.map(\.name).sorted(), ["ART 110", "BIO 201", "CHEM 110"])
            XCTAssertEqual(r.classes.map(\.missing), Array(repeating: [.day, .howOften], count: 3), "\(texts)")
        }
    }

    // MARK: 6, 8 and 12. Calendars

    private func event(_ title: String, _ day: Int, _ hour: Int = 9, rule: CalendarEvent.Rule? = .weekly(1), movedFrom original: Date? = nil) -> CalendarEvent {
        let start = at(2027, 1, day, hour)
        return CalendarEvent(title: title, start: start, end: start.adding(minutes: 50), isDetached: original != nil, originalStart: original, rule: rule)
    }

    private func find(_ events: [CalendarEvent]) -> [CalendarCandidate] {
        CalendarRepetition.candidates(events, in: DateInterval(start: at(2027, 1, 4), end: at(2027, 1, 18)), calendar: newYork)
    }

    private func weekly(_ title: String) -> CalendarCandidate { find([event(title, 4), event(title, 11)])[0] }

    func testOnlyTitlesThatStartWithACourseCodeAreTicked() {
        for title in ["Counseling - SSB 210", "Therapy (SSB 210)", "Dr. Patel - MED 310", "Therapy: BIO 201", "Introduction to Biology (BIO 201)", "Lunch, SCI 101",
                      "Coffee | BIO 201", "AA meeting (HALL 210)"] {
            let c = weekly(title)
            XCTAssertFalse(c.looksLikeClass, title)
            XCTAssertEqual(c.titles, [title])
        }
        for title in ["Counseling - SSB 210", "Therapy (SSB 210)", "Dr. Patel - MED 310"] { XCTAssertEqual(weekly(title).name, title, "not the name of a room") }
        for title in ["BIO 201", "BIO 201 - Introduction to Biology", "Lecture BIO 201", "Lec: BIO 201", "Lab BIO 201", "Seminar - HIST 140", "ZOL 201 Invertebrates"] {
            XCTAssertTrue(weekly(title).looksLikeClass, title)
        }
    }

    /// The "code" is a room, a name or a group: private, and every week. Found by the lead.
    func testAppointmentsAreNotTicked() {
        for title in ["MED 310 appointment", "MED 310 appointment w/ Dr. Lee", "AA 101 meeting", "STEP 12 group", "COVID 19 test", "SSB 210 counseling",
                      "SSB 210 - Therapy", "HSC 104 follow-up visit", "BIO 201 advising"] {
            let c = weekly(title)
            XCTAssertFalse(c.looksLikeClass, title)
            XCTAssertEqual(c.name, title, "its own title, not a room")
        }
        for title in ["PSY 320 Group Dynamics", "MATH 401 Group Theory", "PSYC 410 Therapy Methods", "NURS 301 Clinic Rotation", "BIO 201 Session 1 Cells", "STAT 230 Testing Hypotheses"] {
            XCTAssertTrue(weekly(title).looksLikeClass, title)
        }
        // Beside the class itself, it doesn't take the class with it.
        let both = find([event("BIO 201", 4), event("BIO 201", 11), event("BIO 201 meeting", 6, 18), event("BIO 201 meeting", 13, 18)])
        XCTAssertEqual(both.map(\.looksLikeClass), [true, false])
    }

    func testTheEventsOwnTitlesAreKept() {
        let c = weekly("BIO 201 - Introduction to Biology")
        XCTAssertEqual([c.name, c.titles[0]], ["BIO 201", "BIO 201 - Introduction to Biology"])
        // Several under one tick: all of them can be shown.
        let topics = find([event("BIO 201: Cells", 4), event("BIO 201: Genes", 11), event("BIO 201: Cells", 6)])
        XCTAssertEqual(topics.map(\.titles), [["BIO 201: Cells", "BIO 201: Genes"]])
        // One that doesn't start with the code, in the same slot: apart, or not ticked for the others' sake.
        let apart = find([event("BIO 201", 4), event("Therapy (BIO 201)", 11)])
        XCTAssertEqual(apart.map(\.titles), [["BIO 201"], ["Therapy (BIO 201)"]])
        XCTAssertEqual(apart.map(\.looksLikeClass), [true, false])
        XCTAssertEqual(find([event("BIO 201", 4), event("Lunch (BIO 201)", 11)]).map(\.looksLikeClass), [false])
    }

    func testStudyingIsNotAClass() {
        for title in ["BIO 201 study", "BIO 201 tutor w/ Jo", "BIO 201 studying", "BIO 201 Study with Sam", "BIO 201 tutoring", "Study BIO 201", "BIO 201 w/ Jo", "BIO 201 - study time"] {
            XCTAssertFalse(weekly(title).looksLikeClass, title)
        }
        for title in ["BIO 201 Study of Life", "HIST 490 Independent Study", "BIO 201 with Dr. Vega", "BIO 201 Tutorial", "SOC 110 Social Studies"] {
            XCTAssertTrue(weekly(title).looksLikeClass, title)
        }
        // Beside the class itself, it is something else.
        let both = find([event("BIO 201", 4), event("BIO 201", 11), event("BIO 201 study", 6, 18), event("BIO 201 study", 13, 18)])
        XCTAssertEqual(both.map(\.looksLikeClass), [true, false])
        XCTAssertEqual(both[0].classes.map(\.weekdays), [[2]])
        // In a picture it's left out, with the reason.
        let r = read(header(["Mon", "Tue", "Wed"]) + cell(["BIO 201", "9:00 - 9:50"], 100, 200) + cell(["BIO 201 study", "18:00 - 18:50"], 300, 400))
        XCTAssertEqual(summary(r), ["BIO 201 Mon 9:00-9:50"])
        XCTAssertEqual(r.leftOut.count, 1)
    }

    func testOnlyAMovedClassSaysThatItsSeriesIsMissing() {
        let alone = find([event("BIO 201", 12, 13, movedFrom: at(2027, 1, 11, 9))])[0].classes[0]
        XCTAssertTrue(alone.notes.contains(.seriesNotSeen))
        XCTAssertFalse(ImportNote.seriesNotSeen.message.isEmpty)
        let withSeries = find([event("BIO 201", 4), event("BIO 201", 12, 13, movedFrom: at(2027, 1, 11, 9))])[0].classes
        XCTAssertEqual(withSeries.flatMap(\.notes), [])
    }
}
