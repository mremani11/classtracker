import XCTest
@testable import ClassTracker

final class PhotoNudgeTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_768_316_400)   // 2026-01-13 15:00 UTC

    private func occurrence(id: String = "bio", minutes: Int = 50, dayOffset: Int = 0) -> ClassOccurrence {
        let start = base.addingTimeInterval(TimeInterval(dayOffset * 86_400))
        let meeting = ClassMeeting(id: id, className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 600 + minutes, termStart: base, termEnd: base)
        return ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)))
    }

    private func arrived(_ occ: ClassOccurrence, leftAt: Date? = nil) -> VisitRecord {
        var rec = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start, scheduledEnd: occ.end)
        rec.arrival = occ.start.addingTimeInterval(60)
        rec.lastInside = rec.arrival
        rec.leftAt = leftAt
        return rec
    }

    func testStableHashNotProcessSeeded() {
        // FNV-1a 64 reference value: the time must not depend on Swift's per-launch hash seed.
        XCTAssertEqual(PhotoNudge.fnv1a("a"), 0xaf63_dc4c_8601_ec8c)
        XCTAssertEqual(PhotoNudge.fnv1a(""), 0xcbf2_9ce4_8422_2325)
    }

    func testDeterministicPerOccurrence() {
        let a = occurrence()
        XCTAssertEqual(PhotoNudge.time(for: a), PhotoNudge.time(for: a))
        XCTAssertEqual(PhotoNudge.time(for: a), PhotoNudge.time(for: occurrence()), "re-created occurrence, same time")
    }

    func testAlwaysInsideWindow() {
        for i in 0..<300 {
            let occ = occurrence(id: "class\(i)", minutes: 30 + i % 120, dayOffset: i % 7)
            let t = PhotoNudge.time(for: occ)
            XCTAssertGreaterThanOrEqual(t, occ.start.addingTimeInterval(5 * 60), occ.id)
            XCTAssertLessThanOrEqual(t, occ.end.addingTimeInterval(-10 * 60), occ.id)
        }
    }

    func testTimesAreSpreadOut() {
        let times = Set((0..<100).map { PhotoNudge.time(for: occurrence(dayOffset: $0 * 7)).timeIntervalSince(occurrence(dayOffset: $0 * 7).start) })
        XCTAssertGreaterThan(times.count, 50, "weekly sessions of one class get different nudge times")
    }

    func testShortClassUsesMidpoint() {
        let occ = occurrence(minutes: 12)
        XCTAssertEqual(PhotoNudge.time(for: occ), occ.halfwayPoint)
    }

    func testDecisions() {
        let occ = occurrence()
        let at = PhotoNudge.time(for: occ)
        let rec = arrived(occ)
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: rec, hasPhoto: false, alreadySent: false,
                                         now: at.addingTimeInterval(-1)), .wait(until: at))
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: rec, hasPhoto: false, alreadySent: false, now: at), .post)
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: rec, hasPhoto: false, alreadySent: false,
                                         now: at.addingTimeInterval(120)), .post, "first wake after the time")
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: rec, hasPhoto: false, alreadySent: true, now: at), .skip(.alreadySent))
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: nil, hasPhoto: false, alreadySent: false, now: at), .skip(.noArrival))
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: rec, hasPhoto: true, alreadySent: false, now: at), .skip(.hasPhoto))
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: arrived(occ, leftAt: at), hasPhoto: false, alreadySent: false, now: at),
                       .skip(.leftClass))
        XCTAssertEqual(PhotoNudge.decide(occurrence: occ, record: rec, hasPhoto: false, alreadySent: false,
                                         now: occ.end.addingTimeInterval(1)), .skip(.classOver))
    }
}
