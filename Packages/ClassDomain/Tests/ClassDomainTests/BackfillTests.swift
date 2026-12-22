import XCTest
import ClassDomain

/// "A result for every past class without location" (docs/BUILD-PLAN.md, stage 2): each time the app
/// opens it walks the timetable from the last run to now. A class with no record gets an Unsure
/// (`unverified`) result, which an in-class photo settles and which turns Missed 24 h after class.
final class BackfillTests: XCTestCase {
    /// Bio, Monday and Wednesday 10:00 to 10:50, New York, week of Mon 14 Dec 2026.
    private func bio(_ day: Int, month: Int = 12) -> TimetableOccurrence {
        let weekday = newYork.component(.weekday, from: at(2026, month, day))
        let start = at(2026, month, day, 10)
        return TimetableOccurrence(id: "bio#r0#d\(weekday):2026\(month)\(day)", meetingID: "bio#r0#d\(weekday)",
                                   scheduledStart: start, scheduledEnd: start.adding(minutes: 50))
    }

    private func chem(_ day: Int) -> TimetableOccurrence {
        let weekday = newYork.component(.weekday, from: at(2026, 12, day))
        let start = at(2026, 12, day, 14)
        return TimetableOccurrence(id: "chem#r0#d\(weekday):202612\(day)", meetingID: "chem#r0#d\(weekday)",
                                   scheduledStart: start, scheduledEnd: start.adding(minutes: 75))
    }

    /// Bio was in the timetable long before; every one of its meetings is known.
    private let longAgo = at(2026, 9, 1)
    private func known(_ occs: [TimetableOccurrence], at date: Date? = nil) -> [String: Date] {
        Dictionary(occs.map { ($0.meetingID, date ?? longAgo) }, uniquingKeysWith: { a, _ in a })
    }

    /// The summary the app builds for a backfilled occurrence (no location: 0 minutes, Unsure).
    private func unsure(_ occ: TimetableOccurrence, photoID: String? = nil) -> SessionSummary {
        SessionSummary(id: occ.id, memberID: "me", classID: "bio", classLabel: "BIO 201",
                       scheduledStart: occ.scheduledStart, scheduledEnd: occ.scheduledEnd,
                       minutesPresent: 0, status: .unverified, photoID: photoID)
    }

    // MARK: Location never allowed, no photo

    func testSkippedClassIsUnsureThenMissedAfter24Hours() {
        let mon = bio(14)                                  // Monday 14 Dec, 10:00 to 10:50
        let lastRun = at(2026, 12, 14, 8)
        let now = at(2026, 12, 14, 12)
        let due = Backfill.occurrencesNeedingResult([mon], lastRun: lastRun, now: now,
                                                    addedAt: known([mon]), hasResult: [])
        XCTAssertEqual(due.map(\.id), [mon.id])

        let s = unsure(mon)
        XCTAssertTrue(s.isPending(at: now), "Unsure: the app asks \"Were you there?\"")
        XCTAssertEqual(s.scoringState(at: now), .pending)
        XCTAssertEqual(s.effectiveStatus(at: mon.scheduledEnd.adding(hours: 23.9)), .unverified)
        XCTAssertEqual(s.effectiveStatus(at: mon.scheduledEnd.adding(hours: 24)), .missed)
        XCTAssertEqual(s.scoringState(at: mon.scheduledEnd.adding(hours: 24)), .counted(attended: false))
        XCTAssertFalse(s.hasVerifiedSeal)
    }

    func testFirstRunStartsFromNow() {
        let past = [bio(7), bio(9), bio(14)]
        XCTAssertTrue(Backfill.occurrencesNeedingResult(past, lastRun: nil, now: at(2026, 12, 14, 12),
                                                        addedAt: known(past), hasResult: []).isEmpty,
                      "no retroactive misses on the first run after the update")
    }

    func testAClassIsOnlyDueOnceItsPhotoWindowCloses() {
        let occ = bio(14)
        let lastRun = at(2026, 12, 14, 8)
        func due(_ now: Date) -> [String] {
            Backfill.occurrencesNeedingResult([occ], lastRun: lastRun, now: now, addedAt: known([occ]), hasResult: [])
                .map(\.id)
        }
        XCTAssertEqual(due(occ.scheduledEnd), [], "class just ended: the camera is still open")
        XCTAssertEqual(due(occ.scheduledEnd.adding(minutes: 5)), [], "last second of the photo window")
        XCTAssertEqual(due(occ.scheduledEnd.adding(minutes: 5.1)), [occ.id])
        XCTAssertEqual(Backfill.resultDue(for: occ), occ.scheduledEnd.adding(minutes: 5))
    }

