import XCTest
import ClassDomain
import ClassSync

final class ProfileSyncTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Thursday 17 Dec 2026, 16:00 New York.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    private func makeSync() -> FakeSync {
        let now = self.now
        return FakeSync(seed: SeedData.generate(now: now, calendar: calendar), calendar: calendar, now: { now })
    }

    func testSeededPinsLookAliveAndRespectTheWeeklyCap() {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let pinned = seed.members.filter { !$0.pinnedPhotos.isEmpty }
        XCTAssertGreaterThanOrEqual(pinned.count, 3, "most profiles have pins")
        for m in seed.members {
            XCTAssertEqual(ProfilePins.normalised(m.pinnedPhotos), m.pinnedPhotos, "stored normalised")
            for week in ProfilePins.weeks(m.pinnedPhotos, at: now, calendar: calendar) {
                XCTAssertLessThanOrEqual(week.pins.count, 3, "\(m.id) week \(week.start)")
            }
            let photoIDs = Set(seed.summaries.filter { $0.memberID == m.id }.compactMap(\.photoID))
            for p in m.pinnedPhotos {
                XCTAssertTrue(photoIDs.contains(p.photoID), "pins are the member's own photos")
                XCTAssertLessThanOrEqual(p.pinnedAt, now)
                XCTAssertLessThanOrEqual(p.takenAt, p.pinnedAt)
            }
        }
    }

    func testSetPinnedPhotosAndPhotoData() async throws {
        let sync = makeSync()
        let id = try await sync.publishPhoto(Data([1, 2, 3]),
                                             metadata: PhotoMetadata(sessionID: "s", classID: "calc2",
                                                                     takenAt: now.addingTimeInterval(-60)))
        let data = try await sync.photoData(id)
        XCTAssertEqual(data, Data([1, 2, 3]))
        let missing = try await sync.photoData("seed-photo-1")
        XCTAssertNil(missing, "seeded photos have no bytes")

        let pin = PinnedPhoto(photoID: id, classLabel: "Calculus II", takenAt: now.addingTimeInterval(-60), pinnedAt: now)
        try await sync.setPinnedPhotos([pin, pin])
        let me = try await sync.currentMember()
        XCTAssertEqual(me.pinnedPhotos, [pin])
        try await sync.setPinnedPhotos([])
        let cleared = try await sync.currentMember()
        XCTAssertEqual(cleared.pinnedPhotos, [])
    }

    func testOutsiderCannotSetPins() {
        var snap = SeedData.generate(now: now, calendar: calendar).snapshot
        XCTAssertThrowsError(try snap.setPinnedPhotos([], for: "stranger")) { error in
            XCTAssertEqual(error as? SocialError, .notAMember("stranger"))
        }
    }
}
