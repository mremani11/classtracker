import XCTest
@testable import ClassDomain

/// What a finished class becomes with location on: never Missed when the phone couldn't have seen it.
final class LocationVerdictTests: XCTestCase {
    private func verdict(place: Bool = true, gap: Bool = false, late: Bool = false, noLeave: Bool = false,
                         arrived: Bool = false, attended: Bool = false, watching: Bool = true) -> SessionStatus {
        LocationVerdict.status(hasPlace: place, partUnwatched: gap, checkedInLate: late, leaveUnseen: noLeave,
                               sawArrival: arrived, attended: attended, appWasWatching: watching)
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

    func testAClassWithoutAPlaceIsNeverMissed() {
        XCTAssertEqual(verdict(place: false), .unverified)
        XCTAssertEqual(verdict(place: false, watching: false), .unverified)
        XCTAssertEqual(verdict(place: false, arrived: true), .unverified)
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
