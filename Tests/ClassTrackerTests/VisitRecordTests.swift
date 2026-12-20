import XCTest
@testable import ClassTracker

final class VisitRecordTests: XCTestCase {
    /// 2026-01-13 10:00 UTC plus `minutes`.
    private func t(_ minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_768_298_400 + minutes * 60)
    }

    /// A 10:00 to 10:50 class.
    private func record(_ intervals: [(Double, Double)]) -> VisitRecord {
        var rec = VisitRecord(occurrenceID: "bio:20260113", meetingID: "bio",
                              scheduledStart: t(0), scheduledEnd: t(50))
        rec.intervals = intervals.map { PresenceInterval(start: t($0.0), end: t($0.1)) }
        return rec
    }

    func testSpecExample() {
        // 10:05 to 10:50 in a 10:00 to 10:50 class = 45 of 50 minutes, attended.
        let rec = record([(5, 50)])
        XCTAssertEqual(rec.classMinutes, 50)
        XCTAssertEqual(rec.minutesPresent, 45)
        XCTAssertTrue(rec.attended)
    }

    func testGraceWindowsCountButNothingBeyond() {
        // 09:30 to 11:30: only 09:50 to 10:55 counts (10 before, 5 after) = 65 minutes.
        XCTAssertEqual(record([(-30, 90)]).minutesPresent, 65)
        // Wholly before the window or wholly after it counts nothing.
        XCTAssertEqual(record([(-40, -15)]).minutesPresent, 0)
        XCTAssertEqual(record([(56, 80)]).minutesPresent, 0)
    }

    func testSeveralIntervalsAddUp() {
        XCTAssertEqual(record([(0, 10), (20, 35)]).minutesPresent, 25)
    }

    func testHalfRule() {
        XCTAssertTrue(record([(0, 25)]).attended, "exactly half counts")
        XCTAssertFalse(record([(0, 24)]).attended, "just under half does not")
        XCTAssertFalse(record([]).attended)
    }

    func testCodableRoundTrip() throws {
        var rec = record([(5, 50)])
        rec.usedSimulatedLocation = true
        rec.status = .verified
        let decoded = try JSONDecoder().decode(VisitRecord.self, from: JSONEncoder().encode(rec))
        XCTAssertEqual(decoded, rec)
    }
}
