import XCTest
@testable import ClassDomain

/// "Not on this week" (stage 7): one occurrence that doesn't count for or against the person.
final class NotOnThisWeekTests: XCTestCase {
    let monday = at(2026, 12, 14)

    private func notOn(_ s: SessionSummary) -> SessionSummary {
        var out = s
        out.notOnThisWeek = true
        return out
    }

    // MARK: Scoring

    func testANotOnClassCountsNeitherWay() {
        let attended = session(at(2026, 12, 14, 10))
        let missed = session(at(2026, 12, 15, 10), present: 0, status: .missed)
        let withPhoto = session(at(2026, 12, 16, 10), present: 0, status: .missed, photoID: "p1")
        let unsure = session(at(2026, 12, 17, 10), present: 0, status: .unverified)
        let week = DateInterval(start: monday, duration: 7 * 86_400)

        let base = Scoring.score(for: "me", sessions: [attended], in: week, at: later)
        for extra in [missed, withPhoto, unsure] {
            XCTAssertEqual(notOn(extra).scoringState(at: later), .cancelled)
            let line = Scoring.score(for: "me", sessions: [attended, notOn(extra)], in: week, at: later)
            XCTAssertEqual(line, base, "excluded from attended and from scheduled")
        }
        XCTAssertEqual(Scoring.score(for: "me", sessions: [attended, missed], in: week, at: later).countedCount, 2,
                       "the same class without the flag still counts")
    }

    func testANotOnClassIsNeverUnsureOrMissedAndHasNoSeal() {
        let start = at(2026, 12, 15, 10)
        let unsure = notOn(session(start, present: 0, status: .unverified))
        let justAfter = start.adding(hours: 2)
        XCTAssertFalse(unsure.isPending(at: justAfter), "no \"Were you there?\"")
        XCTAssertEqual(unsure.effectiveStatus(at: start.adding(hours: 48)), .unverified, "never turns Missed")
        XCTAssertFalse(notOn(session(start, photoID: "p")).hasVerifiedSeal)
    }