    // MARK: App not opened for a week

    func testEveryOccurrenceInAWeekLongGapGetsAResult() {
        // Last opened Monday 14 Dec at 08:00, next opened Monday 21 Dec at 12:00.
        let before = bio(9)                                // before the gap: already handled then
        let gap = [bio(14), chem(15), bio(16), chem(17), bio(21)]
        let after = [chem(22), bio(23)]                    // not over yet
        let all = [before] + gap + after
        let due = Backfill.occurrencesNeedingResult(all.shuffled(), lastRun: at(2026, 12, 14, 8),
                                                    now: at(2026, 12, 21, 12),
                                                    addedAt: known(all), hasResult: [])
        XCTAssertEqual(due.map(\.id), gap.map(\.id), "every class in the gap, oldest first, nothing else")
    }

    func testAClassThatWasOnDuringTheLastRunIsCaughtNextTime() {
        let occ = bio(14)
        let due = Backfill.occurrencesNeedingResult([occ], lastRun: occ.scheduledStart.adding(minutes: 20),
                                                    now: at(2026, 12, 15), addedAt: known([occ]), hasResult: [])
        XCTAssertEqual(due.map(\.id), [occ.id])
    }

    func testOccurrencesWithAResultAreLeftAlone() {
        // With location on, the tracker's own results (and anything already backfilled) stay.
        let gap = [bio(14), bio(16)]
        let due = Backfill.occurrencesNeedingResult(gap, lastRun: at(2026, 12, 14, 8), now: at(2026, 12, 17),
                                                    addedAt: known(gap), hasResult: [gap[0].id])
        XCTAssertEqual(due.map(\.id), [gap[1].id])
    }

    func testAClockThatWentBackwardsDoesNothing() {
        let occ = bio(14)
        XCTAssertTrue(Backfill.occurrencesNeedingResult([occ], lastRun: at(2026, 12, 20), now: at(2026, 12, 15),
                                                        addedAt: known([occ]), hasResult: []).isEmpty)
    }

    // MARK: Photo only

    func testPhotoOnlyIsAttendedAndVerified() {
        let occ = bio(14)
        let s = unsure(occ, photoID: "p1")
        XCTAssertFalse(s.isPending(at: occ.scheduledEnd.adding(minutes: 6)), "the photo settles it at once")
        XCTAssertEqual(s.scoringState(at: occ.scheduledEnd.adding(minutes: 6)), .counted(attended: true))
        XCTAssertEqual(s.scoringState(at: occ.scheduledEnd.adding(hours: 48)), .counted(attended: true),
                       "never turns Missed")
        XCTAssertEqual(s.proof, [.photo])
        XCTAssertTrue(s.hasVerifiedSeal)
        XCTAssertEqual(s.minutesPresent, 0, "a photo adds no hours")
    }

    // MARK: A class added mid-week

    func testAClassAddedMidWeekCreatesNoPastMisses() {
        // Chem (Mon/Wed/Fri 14:00) is added on Wednesday 16 Dec at 15:00, after that day's class.
        let lastRun = at(2026, 12, 14, 8)
        let addedAt = at(2026, 12, 16, 15)
        let chemWeek = [chem(14), chem(16), chem(18)]
        var added = known([bio(14), bio(16)])
        added = Backfill.recordingNewMeetings(chemWeek.map(\.meetingID), in: added, at: addedAt)
        XCTAssertEqual(added[chem(14).meetingID], addedAt)
        XCTAssertEqual(added[bio(14).meetingID], longAgo, "known meetings keep their date")

        let all = [bio(14), chem(14), bio(16), chem(16), chem(18)]
        let thursday = Backfill.occurrencesNeedingResult(all, lastRun: lastRun, now: at(2026, 12, 17, 9),
                                                         addedAt: added, hasResult: [])
        XCTAssertEqual(thursday.map(\.id), [bio(14).id, bio(16).id], "Monday's and Wednesday's chem predate it")
        let saturday = Backfill.occurrencesNeedingResult(all, lastRun: at(2026, 12, 17, 9), now: at(2026, 12, 19),
                                                         addedAt: added, hasResult: [])
        XCTAssertEqual(saturday.map(\.id), [chem(18).id], "Friday's chem is its first real class")
    }

    func testAMeetingWithNoKnownDateIsNeverBackfilled() {
        let occ = bio(14)
        XCTAssertTrue(Backfill.occurrencesNeedingResult([occ], lastRun: at(2026, 12, 14, 8), now: at(2026, 12, 15),
                                                        addedAt: [:], hasResult: []).isEmpty)
    }
}
