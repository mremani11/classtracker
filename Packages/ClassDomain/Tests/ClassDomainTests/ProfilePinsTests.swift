import XCTest
@testable import ClassDomain

final class ProfilePinsTests: XCTestCase {
    private func pin(_ id: String, _ pinnedAt: Date) -> PinnedPhoto {
        PinnedPhoto(photoID: id, classLabel: "Bio", takenAt: pinnedAt.adding(hours: -1), pinnedAt: pinnedAt)
    }

    func testNormalisedKeepsTheLatestPinPerPhotoNewestFirst() {
        let a1 = pin("a", at(2026, 12, 14, 10))
        let a2 = pin("a", at(2026, 12, 16, 10))
        let b = pin("b", at(2026, 12, 15, 10))
        XCTAssertEqual(ProfilePins.normalised([a1, b, a2]), [a2, b])
        XCTAssertEqual(ProfilePins.normalised([a2, a1]), [a2])
        XCTAssertEqual(ProfilePins.normalised([]), [])
    }

    func testWeeksGroupMondayToSundayNewestFirstAndHideFuturePins() {
        // Mon 7 Dec, Sun 13 Dec 23:30, Mon 14 Dec 00:00, Wed 16 Dec; now = Wed 16 Dec 12:00.
        let pins = [pin("old", at(2026, 12, 7, 9)), pin("sun", at(2026, 12, 13, 23, 30)),
                    pin("mon", at(2026, 12, 14)), pin("wed", at(2026, 12, 16, 9)),
                    pin("future", at(2026, 12, 16, 18))]
        let weeks = ProfilePins.weeks(pins, at: at(2026, 12, 16, 12), calendar: newYork)
        XCTAssertEqual(weeks.map(\.start), [at(2026, 12, 14), at(2026, 12, 7)])
        XCTAssertEqual(weeks[0].pins.map(\.photoID), ["wed", "mon"])
        XCTAssertEqual(weeks[1].pins.map(\.photoID), ["sun", "old"])
    }

    func testMemberDecodesWithoutPins() throws {
        let json = #"{"id":"a","displayName":"A"}"#.data(using: .utf8)!
        let m = try JSONDecoder().decode(Member.self, from: json)
        XCTAssertEqual(m.pinnedPhotos, [])
        XCTAssertFalse(m.optedOutOfMissedPosts)
        var withPins = m
        withPins.pinnedPhotos = [pin("p", at(2026, 12, 16, 9))]
        XCTAssertEqual(try JSONDecoder().decode(Member.self, from: JSONEncoder().encode(withPins)), withPins)
    }
}
