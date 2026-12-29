import XCTest
@testable import ClassDomain

/// A class the app never finished tracking (decision D40).
final class UnfinishedClassTests: XCTestCase {
    private let monday = CalendarDay(year: 2027, month: 1, day: 4)
    private let start = at(2027, 1, 4, 10)
    private var end: Date { start.adding(minutes: 50) }

    /// Seen in these minutes after the start.
    private func result(_ seen: [(Double, Double)], start: Date? = nil, minutes: Double = 50, day: CalendarDay? = nil, readings: [Double] = [],
                        partUnwatched: Bool = false, inTimetable: Bool = true, off: Bool = false, at now: Date = later) -> SessionStatus? {
        let start = start ?? self.start
        var coverage = ReadingCoverage()
        for minute in readings { coverage.add(start.adding(minutes: minute), classStart: start) }
        return UnfinishedClass.result(day: day ?? monday, scheduledStart: start, scheduledEnd: start.adding(minutes: minutes),
                                      intervals: seen.map { PresenceInterval(start: start.adding(minutes: $0.0), end: start.adding(minutes: $0.1)) },
                                      coverage: coverage, partUnwatched: partUnwatched, isInTimetable: inTimetable, isOff: off, at: now)
    }

    func testHalfOfTheClassCountsAndJustUnderDoesNot() {
        XCTAssertEqual(result([(0, 25)]), .verified)
        XCTAssertEqual(result([(0, 24.9)]), .unverified)
        XCTAssertEqual(result([(0, 38)], minutes: 75), .verified)
        XCTAssertEqual(result([(0, 37)], minutes: 75), .unverified)
    }

    /// The score reaches the same verdict from what is saved: attended, or Unsure and then Missed.
    func testTheScoreAgrees() {
        XCTAssertEqual(session(start, present: 25, status: result([(0, 25)])!).scoringState(at: later), .counted(attended: true))
        let under = session(start, present: 24, status: result([(0, 24)])!)
        XCTAssertEqual(under.scoringState(at: end.adding(hours: 23.9)), .pending)
        XCTAssertEqual(under.scoringState(at: end.adding(hours: 24)), .counted(attended: false))
        XCTAssertEqual(session(start, present: 24, status: .unverified, note: "Phone died").scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(session(start, present: 24, status: .unverified, photoID: "p").scoringState(at: later), .counted(attended: true))
    }

    func testClosedHalfwayAndOpenedAgainAddsUpWhatWasSeen() {
        XCTAssertEqual(result([(0, 10), (30, 45)]), .verified, "10 + 15")
        XCTAssertEqual(result([(0, 10), (30, 44)]), .unverified, "the gap isn't filled in")
        XCTAssertEqual(result([(0, 20), (10, 24)]), .unverified, "nothing is counted twice")
    }

    func testNoLocationMeansTheOrdinaryRule() {
        XCTAssertEqual(result([]), .unverified)
    }

    func testMissedOnlyWhenTheWholeClassWasWatched() {
        let whole = Array(stride(from: 0.0, through: 50, by: 5))
        XCTAssertEqual(result([], readings: whole), .missed)
        XCTAssertEqual(result([(0, 10)], readings: whole), .missed)
        XCTAssertEqual(result([], readings: Array(whole.prefix(5))), .unverified, "closed halfway")
        XCTAssertEqual(result([], readings: whole, partUnwatched: true), .unverified)
        XCTAssertEqual(result([(20, 50)], partUnwatched: true), .verified)
    }

    func testAClassOverMidnightBelongsToTheDayItStarts() {
        let sunday = at(2026, 12, 27, 23, 30), monday = at(2026, 12, 28, 23, 30)
        XCTAssertNil(result([(0, 60)], start: sunday, minutes: 60, day: CalendarDay(year: 2026, month: 12, day: 27)), "a week that was over")
        XCTAssertEqual(result([(0, 30)], start: monday, minutes: 60, day: CalendarDay(year: 2026, month: 12, day: 28)), .verified)
        XCTAssertEqual(result([(31, 60)], start: monday, minutes: 60, day: CalendarDay(year: 2026, month: 12, day: 28)), .unverified)
    }

    func testAWeekThatIsPastCountsToo() {
        let monthLater = start.adding(hours: 24 * 30)
        XCTAssertEqual(result([(0, 25)], at: monthLater), .verified)
        let missed = session(start, present: 5, status: result([(0, 5)], at: monthLater)!)
        XCTAssertEqual(missed.scoringState(at: monthLater), .counted(attended: false))
    }

    /// The week of a class goes by the day in its id, not by where the phone is when the app opens.
    func testATripToAnotherTimeZoneChangesNothing() {
        let late = at(2026, 12, 27, 20)
        XCTAssertEqual(CalendarDay(late, calendar: amsterdam), UnfinishedClass.since, "already Monday there")
        XCTAssertNil(result([(0, 50)], start: late, day: CalendarDay(late, calendar: newYork)))
    }

    func testNothingBeforeTheClassIsReallyOver() {
        XCTAssertNil(result([(0, 50)], at: end.adding(minutes: 5)), "its photo can still be taken")
        XCTAssertEqual(result([(0, 50)], at: end.adding(minutes: 5.1)), .verified)
    }

    func testOffAndDeletedClassesAreNeverAMiss() {
        XCTAssertNil(result([(0, 50)], off: true))
        XCTAssertNil(result([(0, 10)], inTimetable: false))
        XCTAssertEqual(result([(0, 25)], inTimetable: false), .verified, "I was there")
    }

    /// iOS closed the app during class and opens it again when I leave the building.
    func testLeavingTheBuildingFillsInTheMinutesSinceTheLastSighting() {
        func until(_ leaving: Double, seen: Double = 10, outside: Double? = nil) -> Date? {
            UnfinishedClass.presentUntil(leaving: start.adding(minutes: leaving), lastSeen: start.adding(minutes: seen),
                                         outsideSince: outside.map { start.adding(minutes: $0) }, scheduledEnd: end)
        }
        XCTAssertEqual(until(52), start.adding(minutes: 52))
        XCTAssertEqual(until(20), start.adding(minutes: 20), "left early: no more than that")
        XCTAssertEqual(until(52, outside: 30), start.adding(minutes: 30), "already gone by then")
        XCTAssertEqual(until(110), start.adding(minutes: 110))
        XCTAssertNil(until(111), "too long after to say anything")
        XCTAssertNil(until(5), "from before the last sighting")
    }
}
