import XCTest
import ClassDomain
@testable import ClassTracker

final class SessionAdapterTests: XCTestCase {
    /// 2026-01-13 10:00 UTC plus `minutes`.
    private func t(_ minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_768_298_400 + minutes * 60)
    }

    private let realMeeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3,
                                           startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
    private let testMeeting = ClassMeeting(id: "T-1", className: "Home test", placeID: "home", weekday: 3,
                                           startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture,
                                           isTest: true)
    private var schedule: Schedule { Schedule(places: [], meetings: [realMeeting, testMeeting]) }

    /// A 10:00 to 10:50 record.
    private func record(_ status: VisitRecord.Status, meeting: String = "bio#r0#d3",
                        intervals: [(Double, Double)] = [(5, 50)]) -> VisitRecord {
        var rec = VisitRecord(occurrenceID: "\(meeting):20260113", meetingID: meeting,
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
        XCTAssertEqual(s.id, "bio#r0#d3:20260113")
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
    }

    func testTestClassFlagFollowsToggle() {
        XCTAssertEqual(adapt([record(.verified, meeting: "T-1")], countTests: false)[0].isTest, true)
        XCTAssertEqual(adapt([record(.verified, meeting: "T-1")], countTests: true)[0].isTest, false,
                       "count test classes on: the test class scores like a real one")
        XCTAssertEqual(adapt([record(.verified)], countTests: true)[0].isTest, false)
    }

    func testCountedTestClassShowsInWeeklyScore() {
        let s = adapt([record(.verified, meeting: "T-1")], countTests: true)
        let line = Scoring.score(for: "me", sessions: s, in: DateInterval(start: t(-60), end: t(600)), at: t(600))
        XCTAssertEqual(line.countedCount, 1)
        XCTAssertEqual(line.attendedCount, 1)
        let hidden = adapt([record(.verified, meeting: "T-1")], countTests: false)
        XCTAssertEqual(Scoring.score(for: "me", sessions: hidden, in: DateInterval(start: t(-60), end: t(600)), at: t(600)).countedCount, 0)
    }

    func testResolutionAppliedToUnverified() {
        let rec = record(.unverified, intervals: [])
        let unresolved = adapt([rec])[0]
        XCTAssertEqual(unresolved.minutesPresent, 0)
        XCTAssertTrue(unresolved.isPending(at: t(60)))

        let res = SessionResolution(note: "Phone died, I was there", claimedMinutes: 40, photoID: nil, updatedAt: t(60))
        let resolved = adapt([rec], resolutions: [rec.occurrenceID: res])[0]
        XCTAssertEqual(resolved.resolutionNote, "Phone died, I was there")
        XCTAssertEqual(resolved.minutesPresent, 40)
        XCTAssertTrue(resolved.isResolved)
        XCTAssertFalse(resolved.isPending(at: t(60)))
        XCTAssertEqual(resolved.scoringState(at: t(60)), .counted(attended: true))
    }

    func testClaimedMinutesCappedAndIgnoredForOtherStatuses() {
        let unverified = record(.unverified, intervals: [])
        let tooMany = SessionResolution(note: "there", claimedMinutes: 500, photoID: nil, updatedAt: t(0))
        XCTAssertEqual(adapt([unverified], resolutions: [unverified.occurrenceID: tooMany])[0].minutesPresent, 50)

        let verified = record(.verified)
        let s = adapt([verified], resolutions: [verified.occurrenceID: tooMany])[0]
        XCTAssertEqual(s.minutesPresent, 45, "a verified session's minutes come from the tracker only")
        XCTAssertEqual(s.resolutionNote, "there")
    }

    func testPhotoAloneResolves() {
        let rec = record(.unverified, intervals: [])
        let res = SessionResolution(note: nil, claimedMinutes: nil, photoID: "photo-1", updatedAt: t(0))
        let s = adapt([rec], resolutions: [rec.occurrenceID: res])[0]
        XCTAssertEqual(s.photoID, "photo-1")
        XCTAssertTrue(s.isResolved)
    }

    func testResolutionStoreRoundTrip() {
        let suite = "test.resolutions.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ResolutionStore(defaults: defaults)
        store.resolve("a:1", note: "there", claimedMinutes: 30, at: t(0))
        store.attachPhoto("p1", to: "a:1", at: t(1))
        let r = store.get("a:1")
        XCTAssertEqual(r?.note, "there")
        XCTAssertEqual(r?.claimedMinutes, 30)
        XCTAssertEqual(r?.photoID, "p1")
        store.remove("a:1")
        XCTAssertNil(store.get("a:1"))
    }
}
