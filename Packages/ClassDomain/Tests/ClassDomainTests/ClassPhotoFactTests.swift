import XCTest
import ClassDomain

/// Several Crews: a photo goes only to the Crews I pick, but every Crew learns that I took one
/// (`classPhotoTaken`, "hasClassPhoto" on the wire). Without the photo id it must count exactly
/// like the same summary with one.
final class ClassPhotoFactTests: XCTestCase {
    let start = at(2026, 12, 14, 10, 0)
    var week: DateInterval { DateInterval(start: start.adding(hours: -1), end: later) }

    private func pair(present: Int, status: SessionStatus) -> (linked: SessionSummary, fact: SessionSummary) {
        let linked = session(start, present: present, status: status, photoID: "p")
        var fact = linked
        fact.photoID = nil
        fact.classPhotoTaken = true
        return (linked, fact)
    }

    func testFactWithoutPhotoIDIsAttendedAndVerified() {
        for status in SessionStatus.allCases {
            let (linked, fact) = pair(present: 0, status: status)
            XCTAssertTrue(fact.hasClassPhoto, "\(status)")
            XCTAssertNil(fact.photoID, "no photo link at all")
            XCTAssertEqual(fact.scoringState(at: later), .counted(attended: true), "\(status)")
            XCTAssertTrue(fact.hasVerifiedSeal, "\(status)")
            XCTAssertEqual(fact.proof, linked.proof, "\(status)")
            XCTAssertFalse(fact.isPending(at: start.adding(minutes: 60)), "a photo resolves an Unsure class")
            XCTAssertEqual(fact.effectiveStatus(at: later), linked.effectiveStatus(at: later))
        }
    }

    func testScoringIsEqualWithAndWithoutThePhotoID() {
        for (present, status) in [(0, SessionStatus.missed), (0, .unverified), (12, .verified), (48, .estimated)] {
            let (linked, fact) = pair(present: present, status: status)
            let a = Scoring.score(for: "me", sessions: [linked], in: week, at: later)
            let b = Scoring.score(for: "me", sessions: [fact], in: week, at: later)
            XCTAssertEqual(a, b, "\(status)")
        }
        let streakSessions = { (photo: Bool) -> [SessionSummary] in
            [session(at(2026, 12, 7, 10)),
             { var s = session(at(2026, 12, 9, 10), present: 0, status: .missed, photoID: photo ? "p" : nil)
               s.classPhotoTaken = !photo
               return s }(),
             session(at(2026, 12, 11, 10))]
        }
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: streakSessions(true), at: later),
                       Streaks.classStreak(for: "me", classID: "bio", sessions: streakSessions(false), at: later))
    }

    func testCancelledAndTestStillWinOverTheFact() {
        var cancelled = session(start, present: 0, status: .missed, isCancelled: true)
        cancelled.classPhotoTaken = true
        XCTAssertEqual(cancelled.scoringState(at: later), .cancelled)
        XCTAssertFalse(cancelled.hasVerifiedSeal)
        var test = session(start, present: 0, status: .missed, isTest: true)
        test.classPhotoTaken = true
        XCTAssertEqual(test.scoringState(at: later), .test)
    }

    func testOldSummariesWithoutTheFactDecode() throws {
        // A summary encoded before the fact existed (e.g. a stored publish ledger) still decodes.
        let old = session(start, present: 45, status: .verified, photoID: "p")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "classPhotoTaken")
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded, old)
        XCTAssertFalse(decoded.classPhotoTaken)
        XCTAssertTrue(decoded.hasClassPhoto, "photo id alone, as before")

        var withFact = old
        withFact.photoID = nil
        withFact.classPhotoTaken = true
        XCTAssertEqual(try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(withFact)), withFact)
    }
}
