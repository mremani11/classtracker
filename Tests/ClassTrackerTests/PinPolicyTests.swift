import XCTest
@testable import ClassTracker

final class PinPolicyTests: XCTestCase {
    /// Los Angeles: Sunday 23:59 local is already Monday in UTC, so a UTC week would get this wrong.
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    /// January 2026: Mon 12 ... Sun 18, Mon 19.
    private func date(_ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: d, hour: h, minute: min))!
    }

    private var threePinsThisWeek: [PinEvent] {
        [PinEvent(photoID: "a", at: date(12, 9)), PinEvent(photoID: "b", at: date(14, 13)), PinEvent(photoID: "c", at: date(18, 23))]
    }

    func testWeekIsMondayToMondayLocal() {
        let w = PinPolicy.week(containing: date(18, 23, 59), calendar: calendar)
        XCTAssertEqual(w.start, date(12, 0))
        XCTAssertEqual(w.end, date(19, 0))
    }

    func testFourthPinRefusedOnSundayNight() {
        let sundayLate = date(18, 23, 59)
        XCTAssertEqual(PinPolicy.slotsUsed(threePinsThisWeek, at: sundayLate, calendar: calendar), 3)
        XCTAssertEqual(PinPolicy.remaining(threePinsThisWeek, at: sundayLate, calendar: calendar), 0)
        XCTAssertEqual(PinPolicy.canPin(photoID: "d", isPinned: false, events: threePinsThisWeek, at: sundayLate, calendar: calendar),
                       .limitReached(nextWeekStarts: date(19, 0)))
    }

    func testNewWeekAtMondayMidnight() {
        let monday = date(19, 0, 0)
        XCTAssertEqual(PinPolicy.remaining(threePinsThisWeek, at: monday, calendar: calendar), 3)
        XCTAssertEqual(PinPolicy.canPin(photoID: "d", isPinned: false, events: threePinsThisWeek, at: monday, calendar: calendar),
                       .allowed(costsSlot: true))
    }

    func testUnpinningDoesNotRefund() {
        // "c" was pinned then unpinned: its slot stays used, so "d" is still refused.
        let sunday = date(18, 23, 30)
        XCTAssertEqual(PinPolicy.canPin(photoID: "d", isPinned: false, events: threePinsThisWeek, at: sunday, calendar: calendar),
                       .limitReached(nextWeekStarts: date(19, 0)))
        // Re-pinning "c" itself the same week is free.
        XCTAssertEqual(PinPolicy.canPin(photoID: "c", isPinned: false, events: threePinsThisWeek, at: sunday, calendar: calendar),
                       .allowed(costsSlot: false))
    }

    func testRepinningSamePhotoCountsOnce() {
        let events = [PinEvent(photoID: "a", at: date(13, 9)), PinEvent(photoID: "a", at: date(13, 10))]
        XCTAssertEqual(PinPolicy.slotsUsed(events, at: date(13, 11), calendar: calendar), 1)
    }

    func testAlreadyPinned() {
        XCTAssertEqual(PinPolicy.canPin(photoID: "a", isPinned: true, events: threePinsThisWeek, at: date(15, 9), calendar: calendar),
                       .alreadyPinned)
    }

    func testLastWeeksPinsDoNotCount() {
        let events = [PinEvent(photoID: "x", at: date(11, 23, 59))]   // Sunday before
        XCTAssertEqual(PinPolicy.remaining(events, at: date(12, 0), calendar: calendar), 3)
    }

    // MARK: Store: pins persist, never expire, cap holds through the real code path

    @MainActor
    func testStoreEnforcesCapAndPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PinStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PhotoStore(directory: dir)
        let meeting = ClassMeeting(id: "bio", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: date(1, 0), termEnd: date(31, 0))
        let occ = ClassOccurrence(meeting: meeting, start: date(13, 10), end: date(13, 10, 50))
        let jpeg = ProcessedPhoto(archive: Data([0xFF, 0xD8, 0xFF]), share: Data([0xFF, 0xD8]))
        let ids = try (0..<4).map { i in try store.add(jpeg, occurrence: occ, takenAt: date(13, 10, i)).id }

        let wed = date(14, 12)
        for id in ids.prefix(3) {
            XCTAssertEqual(store.pin(id, now: wed, calendar: calendar), .allowed(costsSlot: true))
        }
        XCTAssertEqual(store.pin(ids[3], now: wed, calendar: calendar), .limitReached(nextWeekStarts: date(19, 0)))
        store.unpin(ids[0])
        XCTAssertEqual(store.remainingPins(now: wed, calendar: calendar), 0)
        XCTAssertEqual(store.pin(ids[3], now: wed, calendar: calendar), .limitReached(nextWeekStarts: date(19, 0)))
        XCTAssertEqual(store.photos.map(\.id), ids.reversed(), "archive is newest first")

        // Reloaded from disk, weeks later: pins are still there (they never expire), quota is fresh.
        let reloaded = PhotoStore(directory: dir)
        XCTAssertEqual(Set(reloaded.pinnedPhotos.map(\.id)), Set(ids[1...2]))
        XCTAssertEqual(reloaded.photos.count, 4)
        XCTAssertEqual(reloaded.remainingPins(now: date(28, 9), calendar: calendar), 3)
        XCTAssertTrue(reloaded.hasPhoto(occurrenceID: occ.id))
        XCTAssertEqual(reloaded.photos(forOccurrence: occ.id).count, 4)
    }
}
