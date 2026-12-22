import XCTest
@testable import ClassTracker

final class ScheduleTests: XCTestCase {
    /// Fixed calendar so results do not depend on the CI machine's time zone.
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, in cal: Calendar? = nil) -> Date {
        let cal = cal ?? calendar
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// Bio 101, Tuesdays 10:00 to 10:50, term Tue 2026-01-06 ... Tue 2026-03-31.
    private func bioSchedule(cal: Calendar? = nil) -> Schedule {
        let meeting = ClassMeeting(id: "bio", className: "Bio 101", placeID: "sci", weekday: 3,
                                   startMinute: 600, endMinute: 650,
                                   termStart: date(2026, 1, 6, in: cal), termEnd: date(2026, 3, 31, in: cal))
        let place = WatchedPlace(id: "sci", name: "Science", kind: .building,
                                 latitude: 40.0, longitude: -75.0, radius: 150)
        return Schedule(places: [place], meetings: [meeting])
    }

    func testOccurrenceOnMatchingWeekday() {
        let occs = bioSchedule().occurrences(on: date(2026, 1, 13, 8), calendar: calendar)   // a Tuesday
        XCTAssertEqual(occs.count, 1)
        XCTAssertEqual(occs.first?.start, date(2026, 1, 13, 10, 0))
        XCTAssertEqual(occs.first?.end, date(2026, 1, 13, 10, 50))
        XCTAssertEqual(occs.first?.meeting.className, "Bio 101")
    }

    func testNoOccurrenceOnOtherWeekdays() {
        let schedule = bioSchedule()
        for day in [11, 12, 14, 15, 16, 17] {   // Sun, Mon, Wed ... Sat
            XCTAssertTrue(schedule.occurrences(on: date(2026, 1, day, 12), calendar: calendar).isEmpty, "day \(day)")
        }
    }

    func testTermBounds() {
        let schedule = bioSchedule()
        XCTAssertTrue(schedule.occurrences(on: date(2025, 12, 30, 12), calendar: calendar).isEmpty, "Tuesday before term")
        XCTAssertEqual(schedule.occurrences(on: date(2026, 1, 6, 12), calendar: calendar).count, 1, "first day of term")
        XCTAssertEqual(schedule.occurrences(on: date(2026, 3, 31, 12), calendar: calendar).count, 1, "last day of term")
        XCTAssertTrue(schedule.occurrences(on: date(2026, 4, 7, 12), calendar: calendar).isEmpty, "Tuesday after term")
    }

    /// 9:00 is 9:00 on the clock, also on the day the clocks change (the times themselves: `ClassTimeTests`).
    func testNineOClockOnTheDaysTheClocksChange() {
        for (zone, days) in [("America/New_York", [(3, 8), (11, 1)]), ("Africa/Cairo", [(4, 24), (10, 29), (10, 30)])] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            for (month, day) in days {
                let noon = date(2026, month, day, 12, in: cal)
                let meeting = ClassMeeting(id: "bio", className: "Bio 101", placeID: "sci", weekday: cal.component(.weekday, from: noon),
                                           startMinute: 540, endMinute: 590, termStart: date(2026, 1, 1, 12, in: cal),
                                           termEnd: date(2026, 12, 31, 12, in: cal))
                let occs = Schedule(meetings: [meeting]).occurrences(on: noon, calendar: cal)
                XCTAssertEqual(occs.map(\.start), [date(2026, month, day, 9, in: cal)], "\(zone) \(month)/\(day)")
                XCTAssertEqual(occs.map(\.end), [date(2026, month, day, 9, 50, in: cal)], "\(zone) \(month)/\(day)")
            }
        }
    }

    func testAClassPastMidnight() {
        var late = bioSchedule()
        (late.meetings[0].startMinute, late.meetings[0].endMinute) = (1410, 1470)
        let occs = late.occurrences(on: date(2026, 1, 13), calendar: calendar)
        XCTAssertEqual(occs.map(\.start), [date(2026, 1, 13, 23, 30)])
        XCTAssertEqual(occs.map(\.end), [date(2026, 1, 14, 0, 30)])
    }

    func testOccurrencesOverSeveralDays() {
        let occs = bioSchedule().occurrences(from: date(2026, 1, 12, 9), days: 14, calendar: calendar)
        XCTAssertEqual(occs.map(\.start), [date(2026, 1, 13, 10), date(2026, 1, 20, 10)])
    }

    func testGraceWindows() {
        let occ = bioSchedule().occurrences(on: date(2026, 1, 13), calendar: calendar)[0]
        XCTAssertEqual(occ.watchStart, date(2026, 1, 13, 9, 50), "10 minutes before start")
        XCTAssertEqual(occ.watchEnd, date(2026, 1, 13, 10, 55), "5 minutes after end")
        XCTAssertEqual(occ.halfwayPoint, date(2026, 1, 13, 10, 25))
    }

    /// `currentOccurrence` uses the device calendar, so build the dates with it too.
    func testCurrentOccurrenceRespectsGraceWindows() {
        let cal = Calendar.current
        let schedule = bioSchedule(cal: cal)
        XCTAssertNil(schedule.currentOccurrence(at: date(2026, 1, 13, 9, 49, in: cal)))
        XCTAssertNotNil(schedule.currentOccurrence(at: date(2026, 1, 13, 9, 50, in: cal)))
        XCTAssertNotNil(schedule.currentOccurrence(at: date(2026, 1, 13, 10, 30, in: cal)))
        XCTAssertNotNil(schedule.currentOccurrence(at: date(2026, 1, 13, 10, 55, in: cal)))
        XCTAssertNil(schedule.currentOccurrence(at: date(2026, 1, 13, 10, 56, in: cal)))
    }

    func testUpcomingOccurrenceWithinApproachWindow() {
        let cal = Calendar.current
        let schedule = bioSchedule(cal: cal)
        XCTAssertNotNil(schedule.upcomingOccurrence(within: 45 * 60, at: date(2026, 1, 13, 9, 20, in: cal)))
        XCTAssertNil(schedule.upcomingOccurrence(within: 45 * 60, at: date(2026, 1, 13, 9, 10, in: cal)))
        XCTAssertNil(schedule.upcomingOccurrence(within: 45 * 60, at: date(2026, 1, 13, 10, 5, in: cal)), "already started")
    }

    func testOccurrenceIDIsStablePerMeetingAndDay() {
        let occ = bioSchedule().occurrences(on: date(2026, 1, 13), calendar: calendar)[0]
        XCTAssertTrue(occ.id.hasPrefix("bio:2026011"), occ.id)
    }
}
