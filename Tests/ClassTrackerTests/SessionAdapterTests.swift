import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

final class SessionAdapterTests: XCTestCase {
    /// 2026-01-13 10:00 UTC plus `minutes`.
    private func t(_ minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_768_298_400 + minutes * 60)
    }

    /// The day in an id: the phone's, which far from UTC isn't the 13th.
    private static let day = ClassOccurrence.dayKey.string(from: Date(timeIntervalSince1970: 1_768_298_400))

    private let realMeeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3,
                                           startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
    private let testMeeting = ClassMeeting(id: "T-1", className: "Home test", placeID: "home", weekday: 3,
                                           startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture,
                                           isTest: true)
    private var schedule: Schedule { Schedule(places: [], meetings: [realMeeting, testMeeting]) }

    /// A 10:00 to 10:50 record.
    private func record(_ status: VisitRecord.Status, meeting: String = "bio#r0#d3",
                        intervals: [(Double, Double)] = [(5, 50)]) -> VisitRecord {
        var rec = VisitRecord(occurrenceID: "\(meeting):\(SessionAdapterTests.day)", meetingID: meeting,
                              scheduledStart: t(0), scheduledEnd: t(50))
        rec.intervals = intervals.map { ClassTracker.PresenceInterval(start: t($0.0), end: t($0.1)) }
        rec.status = status
        return rec
    }

    private func adapt(_ records: [VisitRecord], countTests: Bool = false,
                       resolutions: [String: SessionResolution] = [:]) -> [SessionSummary] {
        SessionAdapter.summaries(records: records, schedule: schedule, memberID: "me",
                                 resolutions: resolutions, countTestClasses: countTests)
    }

    func testEveryFinalStatusMapsByRawValue() {
        let pairs: [(VisitRecord.Status, SessionStatus)] = [
            (.verified, .verified), (.estimated, .estimated), (.lateCheckIn, .lateCheckIn),
            (.unverified, .unverified), (.missed, .missed),
        ]
        for (trackerStatus, expected) in pairs {
            let s = adapt([record(trackerStatus)])
            XCTAssertEqual(s.count, 1)
            XCTAssertEqual(s.first?.status, expected, "\(trackerStatus)")
        }
    }

    func testWatchingIsSkipped() {
        XCTAssertTrue(adapt([record(.watching)]).isEmpty)
    }

    func testFieldsFromMeetingAndAttendance() {
        let s = adapt([record(.verified)])[0]
        XCTAssertEqual(s.id, "bio#r0#d3:\(SessionAdapterTests.day)")
        XCTAssertEqual(s.memberID, "me")
        XCTAssertEqual(s.classID, "bio", "class id is the timetable class, not the meeting")
        XCTAssertEqual(s.classLabel, "Bio 101")
        XCTAssertEqual(s.scheduledMinutes, 50)
        XCTAssertEqual(s.minutesPresent, 45, "spec example: 10:05 to 10:50 = 45 min")
        XCTAssertFalse(s.isTest)
        XCTAssertNil(s.resolutionNote)
    }

    func testMinutesDoNotDoubleCountOverlaps() {
        // Overlapping intervals: the tracker's own sum would say 40, the domain merges to 30.
        let s = adapt([record(.verified, intervals: [(0, 20), (10, 30)])])[0]
        XCTAssertEqual(s.minutesPresent, 30)
    }

    func testUnknownMeetingFallsBackToClassLabel() {
        let s = adapt([record(.verified, meeting: "gone#r2#d4")])[0]
        XCTAssertEqual(s.classLabel, "Class")
        XCTAssertEqual(s.classID, "gone")
        XCTAssertFalse(s.isTest, "a class of the timetable, by its id")
    }

    func testTestClassFlagFollowsToggle() {
        XCTAssertEqual(adapt([record(.verified, meeting: "T-1")], countTests: false)[0].isTest, true)
        XCTAssertEqual(adapt([record(.verified, meeting: "T-1")], countTests: true)[0].isTest, false,
                       "count test classes on: the test class scores like a real one")
        XCTAssertEqual(adapt([record(.verified)], countTests: true)[0].isTest, false)
    }

    func testADeletedTestClassStillDoesNotCount() throws {
        // As `TestClassView` makes and deletes it: the meeting goes, the result stays.
        let id = UUID().uuidString
        let deleted = adapt([record(.verified, meeting: id), record(.missed)])
        XCTAssertEqual(deleted.count, 2, "nothing saved is lost")
        let test = try XCTUnwrap(deleted.first { $0.classID == id })
        XCTAssertTrue(test.isTest)
        let line = Scoring.score(for: "me", sessions: deleted, in: DateInterval(start: t(-60), end: t(600)), at: t(600))
        XCTAssertEqual([line.countedCount, line.attendedCount], [1, 0], "only the real class")
        // The same as before it was deleted, so a Crew that had it as a real one gets it right.
        var sent = test
        sent.isTest = false
        var ledger = PublishLedger()
        ledger.record([sent])
        XCTAssertEqual(ledger.changed([test], weekStart: t(10_000)), [test])

        // One that was marked "Not on", without a result.
        var marked = schedule
        marked.notOn = NotOnThisWeek(entries: [.init(id: "\(id):\(SessionAdapterTests.day)", meetingID: id, scheduledStart: t(0), scheduledEnd: t(50), markedAt: t(-60))])
        let off = SessionAdapter.summaries(records: [], schedule: marked, memberID: "me", resolutions: [:], countTestClasses: false)
        XCTAssertEqual(off.map(\.isTest), [true])
    }

    func testAnOccurrenceIsKnownAsATestClass() {
        func isTest(_ meetingID: String) -> Bool { SessionAdapter.isTestClass(occurrenceID: "\(meetingID):\(SessionAdapterTests.day)", schedule: schedule) }
        XCTAssertTrue(isTest("T-1"))
        XCTAssertTrue(isTest(UUID().uuidString), "deleted since")
        XCTAssertFalse(isTest("bio#r0#d3"))
        XCTAssertFalse(isTest("gone#r2#d4"), "a deleted class of the timetable")
    }

    func testCountedTestClassShowsInWeeklyScore() {
        let s = adapt([record(.verified, meeting: "T-1")], countTests: true)
        let line = Scoring.score(for: "me", sessions: s, in: DateInterval(start: t(-60), end: t(600)), at: t(600))
        XCTAssertEqual(line.countedCount, 1)
        XCTAssertEqual(line.attendedCount, 1)
        let hidden = adapt([record(.verified, meeting: "T-1")], countTests: false)
        XCTAssertEqual(Scoring.score(for: "me", sessions: hidden, in: DateInterval(start: t(-60), end: t(600)), at: t(600)).countedCount, 0)
    }

    func testResolvingUnverifiedWithANoteCountsAsAttended() {
        let rec = record(.unverified, intervals: [])
        let unresolved = adapt([rec])[0]
        XCTAssertEqual(unresolved.minutesPresent, 0)
        XCTAssertTrue(unresolved.isPending(at: t(60)))

        let res = SessionResolution(note: "Phone died, I was there", photoID: nil, updatedAt: t(60))
        let resolved = adapt([rec], resolutions: [rec.occurrenceID: res])[0]
        XCTAssertEqual(resolved.resolutionNote, "Phone died, I was there")
        XCTAssertEqual(resolved.minutesPresent, 0, "no claimed minutes: hours stay what the tracker measured")
        XCTAssertTrue(resolved.isResolved)
        XCTAssertFalse(resolved.isPending(at: t(60)))
        XCTAssertEqual(resolved.scoringState(at: t(60)), .counted(attended: true))
        XCTAssertEqual(resolved.scoringState(at: t(60 * 24 * 30)), .counted(attended: true), "never turns Missed")
    }

    func testLegacyClaimedMinutesAreIgnored() throws {
        // A resolution saved by the old screen still decodes, and its minutes change nothing.
        let json = #"{"note":"there","claimedMinutes":40,"updatedAt":0}"#
        let legacy = try JSONDecoder().decode(SessionResolution.self, from: Data(json.utf8))
        XCTAssertEqual(legacy.claimedMinutes, 40)

        let unverified = record(.unverified, intervals: [(20, 32)])
        let s = adapt([unverified], resolutions: [unverified.occurrenceID: legacy])[0]
        XCTAssertEqual(s.minutesPresent, 12, "measured minutes only")
        XCTAssertEqual(s.scoringState(at: t(60)), .counted(attended: true), "attended although under half")

        let verified = record(.verified)
        let v = adapt([verified], resolutions: [verified.occurrenceID: legacy])[0]
        XCTAssertEqual(v.minutesPresent, 45, "a verified session's minutes come from the tracker only")
        XCTAssertEqual(v.resolutionNote, "there")
    }

    func testPhotoAloneResolves() {
        let rec = record(.unverified, intervals: [])
        let res = SessionResolution(note: nil, photoID: "photo-1", updatedAt: t(0))
        let s = adapt([rec], resolutions: [rec.occurrenceID: res])[0]
        XCTAssertEqual(s.photoID, "photo-1")
        XCTAssertTrue(s.isResolved)
        XCTAssertEqual(s.scoringState(at: t(60)), .counted(attended: true))
    }

    // MARK: In-class photos (docs/PRODUCT.md, "How a class counts")

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func photo(_ id: String, at minutes: Double, occurrence: String = "bio#r0#d3:\(SessionAdapterTests.day)") -> PhotoRecord {
        PhotoRecord(id: id, occurrenceID: occurrence, classID: "bio#r0#d3", className: "Bio 101", takenAt: t(minutes),
                    archiveBytes: 1, shareBytes: 1)
    }

    private func adapt(_ records: [VisitRecord], photos: [PhotoRecord], now: Double = 600) -> [SessionSummary] {
        SessionAdapter.summaries(records: records, schedule: schedule, memberID: "me", resolutions: [:],
                                 countTestClasses: false, classPhotos: photos, now: t(now), calendar: utc)
    }

    func testInClassPhotoCountsAMissedClassAsAttended() {
        // Location denied: the tracker watched, saw nothing and called it Missed.
        let s = adapt([record(.missed, intervals: [])], photos: [photo("p1", at: 20)])[0]
        XCTAssertEqual(s.photoID, "p1")
        XCTAssertEqual(s.scoringState(at: t(600)), .counted(attended: true))
        XCTAssertEqual(s.minutesPresent, 0, "a photo adds no hours")
        XCTAssertTrue(s.hasVerifiedSeal, "an in-class photo alone is Verified")
    }

    func testLocationAndPhotoStillGetTheSeal() {
        let s = adapt([record(.verified)], photos: [photo("p1", at: 20)])[0]
        XCTAssertTrue(s.hasVerifiedSeal)
        XCTAssertEqual(s.minutesPresent, 45)
    }

    func testOnlyPhotosInsideTheWindowCount() {
        XCTAssertNil(adapt([record(.missed, intervals: [])], photos: [photo("early", at: -6)])[0].photoID)
        XCTAssertNil(adapt([record(.missed, intervals: [])], photos: [photo("late", at: 56)])[0].photoID)
        XCTAssertEqual(adapt([record(.missed, intervals: [])], photos: [photo("edge", at: -5)])[0].photoID, "edge")
        XCTAssertEqual(adapt([record(.missed, intervals: [])], photos: [photo("end", at: 55)])[0].photoID, "end")
        // Someone else's session (another occurrence) is untouched; the first in-window photo wins.
        XCTAssertNil(adapt([record(.missed, intervals: [])], photos: [photo("x", at: 20, occurrence: "chem:\(SessionAdapterTests.day)")])[0].photoID)
        XCTAssertEqual(adapt([record(.missed, intervals: [])], photos: [photo("b", at: 30), photo("a", at: 10)])[0].photoID, "a")
    }

    func testAResolutionPhotoIsKept() {
        let rec = record(.unverified, intervals: [])
        let res = SessionResolution(note: nil, photoID: "resolved", updatedAt: t(0))
        let s = SessionAdapter.summaries(records: [rec], schedule: schedule, memberID: "me",
                                         resolutions: [rec.occurrenceID: res], countTestClasses: false,
                                         classPhotos: [photo("p1", at: 20)], now: t(600), calendar: utc)[0]
        XCTAssertEqual(s.photoID, "resolved")
    }

    func testAPhotoCountsTheClassAtOnce() {
        // Location was never set up: no visit record at all, just the photo.
        let s = adapt([], photos: [photo("p1", at: 20)], now: 20)
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].id, "bio#r0#d3:\(SessionAdapterTests.day)")
        XCTAssertEqual(s[0].classID, "bio")
        XCTAssertEqual(s[0].classLabel, "Bio 101")
        XCTAssertEqual(s[0].status, .unverified)
        XCTAssertEqual(s[0].minutesPresent, 0)
        XCTAssertEqual(s[0].photoID, "p1")
        XCTAssertEqual(s[0].scoringState(at: t(20)), .counted(attended: true))
        // From 5 minutes before class to 5 after it.
        XCTAssertEqual(adapt([], photos: [photo("early", at: -5)], now: -5).first?.scoringState(at: t(-5)), .counted(attended: true))
        XCTAssertEqual(adapt([], photos: [photo("late", at: 55)], now: 55).map(\.photoID), ["late"])
        // Outside of that it makes nothing up.
        XCTAssertTrue(adapt([], photos: [photo("p1", at: -6)], now: 20).isEmpty)
        XCTAssertTrue(adapt([], photos: [photo("p1", at: 120)], now: 600).isEmpty)
        // No photo: nothing before the class has its result.
        XCTAssertTrue(adapt([], photos: [], now: 20).isEmpty)
    }

    /// What friends got while the class was on is the class's one result: nothing is sent again when it's over.
    func testTheResultAfterClassIsTheSameOne() {
        let photos = [photo("p1", at: 20)]
        let during = adapt([], photos: photos, now: 20)
        XCTAssertEqual(adapt([], photos: photos, now: 56), during)
        XCTAssertEqual(adapt([record(.unverified, intervals: [])], photos: photos, now: 600), during, "the backfill's record")
        var ledger = PublishLedger()
        ledger.record(during)
        XCTAssertTrue(ledger.changed(adapt([record(.unverified, intervals: [])], photos: photos), weekStart: t(-1000)).isEmpty)
    }

    func testLocationOnlyAddsToAPhoto() {
        let photos = [photo("p1", at: 20)]
        // Still watching: one result, and the same one however long that takes.
        let during = adapt([record(.watching, intervals: [(5, 10)])], photos: photos, now: 21)
        XCTAssertEqual(during.count, 1)
        XCTAssertEqual(during[0].minutesPresent, 0)
        XCTAssertEqual(during[0].scoringState(at: t(21)), .counted(attended: true))
        XCTAssertEqual(adapt([record(.watching, intervals: [(5, 40)])], photos: photos, now: 40), during)
        XCTAssertTrue(adapt([record(.watching)], photos: [], now: 40).isEmpty)
        XCTAssertTrue(adapt([record(.watching)], photos: [photo("p1", at: -6)], now: 40).isEmpty, "not of this class")
        // The tracker never finished: still one result, and none without a photo.
        let stuck = adapt([record(.watching)], photos: photos, now: 1_500)
        XCTAssertEqual(stuck.map(\.photoID), ["p1"])
        XCTAssertTrue(adapt([record(.watching)], photos: [], now: 1_500).isEmpty)
        // Whatever the tracker ends with, it stays attended, with the tracker's minutes.
        for status in [VisitRecord.Status.verified, .estimated, .lateCheckIn, .unverified, .missed] {
            let after = adapt([record(status, intervals: status == .verified ? [(5, 50)] : [])], photos: photos)
            XCTAssertEqual(after.map(\.key), during.map(\.key), "\(status)")
            XCTAssertEqual(after[0].scoringState(at: t(600)), .counted(attended: true), "\(status)")
            XCTAssertEqual(after[0].minutesPresent, status == .verified ? 45 : 0, "\(status)")
        }
    }

    /// Every Crew counts it at once: with the photo where it was posted, else with only the fact. Deleting it
    /// from a Crew takes the picture away, not the class.
    func testEveryCrewCountsItPostedOrNot() {
        let mine = adapt([], photos: [photo("p1", at: 20)], now: 20)
        let posted = CrewPhoto(archiveID: "p1", sessionID: "bio#r0#d3:\(SessionAdapterTests.day)", takenAt: t(20), sharedID: "me_1")
        for (photos, id) in [([posted], "me_1"), ([], nil)] as [([CrewPhoto], String?)] {
            let there = CrewFanout.summaries(mine, photos: photos)
            XCTAssertEqual(there.map(\.photoID), [id])
            XCTAssertEqual(there.map(\.classPhotoTaken), [id == nil])
            XCTAssertEqual(there[0].scoringState(at: t(20)), .counted(attended: true))
            XCTAssertTrue(there[0].hasVerifiedSeal)
        }
    }

    func testAClassThatIsOffAfterAllDoesntCount() throws {
        let photos = [photo("p1", at: -4)]
        let occ = try XCTUnwrap(schedule.occurrences(on: t(0), calendar: utc).first { $0.meeting.id == realMeeting.id })
        var marked = schedule
        try marked.markNotOn(occ, at: t(10))
        for records in [[], [record(.watching)]] {
            let off = SessionAdapter.summaries(records: records, schedule: marked, memberID: "me", resolutions: [:],
                                               countTestClasses: false, classPhotos: photos, now: t(10), calendar: utc)
            XCTAssertEqual(off.map { $0.scoringState(at: t(10)) }, [.cancelled])
            XCTAssertEqual(off.map(\.photoID), ["p1"])
        }
        // Back on: the photo counts it again.
        try marked.undoNotOn(occ.id, at: t(12))
        let on = SessionAdapter.summaries(records: [], schedule: marked, memberID: "me", resolutions: [:], countTestClasses: false,
                                          classPhotos: photos, now: t(12), calendar: utc)
        XCTAssertEqual(on.map { $0.scoringState(at: t(12)) }, [.counted(attended: true)])
        // Called cancelled for the Crew: out of the score too.
        var cancelled = on[0]
        cancelled.isCancelled = true
        XCTAssertEqual(cancelled.scoringState(at: t(12)), .cancelled)
    }

    @MainActor
    func testAClassThatAlreadyCountsIsntLeft() {
        func left(_ counted: Set<String>) -> Int {
            AppDataModel.classesLeftThisWeek(schedule: Schedule(places: [], meetings: [realMeeting]), counted: counted, now: t(20), calendar: utc)
        }
        XCTAssertEqual(left([]), 1)
        XCTAssertEqual(left(["bio#r0#d3:\(SessionAdapterTests.day)"]), 0)
    }

    func testResolutionStoreRoundTrip() {
        let suite = "test.resolutions.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ResolutionStore(defaults: defaults)
        XCTAssertTrue(store.resolve("a:1", note: "there", classEnd: t(0), at: t(0)))
        store.attachPhoto("p1", to: "a:1", at: t(1))
        let r = store.get("a:1")
        XCTAssertEqual(r?.note, "there")
        XCTAssertNil(r?.claimedMinutes, "never written any more")
        XCTAssertEqual(r?.photoID, "p1")
        store.remove("a:1")
        XCTAssertNil(store.get("a:1"))
    }
}
