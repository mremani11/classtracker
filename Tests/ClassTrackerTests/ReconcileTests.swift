import XCTest
import ClassDomain
@testable import ClassTracker

/// `TrackingEngine.reconcile` with location on: Missed only for a class it could have seen.
@MainActor
final class ReconcileTests: XCTestCase {
    private var saved: [String: Any] = [:]

    override func setUp() async throws { saved = AppGroup.defaults.dictionaryRepresentation() }

    override func tearDown() async throws {
        let defaults = AppGroup.defaults
        for key in ["schedule.v1", "visits.v1", "heartbeat.v1", LocationSetting.key, ResultBackfill.meetingsKey, ResultBackfill.lastRunKey] {
            defaults.set(saved[key], forKey: key)
        }
    }

    func testAClassItCouldNotSeeEndsUnsure() throws {
        let calendar = Calendar.current, now = Date()
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)))
        func meeting(_ id: String, place: String) -> ClassMeeting {
            ClassMeeting(id: id, className: id, placeID: place, weekday: calendar.component(.weekday, from: yesterday),
                         startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        }
        let schedule = Schedule(places: [WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 42, longitude: -71, radius: 150)],
                                meetings: [meeting("placed", place: "sci"), meeting("imported", place: ClassMeeting.noPlaceID),
                                           meeting("undone", place: "sci")])
        let occurrences = Dictionary(uniqueKeysWithValues: schedule.occurrences(on: yesterday).map { ($0.meeting.id, $0) })
        let undone = try XCTUnwrap(occurrences["undone"]), placed = try XCTUnwrap(occurrences["placed"])

        // Written straight to the store, so no region or reminder is registered by the test.
        let defaults = AppGroup.defaults
        defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
        defaults.set(nil, forKey: "visits.v1")
        defaults.set(nil, forKey: ResultBackfill.meetingsKey)
        LocationSetting.set(true)
        VisitStore.heartbeat(placed.halfwayPoint)   // the app was watching
        let entry = NotOnThisWeek.Entry(id: undone.id, meetingID: "undone", scheduledStart: undone.start, scheduledEnd: undone.end,
                                        markedAt: undone.start.addingTimeInterval(-3600))
        VisitStore.put(try XCTUnwrap(NotOnThisWeekStore.partUnwatchedRecord(entry, existing: nil, undoneAt: undone.halfwayPoint)))

        TrackingEngine.shared.reconcile(now: now)
        XCTAssertEqual(VisitStore.get(placed.id)?.status, .missed, "as before")
        XCTAssertEqual(VisitStore.get(try XCTUnwrap(occurrences["imported"]).id)?.status, .unverified, "no place: a photo decides")
        XCTAssertEqual(VisitStore.get(undone.id)?.status, .unverified, "put back on halfway through")

        // Unsure, then Missed after 24 h, or attended with a photo.
        let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: schedule, memberID: "me",
                                            resolutions: [:], countTestClasses: false, now: now)
        let imported = try XCTUnwrap(mine.first { $0.classID == "imported" })
        XCTAssertTrue(imported.isPending(at: imported.scheduledEnd.addingTimeInterval(23 * 3600)))
        XCTAssertEqual(imported.effectiveStatus(at: imported.scheduledEnd.addingTimeInterval(25 * 3600)), .missed)
    }
}