    func testStreaksAndBadgesSkipANotOnClass() {
        let s1 = session(at(2026, 12, 14, 10))
        let s2 = notOn(session(at(2026, 12, 16, 10), present: 0, status: .missed))
        let s3 = session(at(2026, 12, 18, 10))
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: [s1, s2, s3], at: later).current, 2)
        let badges = Badges.earned(by: "me", sessions: [s1, s2, s3], terms: [], calendar: newYork, at: later)
        XCTAssertTrue(badges.contains { $0.kind == .perfectWeek })
    }

    func testExistingDataScoresTheSame() throws {
        // A summary encoded before the flag existed decodes with it off and scores as before.
        let s = session(at(2026, 12, 15, 10), present: 0, status: .missed)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        json["notOnThisWeek"] = nil
        let old = try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(old.notOnThisWeek)
        XCTAssertEqual(old.scoringState(at: later), .counted(attended: false))
    }

    func testTheFlagRoundTrips() throws {
        let s = notOn(session(at(2026, 12, 15, 10), present: 0, status: .unverified))
        let back = try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(back.notOnThisWeek)
        XCTAssertEqual(back, s)
    }

    // MARK: No result from the backfill

    func testTheBackfillGivesANotOnClassNoResult() {
        let occ = TimetableOccurrence(id: "bio#r0#d3:20261215", meetingID: "bio#r0#d3",
                                      scheduledStart: at(2026, 12, 15, 10), scheduledEnd: at(2026, 12, 15, 10, 50))
        let other = TimetableOccurrence(id: "bio#r0#d5:20261217", meetingID: "bio#r0#d3",
                                        scheduledStart: at(2026, 12, 17, 10), scheduledEnd: at(2026, 12, 17, 10, 50))
        let due = Backfill.occurrencesNeedingResult([occ, other], lastRun: at(2026, 12, 14), now: at(2026, 12, 18),
                                                    addedAt: ["bio#r0#d3": at(2026, 12, 1)], hasResult: [],
                                                    notOn: [occ.id])
        XCTAssertEqual(due.map(\.id), [other.id])
    }

    // MARK: Marking and undoing

    private let occurrence = TimetableOccurrence(id: "bio#r0#d3:20261215", meetingID: "bio#r0#d3",
                                                 scheduledStart: at(2026, 12, 15, 10),
                                                 scheduledEnd: at(2026, 12, 15, 10, 50))

    func testMarkBeforeTheClassEnds() throws {
        var list = NotOnThisWeek()
        try list.mark(occurrence, at: at(2026, 12, 14, 20))
        XCTAssertTrue(list.contains(occurrence.id))
        XCTAssertEqual(list.occurrenceIDs, [occurrence.id])
        let entry = try XCTUnwrap(list.entry(occurrence.id))
        XCTAssertEqual(entry.meetingID, occurrence.meetingID)
        XCTAssertEqual(entry.scheduledStart, occurrence.scheduledStart)
        XCTAssertEqual(entry.scheduledEnd, occurrence.scheduledEnd)
        XCTAssertEqual(entry.markedAt, at(2026, 12, 14, 20))
        // Marking again changes nothing.
        try list.mark(occurrence, at: at(2026, 12, 15, 9))
        XCTAssertEqual(list.entries.count, 1)
        XCTAssertEqual(list.entry(occurrence.id)?.markedAt, at(2026, 12, 14, 20))
        // While it's on is fine too.
        var during = NotOnThisWeek()
        XCTAssertNoThrow(try during.mark(occurrence, at: at(2026, 12, 15, 10, 30)))
    }

    func testCannotMarkAClassThatHasEnded() {
        var list = NotOnThisWeek()
        XCTAssertThrowsError(try list.mark(occurrence, at: occurrence.scheduledEnd)) {
            XCTAssertEqual($0 as? NotOnThisWeekError, .classEnded)
        }
        XCTAssertFalse(list.contains(occurrence.id))
    }

    func testUndoWhileTheClassHasntEnded() throws {
        var list = NotOnThisWeek()
        try list.mark(occurrence, at: at(2026, 12, 14, 20))
        XCTAssertTrue(NotOnThisWeek.canChange(occurrence.scheduledEnd, at: at(2026, 12, 15, 10, 49)))
        try list.undo(occurrence.id, at: at(2026, 12, 15, 10, 49))
        XCTAssertFalse(list.contains(occurrence.id))
        // Undoing something not marked: nothing to do.
        XCTAssertNoThrow(try list.undo(occurrence.id, at: at(2026, 12, 15, 10, 49)))
    }

    func testUndoIsRefusedOnceTheClassEnded() throws {
        var list = NotOnThisWeek()
        try list.mark(occurrence, at: at(2026, 12, 14, 20))
        XCTAssertFalse(NotOnThisWeek.canChange(occurrence.scheduledEnd, at: occurrence.scheduledEnd))
        XCTAssertThrowsError(try list.undo(occurrence.id, at: at(2026, 12, 15, 11))) {
            XCTAssertEqual($0 as? NotOnThisWeekError, .classEnded)
            XCTAssertFalse(($0 as? NotOnThisWeekError)?.message.isEmpty ?? true)
        }
        XCTAssertTrue(list.contains(occurrence.id))
    }

    func testTheListRoundTripsAsJSON() throws {
        var list = NotOnThisWeek()
        try list.mark(occurrence, at: at(2026, 12, 14, 20))
        XCTAssertEqual(try JSONDecoder().decode(NotOnThisWeek.self, from: JSONEncoder().encode(list)), list)
    }

    func testTheSummaryForAMarkedClass() throws {
        var list = NotOnThisWeek()
        try list.mark(occurrence, at: at(2026, 12, 14, 20))
        let entry = try XCTUnwrap(list.entry(occurrence.id))
        let s = entry.summary(memberID: "me", classID: "bio", classLabel: "BIO 201")
        XCTAssertEqual(s.id, occurrence.id)
        XCTAssertEqual(s.scheduledStart, occurrence.scheduledStart)
        XCTAssertEqual(s.scheduledEnd, occurrence.scheduledEnd)
        XCTAssertTrue(s.notOnThisWeek)
        XCTAssertEqual(s.minutesPresent, 0)
        XCTAssertEqual(s.scoringState(at: later), .cancelled)
        XCTAssertFalse(s.isPending(at: occurrence.scheduledEnd.adding(minutes: 1)))
    }
}
