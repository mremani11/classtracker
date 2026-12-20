import XCTest
import ClassDomain

final class AttendanceTests: XCTestCase {
    let start = at(2026, 12, 14, 10, 0)  // Monday 10:00 New York
    var end: Date { at(2026, 12, 14, 10, 50) }

    private func minutes(_ intervals: [(Date, Date)], openSince: Date? = nil) -> Int {
        Attendance.minutesPresent(intervals: intervals.map { PresenceInterval(start: $0.0, end: $0.1) },
                                  openSince: openSince, scheduledStart: start, scheduledEnd: end)
    }

    // MARK: Spec example

    func testSpecExample_10_05_to_10_50_is_45_of_50_ninety_percent_attended() {
        let m = minutes([(at(2026, 12, 14, 10, 5), at(2026, 12, 14, 10, 50))])
        XCTAssertEqual(m, 45)
        XCTAssertEqual(Attendance.presencePercent(minutesPresent: m, scheduledMinutes: 50), 90, accuracy: 1e-9)
        XCTAssertTrue(Attendance.isAttended(minutesPresent: m, scheduledMinutes: 50))

        let s = session(start, present: m)
        XCTAssertEqual(s.scheduledMinutes, 50)
        XCTAssertEqual(s.presencePercent, 90, accuracy: 1e-9)
        XCTAssertEqual(s.scoringState(at: later), .counted(attended: true))
    }

    // MARK: Half rule

    func testHalfRuleExactBoundary() {
        XCTAssertTrue(Attendance.isAttended(minutesPresent: 25, scheduledMinutes: 50))
        XCTAssertFalse(Attendance.isAttended(minutesPresent: 24, scheduledMinutes: 50))
        // Odd lengths: half of 75 is 37.5, so 38 attends and 37 does not.
        XCTAssertTrue(Attendance.isAttended(minutesPresent: 38, scheduledMinutes: 75))
        XCTAssertFalse(Attendance.isAttended(minutesPresent: 37, scheduledMinutes: 75))
        XCTAssertFalse(Attendance.isAttended(minutesPresent: 0, scheduledMinutes: 0))
    }

