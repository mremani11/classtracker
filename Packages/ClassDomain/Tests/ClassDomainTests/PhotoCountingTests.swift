import XCTest
import ClassDomain

/// "How a class counts" (docs/PRODUCT.md): location, an in-class photo, or both (the Verified ✓ seal).
final class PhotoCountingTests: XCTestCase {
    let start = at(2026, 12, 14, 10, 0)  // Monday 10:00 New York
    var end: Date { at(2026, 12, 14, 10, 50) }
    var week: DateInterval { DateInterval(start: start.adding(hours: -1), end: later) }

    func testPhotoWindowIsFiveMinutesEachSide() {
        XCTAssertEqual(Attendance.photoWindowBefore, 5 * 60)
        XCTAssertEqual(Attendance.photoWindowAfter, 5 * 60)
        XCTAssertFalse(Attendance.isInPhotoWindow(start.adding(minutes: -5.1), scheduledStart: start, scheduledEnd: end))
        XCTAssertTrue(Attendance.isInPhotoWindow(start.adding(minutes: -5), scheduledStart: start, scheduledEnd: end))
        XCTAssertTrue(Attendance.isInPhotoWindow(start.adding(minutes: 20), scheduledStart: start, scheduledEnd: end))
        XCTAssertTrue(Attendance.isInPhotoWindow(end.adding(minutes: 5), scheduledStart: start, scheduledEnd: end))
        XCTAssertFalse(Attendance.isInPhotoWindow(end.adding(minutes: 5.1), scheduledStart: start, scheduledEnd: end))
    }

    func testLocationAloneCountsWithoutSeal() {
        let s = session(start, present: 45, status: .verified)
        XCTAssertEqual(s.scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(s.proof, [.location])
        XCTAssertFalse(s.hasVerifiedSeal)
    }

    func testPhotoAloneCountsAsAttendedAndVerifiedWithNoLocation() {
        // Location denied or off: the tracker saw nothing and, watching, called it Missed.
        let watchedMissed = session(start, present: 0, status: .missed, photoID: "p")
        XCTAssertEqual(watchedMissed.scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(watchedMissed.proof, [.photo])
        XCTAssertTrue(watchedMissed.hasVerifiedSeal, "an in-class photo alone earns Verified ✓")
        // The app wasn't watching at all: Unverified, settled by the photo straight away.
        let unwatched = session(start, present: 0, status: .unverified, photoID: "p")
        XCTAssertFalse(unwatched.isPending(at: end))
        XCTAssertEqual(unwatched.scoringState(at: end), .counted(attended: true))
        XCTAssertEqual(unwatched.scoringState(at: later), .counted(attended: true))
        XCTAssertTrue(unwatched.hasVerifiedSeal)
        // Seen for under half the class: the photo still counts it, and still earns the seal.
        let briefly = session(start, present: 10, status: .verified, photoID: "p")
        XCTAssertEqual(briefly.scoringState(at: later), .counted(attended: true))
        XCTAssertEqual(briefly.proof, [.photo])
        XCTAssertTrue(briefly.hasVerifiedSeal, "the photo is the proof, not the minutes")
    }

    func testLocationAndPhotoStillEarnTheVerifiedSeal() {
        for status in [SessionStatus.verified, .estimated, .lateCheckIn] {
            let s = session(start, present: 40, status: status, photoID: "p")
            XCTAssertEqual(s.proof, [.location, .photo], "\(status)")
            XCTAssertTrue(s.hasVerifiedSeal, "\(status)")
            XCTAssertEqual(s.scoringState(at: later), .counted(attended: true))
        }
        XCTAssertFalse(session(start, present: 40, isCancelled: true, photoID: "p").hasVerifiedSeal)
        XCTAssertFalse(session(start, present: 40, isTest: true, photoID: "p").hasVerifiedSeal)
    }

    func testNoteResolvesButIsNotLocationOrPhoto() {
        let s = session(start, present: 0, status: .unverified, note: "phone died")
        XCTAssertEqual(s.proof, [.note])
        XCTAssertFalse(s.hasVerifiedSeal)
        XCTAssertEqual(s.scoringState(at: later), .counted(attended: true))
    }

    func testCancelledAndTestWinOverAPhoto() {
        XCTAssertEqual(session(start, present: 0, status: .missed, isCancelled: true, photoID: "p").scoringState(at: later),
                       .cancelled)
        XCTAssertEqual(session(start, present: 0, status: .missed, isTest: true, photoID: "p").scoringState(at: later), .test)
    }

    func testHoursComeOnlyFromLocationMinutes() {
        let photoOnly = session(start, present: 0, status: .missed, photoID: "p")
        let score = Scoring.score(for: "me", sessions: [photoOnly], in: week, at: later)
        XCTAssertEqual(score.attendedCount, 1)
        XCTAssertEqual(score.countedCount, 1)
        XCTAssertEqual(score.minutesPresent, 0, "a photo adds no hours")
        let sealed = session(start, present: 48, photoID: "p")
        XCTAssertEqual(Scoring.score(for: "me", sessions: [sealed], in: week, at: later).minutesPresent, 48)
    }

    func testPhotoKeepsAStreakGoing() {
        let sessions = [
            session(at(2026, 12, 7, 10)),
            session(at(2026, 12, 9, 10), present: 0, status: .missed, photoID: "p"),
            session(at(2026, 12, 11, 10)),
        ]
        let streak = Streaks.classStreak(for: "me", classID: "bio", sessions: sessions, at: later)
        XCTAssertEqual(streak.current, 3)
    }

    func testTwentyFourHourRuleAndLateCheckInUnchanged() {
        let unresolved = session(start, present: 0, status: .unverified)
        XCTAssertEqual(unresolved.scoringState(at: end), .pending)
        XCTAssertEqual(unresolved.scoringState(at: end.adding(hours: 24)), .counted(attended: false))
        XCTAssertEqual(session(start, present: 20, status: .lateCheckIn).scoringState(at: later), .counted(attended: false))
        XCTAssertEqual(session(start, present: 30, status: .lateCheckIn).scoringState(at: later), .counted(attended: true))
    }
}
