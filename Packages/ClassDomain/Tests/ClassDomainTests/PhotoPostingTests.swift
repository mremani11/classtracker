import XCTest
@testable import ClassDomain

/// Posting a photo after the camera was closed: until when, and to which Crews.
final class PhotoPostingTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private var newYork: Calendar { calendar("America/New_York") }

    private func date(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        newYork.date(from: DateComponents(year: 2027, month: m, day: d, hour: h, minute: min))!
    }

    private func post(_ id: String, by member: String, at date: Date) -> FeedItem {
        FeedItem(id: FeedItem.photoID(id), memberID: member, createdAt: date, kind: .photo(photoID: id, sessionID: nil, caption: nil))
    }

    func testUntilTheEndOfItsWeek() {
        // Monday 11 to Sunday 17 January.
        let monday = date(1, 11), friday = date(1, 15, 9)
        for (taken, now, isOpen) in [(friday, friday, true), (friday, date(1, 17, 23, 59), true), (friday, date(1, 18), false),
                                     (monday, date(1, 17, 23, 59), true), (date(1, 10, 23, 59), monday, false)] {
            XCTAssertEqual(PhotoPosting.isOpen(takenAt: taken, at: now, calendar: newYork), isOpen, "\(taken) at \(now)")
        }
        // The week is that of where the phone is, as in the feed: in Tokyo it's Monday already.
        XCTAssertFalse(PhotoPosting.isOpen(takenAt: friday, at: date(1, 17, 12), calendar: calendar("Asia/Tokyo")))
        // The clocks change on Sunday 14 March.
        XCTAssertTrue(PhotoPosting.isOpen(takenAt: date(3, 8, 0, 5), at: date(3, 14, 23, 59), calendar: newYork))
        XCTAssertFalse(PhotoPosting.isOpen(takenAt: date(3, 14, 23), at: date(3, 15), calendar: newYork))
    }

    func testOnlyTheCrewsThatDontHaveIt() {
        let taken = date(1, 15, 9), now = date(1, 16)
        func without(_ having: Set<String>, at now: Date) -> [String] {
            PhotoPosting.crewsWithout(crewIDs: ["b", "a", "c"], having: having, takenAt: taken, at: now, calendar: newYork)
        }
        XCTAssertEqual(without([], at: now), ["b", "a", "c"])
        XCTAssertEqual(without(["a", "left"], at: now), ["b", "c"])
        XCTAssertEqual(without(["a", "b", "c"], at: now), [])
        XCTAssertEqual(without([], at: date(1, 18)), [], "last week's")
        XCTAssertEqual(PhotoPosting.crewsWithout(crewIDs: [], having: [], takenAt: taken, at: now, calendar: newYork), [], "in no Crew")
    }

    func testTheFeedKnowsItToo() {
        let taken = date(1, 15, 9)
        let posts = ["a": [post("me_1", by: "me", at: taken)], "b": [post("jo_1", by: "jo", at: taken)],
                     "c": [post("me_2", by: "me", at: taken.addingTimeInterval(60))], "d": []]
        XCTAssertEqual(PhotoPosting.crewsShowing(takenAt: taken, by: "me", posts: posts), ["a"])
    }

    func testWords() {
        XCTAssertEqual(PhotoPosting.button(missing: ["Roomies"]), "Post to Roomies")
        XCTAssertEqual(PhotoPosting.button(missing: ["Roomies", "Lab Rats"]), "Post to Crews")
        XCTAssertEqual(PhotoPosting.done(["Lab Rats"]), "Posted to Lab Rats")
        XCTAssertEqual(PhotoPosting.done(["Lab Rats", "Roomies"]), "Posted to Lab Rats and Roomies")
        XCTAssertEqual(PhotoPosting.done(["A", "B", "C"]), "Posted to 3 Crews")
    }

    /// Opened later, for a photo that some Crews have.
    func testTheChoiceStartsWithTheOnlyOneLeft() {
        let crews = ["a", "b", "c"].map { PhotoAudience.Crew(id: $0, name: $0) }
        XCTAssertEqual(PhotoAudience(crews: crews, alreadyIn: ["a", "c"]).chosen, ["b"])
        XCTAssertEqual(PhotoAudience(crews: crews, alreadyIn: ["a"]).chosen, [], "each has to be picked")
        var two = PhotoAudience(crews: Array(crews.prefix(2)), alreadyIn: ["a"])
        two.toggle("a")
        XCTAssertEqual(two.chosen, ["b"], "never again to the one that has it")
        XCTAssertEqual(PhotoAudience(crews: crews, alreadyIn: ["a", "b", "c"]).chosen, [])
    }

    /// It goes to its old place in the feed, not on top.
    func testAPhotoPostedLaterLooksAsOldAsItIs() {
        let old = post("me_1", by: "me", at: date(1, 12, 9)), newer = post("jo_1", by: "jo", at: date(1, 14, 9))
        XCTAssertEqual(Stories.photos([(crewID: "a", items: [newer, old])]).map(\.photoID), ["jo_1", "me_1"])
    }
}
