import XCTest
import ClassDomain

/// Class times on the days the clocks change. New York 2026: 8 March at 2:00 (to 3:00) and 1 November at
/// 2:00 (back to 1:00). Cairo 2026: 24 April at midnight (to 1:00, so that day has no midnight) and the end
/// of 29 October (24:00 back to 23:00).
final class ClassTimeTests: XCTestCase {
    private let cairo = makeCalendar("Africa/Cairo")

    /// "2026-11-01 09:00 -0500 to 2026-11-01 09:50 -0500"
    private func session(_ month: Int, _ day: Int, _ start: Int, _ end: Int, _ calendar: Calendar) -> String {
        // Midday, so the day is right whatever happens at midnight.
        guard let s = ClassTime.session(on: at(2026, month, day, 12, 0, calendar), startMinute: start, endMinute: end,
                                        calendar: calendar) else { return "nil" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "MM-dd HH:mm Z"
        return "\(f.string(from: s.start)) to \(f.string(from: s.end))"
    }

    func testAnOrdinaryDay() {
        XCTAssertEqual(session(1, 13, 540, 590, newYork), "01-13 09:00 -0500 to 01-13 09:50 -0500")
        XCTAssertEqual(session(1, 13, 540, 590, cairo), "01-13 09:00 +0200 to 01-13 09:50 +0200")
        XCTAssertEqual(session(1, 13, 0, 1, newYork), "01-13 00:00 -0500 to 01-13 00:01 -0500")
    }

    func testNineIsNineOnTheDayTheClocksChange() {
        XCTAssertEqual(session(3, 8, 540, 590, newYork), "03-08 09:00 -0400 to 03-08 09:50 -0400")
        XCTAssertEqual(session(11, 1, 540, 590, newYork), "11-01 09:00 -0500 to 11-01 09:50 -0500")
        XCTAssertEqual(session(4, 24, 540, 590, cairo), "04-24 09:00 +0300 to 04-24 09:50 +0300")
        XCTAssertEqual(session(10, 29, 540, 590, cairo), "10-29 09:00 +0300 to 10-29 09:50 +0300")
        XCTAssertEqual(session(10, 30, 540, 590, cairo), "10-30 09:00 +0200 to 10-30 09:50 +0200")
        // The day after and the day before.
        XCTAssertEqual(session(3, 7, 540, 590, newYork), "03-07 09:00 -0500 to 03-07 09:50 -0500")
        XCTAssertEqual(session(11, 2, 540, 590, newYork), "11-02 09:00 -0500 to 11-02 09:50 -0500")
        XCTAssertEqual(session(4, 23, 540, 590, cairo), "04-23 09:00 +0200 to 04-23 09:50 +0200")
    }

    func testATimeThatComesTwiceIsTheFirst() {
        XCTAssertEqual(session(11, 1, 70, 110, newYork), "11-01 01:10 -0400 to 11-01 01:50 -0400")
        XCTAssertEqual(session(11, 1, 30, 90, newYork), "11-01 00:30 -0400 to 11-01 01:30 -0400")
        XCTAssertEqual(session(11, 1, 90, 150, newYork), "11-01 01:30 -0400 to 11-01 02:30 -0500", "by the clock")
        XCTAssertEqual(session(10, 29, 1380, 1420, cairo), "10-29 23:00 +0300 to 10-29 23:40 +0300")
        XCTAssertEqual(session(10, 29, 1320, 1390, cairo), "10-29 22:00 +0300 to 10-29 23:10 +0300")
    }

    func testATimeThatIsSkippedKeepsTheLength() {
        XCTAssertEqual(session(3, 8, 150, 200, newYork), "03-08 03:00 -0400 to 03-08 03:50 -0400", "2:30 to 3:20")
        XCTAssertEqual(session(3, 8, 125, 175, newYork), "03-08 03:00 -0400 to 03-08 03:50 -0400", "2:05 to 2:55")
        XCTAssertEqual(session(3, 8, 90, 140, newYork), "03-08 01:30 -0500 to 03-08 03:20 -0400", "1:30 to 2:20")
        XCTAssertEqual(session(4, 24, 30, 80, cairo), "04-24 01:00 +0300 to 04-24 01:50 +0300", "0:30 to 1:20")
        XCTAssertEqual(session(4, 24, 0, 50, cairo), "04-24 01:00 +0300 to 04-24 01:50 +0300", "there is no midnight")
    }

    func testAnEndPastMidnight() {
        XCTAssertEqual(session(1, 13, 1380, 1440, newYork), "01-13 23:00 -0500 to 01-14 00:00 -0500")
        XCTAssertEqual(session(1, 13, 1410, 1530, newYork), "01-13 23:30 -0500 to 01-14 01:30 -0500")
        // Over the change itself: midnight doesn't exist, 1:30 does.
        XCTAssertEqual(session(4, 23, 1380, 1440, cairo), "04-23 23:00 +0200 to 04-24 01:00 +0300")
        XCTAssertEqual(session(4, 23, 1380, 1530, cairo), "04-23 23:00 +0200 to 04-24 01:30 +0300")
        XCTAssertEqual(session(3, 7, 1380, 1590, newYork), "03-07 23:00 -0500 to 03-08 03:30 -0400", "23:00 to 2:30")
        XCTAssertEqual(session(10, 29, 1380, 1470, cairo), "10-29 23:00 +0300 to 10-30 00:30 +0200")
        XCTAssertEqual(session(12, 31, 1380, 1500, newYork), "12-31 23:00 -0500 to 01-01 01:00 -0500")
    }

    func testEveryHalfHourOfAYear() {
        // Whatever the zone does, a class has its length or, across a change, one hour more or less, and
        // starts at its own time on its own day unless that time doesn't exist.
        for calendar in [newYork, cairo] {
            var skipped = 0
            for offset in 0..<365 {
                let day = calendar.date(byAdding: .day, value: offset, to: at(2026, 1, 1, 12, 0, calendar))!
                for minute in stride(from: 0, to: 1440, by: 30) {
                    guard let s = ClassTime.session(on: day, startMinute: minute, endMinute: minute + 50, calendar: calendar)
                    else { return XCTFail("\(day) \(minute)") }
                    XCTAssertTrue(calendar.isDate(s.start, inSameDayAs: day), "\(s.start)")
                    XCTAssertTrue([50, 110].contains(s.end.timeIntervalSince(s.start) / 60), "\(s)")
                    if ClassTime.minute(of: s.start, calendar: calendar) != minute { skipped += 1 }
                }
            }
            XCTAssertEqual(skipped, 2, "one hour a year, \(calendar.timeZone.identifier)")
        }
    }

    func testMinuteOnTheClock() {
        XCTAssertEqual(ClassTime.minute(of: at(2026, 1, 13, 9, 5), calendar: newYork), 545)
        XCTAssertEqual(ClassTime.minute(of: at(2026, 3, 8, 9), calendar: newYork), 540)
        XCTAssertEqual(ClassTime.minute(of: at(2026, 11, 1, 9), calendar: newYork), 540)
        XCTAssertEqual(ClassTime.minute(of: at(2026, 4, 24, 9, 0, cairo), calendar: cairo), 540)
    }
}
