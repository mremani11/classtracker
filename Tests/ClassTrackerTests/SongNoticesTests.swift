import XCTest
import ClassSync
@testable import ClassTracker

/// "Your photo is posted, but the song couldn't go with it": kept until a screen has said it.
@MainActor
final class SongNoticesTests: XCTestCase {
    func testANoticeWaitsAlsoAfterARelaunchUntilItWasSaid() throws {
        let suite = "ct-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let notices = SongNotices(defaults: defaults)
        XCTAssertNil(notices.message)
        for crew in ["lab", "room"] { notices.add(.init(photoID: "me_\(crew)", crewID: crew, title: "Front Row")) }
        notices.add(.init(photoID: "me_lab", crewID: "lab", title: "Front Row"))
        let again = SongNotices(defaults: defaults)
        XCTAssertEqual(again.waiting.map(\.crewID), ["lab", "room"])
        XCTAssertEqual(again.message, "Your photo is posted, but “Front Row” couldn’t go with it.", "once, not per Crew")
        again.clear()
        XCTAssertNil(again.message)
        XCTAssertNil(SongNotices(defaults: defaults).message)
    }

    func testSeveralSongsAreSaidTogether() {
        let two = ["A", "B"].map { SongNotices.Notice(photoID: $0, crewID: "lab", title: $0) }
        XCTAssertEqual(SongNotices.message(for: two), "Your photos are posted, but their songs couldn’t go with them.")
    }

    func testFakeDataNeverAsksApple() {
        let was = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        defer { UserDefaults.standard.set(was, forKey: DataFlags.useFakeDataKey) }
        DataFlags.useFakeData = true
        XCTAssertTrue(SongSearch.current is FakeSongSearch)
        DataFlags.useFakeData = false
        XCTAssertTrue(SongSearch.current is AppleSongSearch)
    }
}
