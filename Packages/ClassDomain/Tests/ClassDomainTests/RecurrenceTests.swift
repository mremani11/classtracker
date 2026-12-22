import XCTest
@testable import ClassDomain

/// Timetable recurrence (stage 7): weekly, every 2 weeks from an anchor week, or exact dates.
final class RecurrenceTests: XCTestCase {
    private func day(_ y: Int, _ m: Int, _ d: Int, _ cal: Calendar = newYork) -> Date { at(y, m, d, 0, 0, cal) }

    func testCalendarDayRoundTripsThroughACalendar() {
        let d = CalendarDay(year: 2027, month: 1, day: 4)
        XCTAssertEqual(d.date(in: newYork), day(2027, 1, 4))
        XCTAssertEqual(CalendarDay(at(2027, 1, 4, 23, 59), calendar: newYork), d)
        XCTAssertLessThan(CalendarDay(year: 2026, month: 12, day: 31), d)
        XCTAssertEqual(d.weekday(in: newYork), 2, "4 Jan 2027 is a Monday")
    }

    func testCalendarDaysAreGregorianWhateverThePhonesCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = newYork.timeZone
        let d = CalendarDay(at(2027, 1, 14, 10), calendar: buddhist)
        XCTAssertEqual(d, CalendarDay(year: 2027, month: 1, day: 14))
        XCTAssertEqual(d.date(in: buddhist), day(2027, 1, 14))
    }

    func testWeeklyMeetsEveryWeek() {
        for week in 0..<10 {
            XCTAssertTrue(MeetingRecurrence.weekly.includes(day(2026, 12, 15).addingTimeInterval(Double(week) * 7 * 86_400),
                                                            calendar: newYork))
        }
    }

    func testEveryTwoWeeksAlternatesAcrossTheYearBoundary() {
        // Anchor: the week of Tue 15 Dec 2026 is an "on" week.
        let r = MeetingRecurrence.everyTwoWeeks(anchor: CalendarDay(year: 2026, month: 12, day: 15))
        XCTAssertTrue(r.includes(day(2026, 12, 15), calendar: newYork))
        XCTAssertTrue(r.includes(day(2026, 12, 14), calendar: newYork), "any day of the anchor week")
        XCTAssertTrue(r.includes(day(2026, 12, 20), calendar: newYork), "Sunday still belongs to the anchor week")
        XCTAssertFalse(r.includes(day(2026, 12, 22), calendar: newYork))
        XCTAssertTrue(r.includes(day(2026, 12, 29), calendar: newYork))
        XCTAssertFalse(r.includes(day(2027, 1, 5), calendar: newYork), "ISO week 1 of 2027 is an off week")
        XCTAssertTrue(r.includes(day(2027, 1, 12), calendar: newYork))
        // Before the anchor too.
        XCTAssertFalse(r.includes(day(2026, 12, 8), calendar: newYork))
        XCTAssertTrue(r.includes(day(2026, 12, 1), calendar: newYork))
    }

    func testEveryTwoWeeksKeepsItsParityAcrossDST() {
        // US clocks spring forward on Sun 14 Mar 2027 and fall back on Sun 1 Nov 2026.
        let r = MeetingRecurrence.everyTwoWeeks(anchor: CalendarDay(year: 2027, month: 3, day: 2))
        XCTAssertTrue(r.includes(day(2027, 3, 2), calendar: newYork))
        XCTAssertFalse(r.includes(day(2027, 3, 9), calendar: newYork))
        XCTAssertTrue(r.includes(day(2027, 3, 16), calendar: newYork), "the week after the DST change")
        XCTAssertFalse(r.includes(day(2027, 3, 23), calendar: newYork))
        XCTAssertTrue(r.includes(at(2027, 3, 16, 23, 30), calendar: newYork))
        let fall = MeetingRecurrence.everyTwoWeeks(anchor: CalendarDay(year: 2026, month: 10, day: 27))
        XCTAssertTrue(fall.includes(day(2026, 11, 10), calendar: newYork))
        XCTAssertFalse(fall.includes(day(2026, 11, 3), calendar: newYork))
        // Europe changes on a different Sunday: same answers in Amsterdam's calendar.
        let eu = MeetingRecurrence.everyTwoWeeks(anchor: CalendarDay(year: 2027, month: 3, day: 23))
        XCTAssertTrue(eu.includes(day(2027, 4, 6, amsterdam), calendar: amsterdam))
        XCTAssertFalse(eu.includes(day(2027, 3, 30, amsterdam), calendar: amsterdam))
    }

    func testExactDatesMeetOnlyOnThoseDays() {
        let r = MeetingRecurrence.dates([CalendarDay(year: 2027, month: 1, day: 14),
                                         CalendarDay(year: 2027, month: 2, day: 4)])
        XCTAssertTrue(r.includes(day(2027, 1, 14), calendar: newYork))
        XCTAssertTrue(r.includes(at(2027, 2, 4, 15, 30), calendar: newYork))
        XCTAssertFalse(r.includes(day(2027, 1, 21), calendar: newYork))
        XCTAssertFalse(r.includes(day(2027, 1, 13), calendar: newYork))
        XCTAssertEqual(r.dateWeekdays(calendar: newYork), [5], "both are Thursdays")
        XCTAssertNil(MeetingRecurrence.weekly.dateWeekdays(calendar: newYork))
    }

    func testDatesAreSortedAndUnique() {
        let r = MeetingRecurrence.exactDates([CalendarDay(year: 2027, month: 2, day: 4),
                                              CalendarDay(year: 2027, month: 1, day: 14),
                                              CalendarDay(year: 2027, month: 2, day: 4)])
        XCTAssertEqual(r, .dates([CalendarDay(year: 2027, month: 1, day: 14), CalendarDay(year: 2027, month: 2, day: 4)]))
    }

    func testRoundTripsAsJSON() throws {
        let all: [MeetingRecurrence] = [
            .weekly,
            .everyTwoWeeks(anchor: CalendarDay(year: 2026, month: 12, day: 15)),
            .dates([CalendarDay(year: 2027, month: 1, day: 14)]),
        ]
        for r in all {
            let data = try JSONEncoder().encode(r)
            XCTAssertEqual(try JSONDecoder().decode(MeetingRecurrence.self, from: data), r)
        }
    }

    func testOldOrUnknownJSONDecodesAsWeekly() throws {
        // A meeting saved before recurrence existed has no field at all: nil means weekly.
        struct OldMeeting: Codable { var id: String; var recurrence: MeetingRecurrence? }
        let old = try JSONDecoder().decode(OldMeeting.self, from: Data(#"{"id":"bio#r0#d3"}"#.utf8))
        XCTAssertNil(old.recurrence)
        XCTAssertEqual(MeetingRecurrence.resolved(old.recurrence), .weekly)
        // A kind written by a newer app.
        let unknown = try JSONDecoder().decode(MeetingRecurrence.self, from: Data(#"{"kind":"monthly"}"#.utf8))
        XCTAssertEqual(unknown, .weekly)
        // Damaged details never take the whole saved schedule down with them.
        for json in [#"{"kind":"everyTwoWeeks"}"#, #"{"kind":"dates","dates":"soon"}"#] {
            XCTAssertEqual(try JSONDecoder().decode(MeetingRecurrence.self, from: Data(json.utf8)), .weekly, json)
        }
    }
}