    func testHalfRuleThroughSummaries() {
        XCTAssertEqual(session(start, present: 25).scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(session(start, present: 24).scoringState(at: later), .counted(attended: false))
    }

    func testPresencePercentIsCappedAt100() {
        XCTAssertEqual(Attendance.presencePercent(minutesPresent: 65, scheduledMinutes: 50), 100)
        XCTAssertEqual(Attendance.presencePercent(minutesPresent: 0, scheduledMinutes: 50), 0)
        XCTAssertEqual(Attendance.presencePercent(minutesPresent: 10, scheduledMinutes: 0), 0)
        XCTAssertEqual(session(start, present: 65).presencePercent, 100)
    }

    // MARK: Grace windows

    func testGraceWindowBounds() {
        let w = Attendance.graceWindow(scheduledStart: start, scheduledEnd: end)
        XCTAssertEqual(w.start, at(2026, 12, 14, 9, 50))
        XCTAssertEqual(w.end, at(2026, 12, 14, 10, 55))
    }

    func testArrivingAt_9_52_countsFrom_9_52() {
        XCTAssertEqual(minutes([(at(2026, 12, 14, 9, 52), end)]), 58)
    }

    func testArrivingBeforeGraceIsClippedAt_9_50() {
        XCTAssertEqual(minutes([(at(2026, 12, 14, 9, 30), end)]), 60)
    }

    func testMinutesAfterEndPlusFiveDoNotCount() {
        XCTAssertEqual(minutes([(start, at(2026, 12, 14, 10, 55))]), 55)
        XCTAssertEqual(minutes([(start, at(2026, 12, 14, 11, 30))]), 55)
        XCTAssertEqual(minutes([(at(2026, 12, 14, 10, 56), at(2026, 12, 14, 11, 30))]), 0)
        XCTAssertEqual(minutes([(at(2026, 12, 14, 9, 0), at(2026, 12, 14, 9, 49))]), 0)
    }

    func testAllMinutesInGraceCountTowardHours() {
        // 9:50 to 10:55 = 65 minutes, more than the 50 scheduled.
        XCTAssertEqual(minutes([(at(2026, 12, 14, 9, 0), at(2026, 12, 14, 12, 0))]), 65)
    }

    func testSeveralIntervalsAreSummedAndOverlapsMerged() {
        // Left for 10 minutes in the middle.
        XCTAssertEqual(minutes([(start, at(2026, 12, 14, 10, 20)), (at(2026, 12, 14, 10, 30), end)]), 40)
        // Overlapping readings are not double-counted.
        XCTAssertEqual(minutes([(start, at(2026, 12, 14, 10, 30)), (at(2026, 12, 14, 10, 20), end)]), 50)
        XCTAssertEqual(minutes([(start, end), (start, end)]), 50)
    }

    func testPartialMinutesAreFloored() {
        XCTAssertEqual(minutes([(start, start.adding(minutes: 24.99))]), 24)
    }

    // MARK: Estimated capping

    func testEstimatedIsCappedAtScheduledEndNotGraceEnd() {
        XCTAssertEqual(minutes([], openSince: at(2026, 12, 14, 10, 3)), 47)
        XCTAssertEqual(minutes([], openSince: at(2026, 12, 14, 9, 40)), 60) // clipped at 9:50
        XCTAssertEqual(minutes([], openSince: at(2026, 12, 14, 10, 51)), 0)
    }

    func testEstimatedOpenStretchMergesWithClosedOnes() {
        // Seen 9:55–10:10, then back at 10:05 and never seen leaving.
        XCTAssertEqual(minutes([(at(2026, 12, 14, 9, 55), at(2026, 12, 14, 10, 10))],
                               openSince: at(2026, 12, 14, 10, 5)), 55)
    }

    func testEstimatedAttendanceDecidedByMinutes() {
        XCTAssertEqual(session(start, present: 47, status: .estimated).scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(session(start, present: 20, status: .estimated).scoringState(at: later), .counted(attended: false))
    }

    // MARK: Late check-in

    func testLateCheckInIsDecidedByMinutesLikeAnyOtherSession() {
        XCTAssertEqual(session(start, present: 30, status: .lateCheckIn).scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(session(start, present: 20, status: .lateCheckIn).scoringState(at: later), .counted(attended: false))
    }

    func testTrackerMissedIsNeverAttended() {
        XCTAssertEqual(session(start, present: 40, status: .missed).scoringState(at: later), .counted(attended: false))
    }

    // MARK: 48 h Unverified → Missed

    func testUnverifiedIsPendingUntil48hThenMissed() {
        let s = session(start, present: 0, status: .unverified)
        let justBefore = end.adding(hours: 47).adding(minutes: 59)
        XCTAssertTrue(s.isPending(at: justBefore))
        XCTAssertEqual(s.scoringState(at: justBefore), .pending)
        XCTAssertEqual(s.effectiveStatus(at: justBefore), .unverified)

        let deadline = end.adding(hours: 48)
        XCTAssertEqual(s.unverifiedDeadline, deadline)
        XCTAssertFalse(s.isPending(at: deadline))
        XCTAssertEqual(s.scoringState(at: deadline), .counted(attended: false))
        XCTAssertEqual(s.effectiveStatus(at: deadline), .missed)

        XCTAssertEqual(s.scoringState(at: end.adding(minutes: 1)), .pending)
    }

    func testOnlyUnresolvedUnverifiedTurnsMissed() {
        for status in [SessionStatus.verified, .estimated, .lateCheckIn] {
            let s = session(start, present: 0, status: status)
            XCTAssertEqual(s.effectiveStatus(at: later), status)
            XCTAssertFalse(s.isPending(at: start))
        }
    }

    func testResolvedUnverifiedCountsAtOnceByMinutes() {
        let resolved = session(start, present: 50, status: .unverified, note: "Phone died, I was there")
        XCTAssertTrue(resolved.isResolved)
        XCTAssertFalse(resolved.isPending(at: end))
        XCTAssertEqual(resolved.scoringState(at: end), .counted(attended: true))
        XCTAssertEqual(resolved.effectiveStatus(at: later), .unverified)

        let withPhoto = session(start, present: 50, status: .unverified, photoID: "p1")
        XCTAssertEqual(withPhoto.scoringState(at: end), .counted(attended: true))

        let noMinutes = session(start, present: 0, status: .unverified, note: "was there")
        XCTAssertEqual(noMinutes.scoringState(at: end), .counted(attended: false))
    }

    func testBlankNoteDoesNotResolve() {
        let s = session(start, present: 0, status: .unverified, note: "   \n")
        XCTAssertFalse(s.isResolved)
        XCTAssertEqual(s.scoringState(at: end), .pending)
    }

    // MARK: Exclusions

    func testCancelledAndTestSessionsAreExcluded() {
        XCTAssertEqual(session(start, present: 0, status: .missed, isCancelled: true).scoringState(at: later), .cancelled)
        XCTAssertEqual(session(start, present: 50, isTest: true).scoringState(at: later), .test)
        // A cancelled Unverified session is never pending and never turns Missed in scoring.
        let cancelledUnverified = session(start, present: 0, status: .unverified, isCancelled: true)
        XCTAssertFalse(cancelledUnverified.isPending(at: end))
        XCTAssertEqual(cancelledUnverified.scoringState(at: later), .cancelled)
    }

    // MARK: Codable

    func testSummaryRoundTripsThroughJSON() throws {
        let s = session(start, present: 45, status: .estimated, photoID: "p", note: "n")
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
    }

    func testStatusRawValuesMatchTracker() {
        XCTAssertEqual(SessionStatus.allCases.map(\.rawValue),
                       ["verified", "estimated", "lateCheckIn", "unverified", "missed"])
    }
}
