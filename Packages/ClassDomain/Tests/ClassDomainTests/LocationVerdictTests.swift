import XCTest
@testable import ClassDomain

/// What a finished class becomes with location on: never Missed when the phone couldn't have seen it.
final class LocationVerdictTests: XCTestCase {
    private func verdict(place: Bool = true, gap: Bool = false, late: Bool = false, noLeave: Bool = false,
                         arrived: Bool = false, attended: Bool = false, watching: Bool = true) -> SessionStatus {
        LocationVerdict.status(hasPlace: place, partUnwatched: gap, checkedInLate: late, leaveUnseen: noLeave,
                               sawArrival: arrived, attended: attended, watchedThrough: watching)
    }

    func testAsBeforeForAClassWithAPlace() {
        XCTAssertEqual(verdict(arrived: true, attended: true), .verified)
        XCTAssertEqual(verdict(arrived: true), .missed)
        XCTAssertEqual(verdict(), .missed)
        XCTAssertEqual(verdict(watching: false), .unverified)
        XCTAssertEqual(verdict(noLeave: true, arrived: true, attended: true), .estimated)
        XCTAssertEqual(verdict(noLeave: true, arrived: true), .estimated)
        XCTAssertEqual(verdict(late: true), .lateCheckIn)
    }

    func testMissedOnlyWhenItWasReallySeen() {
        XCTAssertEqual(verdict(arrived: true, watching: false), .unverified, "seen arriving, then no more readings")
        XCTAssertEqual(verdict(arrived: true, attended: true, watching: false), .verified)
    }

    func testAnInaccurateReadingIsNoProofOfBeingAway() {
        func sighting(_ distance: Double, _ accuracy: Double) -> LocationVerdict.Sighting {
            LocationVerdict.sighting(distance: distance, radius: 150, accuracy: accuracy)
        }
        XCTAssertEqual(sighting(160, 10), .inside)
        XCTAssertEqual(sighting(161, 10), .outside)
        XCTAssertEqual(sighting(250, 200), .inside)
        XCTAssertEqual(sighting(251, 200), .unclear, "its circle still touches the place")
        XCTAssertEqual(sighting(350, 200), .unclear)
        XCTAssertEqual(sighting(351, 200), .outside)
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A 50-minute class with readings at these minutes.
    private func covers(_ minutes: [Double]) -> Bool {
        var coverage = ReadingCoverage()
        for m in minutes { coverage.add(start.addingTimeInterval(m * 60), classStart: start) }
        return coverage.covers(start: start, end: start.addingTimeInterval(50 * 60))
    }

    func testReadingsMustCoverTheWholeClass() {
        XCTAssertTrue(covers([0, 5, 10, 15, 20, 25, 30, 35, 40, 45]))
        XCTAssertTrue(covers([-9, 15, 30, 45]), "two in a row may fail")
        XCTAssertFalse(covers([]), "awake, but nothing was read")
        XCTAssertFalse(covers([-9, -4]), "only before class")
        XCTAssertFalse(covers([0, 5, 10]), "then nothing until the end")
        XCTAssertFalse(covers([30, 40, 50]), "nothing in the first half hour")
        XCTAssertFalse(covers([0, 10, 30, 45]), "a hole in the middle")
        XCTAssertFalse(covers([0, 10, 30, 20, 45]), "one that comes in late doesn't fill it")
    }

    func testAClassWithoutAPlaceIsNeverMissed() {
        XCTAssertEqual(verdict(place: false), .unverified)
        XCTAssertEqual(verdict(place: false, watching: false), .unverified)
        XCTAssertEqual(verdict(place: false, arrived: true), .unverified)
        XCTAssertEqual(verdict(place: false, arrived: true, attended: true), .verified, "seen there, and the place was removed since")
    }

    func testAClassPutBackOnAfterItStartedIsNeverMissed() {
        XCTAssertEqual(verdict(gap: true), .unverified)
        XCTAssertEqual(verdict(gap: true, arrived: true), .unverified, "only the minutes after the undo were measured")
        XCTAssertEqual(verdict(gap: true, noLeave: true, arrived: true), .unverified)
        XCTAssertEqual(verdict(gap: true, arrived: true, attended: true), .verified, "enough was seen")
    }

    func testOnlyAnUndoAfterTheStartLeavesAGap() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(NotOnThisWeek.undoLeavesGap(scheduledStart: start, undoneAt: start.addingTimeInterval(-60)))
        XCTAssertFalse(NotOnThisWeek.undoLeavesGap(scheduledStart: start, undoneAt: start))
        XCTAssertTrue(NotOnThisWeek.undoLeavesGap(scheduledStart: start, undoneAt: start.addingTimeInterval(60)))
    }
}
