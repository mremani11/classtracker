import XCTest
import ClassSync
@testable import ClassTracker

/// "Posted to Lab Rats, without the song": kept until a screen has said it.
@MainActor
final class SongNoticesTests: XCTestCase {
    func testANoticeWaitsAlsoAfterARelaunchUntilItWasSaid() throws {
        let suite = "ct-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let notices = SongNotices(defaults: defaults)
        XCTAssertEqual(notices.posts, [])
        let monday = Date(timeIntervalSince1970: 1_797_523_200.25), later = monday.addingTimeInterval(60)
        for crew in ["lab", "room"] { notices.add(.init(photoID: "me_\(crew)", crewID: crew, takenAt: monday)) }
        notices.add(.init(photoID: "me_lab", crewID: "lab", takenAt: monday))
        notices.add(.init(photoID: "me_2", crewID: "lab", takenAt: later))

        let again = SongNotices(defaults: defaults)
        XCTAssertEqual(again.posts, [.init(takenAt: monday, crewIDs: ["lab", "room"]), .init(takenAt: later, crewIDs: ["lab"])],
                       "one entry per photo")
        let shown = again.posts[0]
        again.add(.init(photoID: "me_gym", crewID: "gym", takenAt: monday))
        again.said(shown)
        XCTAssertEqual(again.posts, [.init(takenAt: later, crewIDs: ["lab"]), .init(takenAt: monday, crewIDs: ["gym"])],
                       "a Crew that answered while it was being said comes after")
        for post in again.posts { again.said(post) }
        XCTAssertEqual(SongNotices(defaults: defaults).posts, [])
        XCTAssertNil(defaults.data(forKey: SongNotices.key))
    }

    func testADeletedPhotoAndACrewILeftAreNotSaid() throws {
        let suite = "ct-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let notices = SongNotices(defaults: defaults), day = Date(timeIntervalSince1970: 1_797_523_200)
        for (photo, crew) in [("a", "lab"), ("b", "lab"), ("c", "room")] {
            notices.add(.init(photoID: photo, crewID: crew, takenAt: day))
        }
        notices.forget(photoID: "a", crewID: "lab")
        XCTAssertEqual(SongNotices(defaults: defaults).waiting.map(\.photoID), ["b", "c"])
        notices.forget(crewID: "lab")
        XCTAssertEqual(SongNotices(defaults: defaults).waiting.map(\.photoID), ["c"])
        notices.forget(photoID: "c", crewID: "room")
        XCTAssertNil(defaults.data(forKey: SongNotices.key))
    }

    /// Only `UITestHooks` changes it: with example people on, "Add a song" once found made-up songs only.
    func testTheSearchIsRealWithAndWithoutFakeData() {
        let was = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        defer { UserDefaults.standard.set(was, forKey: DataFlags.useFakeDataKey) }
        for fake in [true, false] {
            DataFlags.useFakeData = fake
            XCTAssertTrue(SongSearch.current is RealSongSearch, "fake data: \(fake)")
        }
    }
}
