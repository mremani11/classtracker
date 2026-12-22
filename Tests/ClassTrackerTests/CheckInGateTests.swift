import XCTest
@testable import ClassTracker

final class CheckInGateTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: d, hour: h, minute: min))!
    }

    /// Bio 101, Tuesdays 10:00 to 10:50 (2026-01-13 is a Tuesday).
    private var schedule: Schedule {
        let meeting = ClassMeeting(id: "bio", className: "Bio 101", placeID: "sci", weekday: 3,
                                   startMinute: 600, endMinute: 650,
                                   termStart: date(6, 0), termEnd: date(31, 0))
        let place = WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 40, longitude: -75, radius: 150)
        return Schedule(places: [place], meetings: [meeting])
    }

    private var occurrence: ClassOccurrence { schedule.occurrences(on: date(13, 9), calendar: calendar)[0] }

    private func record(arrival: Date?, lastInside: Date?, leftAt: Date? = nil, outsideSince: Date? = nil) -> VisitRecord {
        var rec = VisitRecord(occurrenceID: occurrence.id, meetingID: "bio",
                              scheduledStart: occurrence.start, scheduledEnd: occurrence.end)
        rec.arrival = arrival
        rec.lastInside = lastInside
        rec.leftAt = leftAt
        rec.outsideSince = outsideSince
        return rec
    }

    private func gate(_ rec: VisitRecord?, at now: Date, id: String? = nil) -> CheckInGate.Result {
        var records: [String: VisitRecord] = [:]
        if let rec { records[rec.occurrenceID] = rec }
        return CheckInGate.evaluate(occurrenceID: id, schedule: schedule, records: records, now: now, calendar: calendar)
    }

    func testNoClassRightNow() {
        XCTAssertEqual(gate(nil, at: date(13, 8)), .refused(.noClassNow), "two hours before class")
        XCTAssertEqual(gate(nil, at: date(14, 10, 10)), .refused(.noClassNow), "Wednesday, no class")
        let rec = record(arrival: date(13, 10, 2), lastInside: date(13, 10, 50))
        XCTAssertEqual(gate(rec, at: date(13, 10, 56)), .refused(.noClassNow), "after the 5-minute grace")
    }

    func testCameraOpensWithoutLocation() {
        // Location off, denied, or no arrival seen: the camera still opens; the photo counts the class.
        XCTAssertEqual(gate(nil, at: date(13, 10, 10)), .open(occurrence, location: .arrivalNotLogged))
        XCTAssertEqual(gate(record(arrival: nil, lastInside: nil), at: date(13, 10, 10)),
                       .open(occurrence, location: .arrivalNotLogged))
        XCTAssertEqual(gate(nil, at: date(13, 9, 55)).occurrence, occurrence, "5 minutes before start")
    }

    func testLocationConfirmsInsideDuringClass() {
        let rec = record(arrival: date(13, 10, 2), lastInside: date(13, 10, 8))
        XCTAssertEqual(gate(rec, at: date(13, 10, 10)), .open(occurrence, location: .confirmed))
        XCTAssertEqual(gate(rec, at: date(13, 10, 10)).occurrence?.meeting.className, "Bio 101")
        XCTAssertTrue(gate(rec, at: date(13, 10, 10)).location?.isConfirmed ?? false)
    }

    func testCameraWindowIsFiveMinutesEachSide() {
        let early = record(arrival: date(13, 9, 51), lastInside: date(13, 9, 54))
        XCTAssertEqual(gate(early, at: date(13, 9, 54)), .refused(.noClassNow), "6 minutes before start")
        XCTAssertTrue(gate(early, at: date(13, 9, 55)).isOpen, "exactly 5 minutes before start")
        let late = record(arrival: date(13, 10, 0), lastInside: date(13, 10, 50))
        XCTAssertTrue(gate(late, at: date(13, 10, 55)).isOpen, "exactly 5 minutes after end")
        XCTAssertEqual(gate(late, at: date(13, 10, 56)), .refused(.noClassNow), "6 minutes after end")
        XCTAssertEqual(gate(nil, at: date(13, 10, 56)), .refused(.noClassNow), "no location doesn't stretch the window")
    }

    func testImHereTapAloneIsNotLocation() {
        var rec = record(arrival: nil, lastInside: nil)
        rec.checkInTappedAt = date(13, 10, 10)
        XCTAssertEqual(gate(rec, at: date(13, 10, 11)), .open(occurrence, location: .arrivalNotLogged))
        XCTAssertEqual(gate(rec, at: date(13, 11, 0)), .refused(.noClassNow), "still limited to the class window")
    }

    func testStaleLastReadingStillOpens() {
        let rec = record(arrival: date(13, 10, 0), lastInside: date(13, 10, 5))
        XCTAssertEqual(gate(rec, at: date(13, 10, 15)).location, .confirmed, "exactly 10 minutes is still fresh")
        XCTAssertEqual(gate(rec, at: date(13, 10, 16)), .open(occurrence, location: .staleLocation))
    }

    func testLeftClassStillOpens() {
        let rec = record(arrival: date(13, 10, 0), lastInside: date(13, 10, 20), leftAt: date(13, 10, 20))
        XCTAssertEqual(gate(rec, at: date(13, 10, 25)), .open(occurrence, location: .leftClass))
    }

    func testPendingOutsideReading() {
        let rec = record(arrival: date(13, 10, 0), lastInside: date(13, 10, 8), outsideSince: date(13, 10, 9))
        XCTAssertEqual(gate(rec, at: date(13, 10, 10)), .open(occurrence, location: .notInside))
    }

    func testSpecificOccurrence() {
        let rec = record(arrival: date(13, 10, 2), lastInside: date(13, 10, 8))
        XCTAssertTrue(gate(rec, at: date(13, 10, 10), id: occurrence.id).isOpen)
        XCTAssertTrue(gate(nil, at: date(13, 10, 10), id: occurrence.id).isOpen, "no location needed")
        XCTAssertEqual(gate(rec, at: date(13, 10, 10), id: "chem:20260113"), .refused(.notThisClass))
        XCTAssertEqual(gate(rec, at: date(13, 12), id: occurrence.id), .refused(.notThisClass), "asked for it after it ended")
    }

    func testNothingAboutLocationForAClassWithoutAPlace() {
        // Location on or off, such a class can't be tracked: the photo counts and that's all there is to say.
        var noPlace = schedule
        noPlace.meetings[0].placeID = ClassMeeting.noPlaceID
        var unknownPlace = schedule
        unknownPlace.places = []
        for s in [noPlace, unknownPlace] {
            for id in [nil, occurrence.id] {
                let result = CheckInGate.evaluate(occurrenceID: id, schedule: s, records: [:], now: date(13, 10, 10),
                                                  calendar: calendar)
                XCTAssertTrue(result.isOpen)
                XCTAssertNil(result.location)
            }
        }
    }

    func testAnOverlappingClassWithoutAPlaceDoesNotHideTheOneISawYouAt() {
        var both = schedule
        var other = both.meetings[0]
        other.id = "art"
        other.className = "Art 1"
        other.placeID = ClassMeeting.noPlaceID
        both.meetings.insert(other, at: 0)
        let rec = record(arrival: date(13, 10, 0), lastInside: date(13, 10, 1))
        let result = CheckInGate.evaluate(occurrenceID: nil, schedule: both, records: [rec.occurrenceID: rec],
                                          now: date(13, 10, 40), calendar: calendar)
        XCTAssertEqual(result.occurrence?.meeting.id, "bio")
        XCTAssertEqual(result.location, .staleLocation)
    }

    func testEveryStateExplainsItself() {
        for refusal in CheckInGate.Refusal.allCases {
            XCTAssertFalse(refusal.message.isEmpty)
            XCTAssertFalse(refusal.detail.isEmpty)
        }
        for check in CheckInGate.LocationCheck.allCases { XCTAssertFalse(check.message.isEmpty) }
        XCTAssertEqual(CheckInGate.Refusal.allCases, [.noClassNow, .notThisClass], "location never refuses")
        XCTAssertEqual(CheckInGate.Refusal.noClassNow.message, "No class right now")
        XCTAssertEqual(CheckInGate.opensBefore, 5 * 60)
        XCTAssertEqual(CheckInGate.closesAfter, 5 * 60)
    }
}
