import XCTest
@testable import ClassDomain

final class FeedTests: XCTestCase {
    let members = [Member(id: "me", displayName: "Me"), Member(id: "sam", displayName: "Sam")]
    // Week of Mon 14 Dec 2026, New York.
    let thursday = at(2026, 12, 17, 16)

    func testWeeklyClearing() {
        let item = { (d: Date) in FeedItem(id: "\(d)", memberID: "me", createdAt: d, kind: .photo(photoID: "p", sessionID: nil)) }
        XCTAssertTrue(Feed.isVisible(item(at(2026, 12, 14, 0, 0)), at: thursday, calendar: newYork))
        XCTAssertFalse(Feed.isVisible(item(at(2026, 12, 13, 23, 59)), at: thursday, calendar: newYork), "last Sunday is gone")
        XCTAssertFalse(Feed.isVisible(item(thursday.adding(minutes: 1)), at: thursday, calendar: newYork), "not yet")
        // Sunday night it is still there; Monday 00:00 it is gone.
        let wed = item(at(2026, 12, 16, 9))
        XCTAssertTrue(Feed.isVisible(wed, at: at(2026, 12, 20, 23, 59), calendar: newYork))
        XCTAssertFalse(Feed.isVisible(wed, at: at(2026, 12, 21), calendar: newYork))
        // Local time decides the week.
        let mondayEarlyAmsterdam = at(2026, 12, 21, 1, 0, amsterdam) // Sunday 19:00 in New York
        XCTAssertTrue(Feed.isVisible(wed, at: mondayEarlyAmsterdam, calendar: newYork))
        XCTAssertFalse(Feed.isVisible(wed, at: mondayEarlyAmsterdam, calendar: amsterdam))
    }

    func testMissedClassesAreNeverPosted() {
        let missed = session(at(2026, 12, 15, 9), present: 5, status: .missed)
        let timedOut = session(at(2026, 12, 14, 9), present: 0, status: .unverified)
        var sessions: [SessionSummary] = []
        for day in [7, 8, 9] { sessions.append(session(at(2026, 12, day, 9))) }
        sessions += [missed, timedOut]
        XCTAssertEqual(missed.scoringState(at: thursday), .counted(attended: false), "the board still counts it")
        XCTAssertTrue(Feed.items(posts: [], cancellations: [], proposals: [], at: thursday, calendar: newYork).isEmpty,
                      "no missed-class or lost-streak posts")
    }

    func testDerivedItemsOrderAndEntries() throws {
        let photo = FeedItem(id: FeedItem.photoID("p1"), memberID: "sam", createdAt: at(2026, 12, 16, 9, 20),
                             kind: .photo(photoID: "p1", sessionID: "s"))
        let oldPhoto = FeedItem(id: FeedItem.photoID("p0"), memberID: "sam", createdAt: at(2026, 12, 11, 9),
                                kind: .photo(photoID: "p0", sessionID: nil))
        let cancellation = Cancellation(id: "c1", posterID: "sam", sessionID: "x", classID: "bio", classLabel: "Bio",
                                        scheduledStart: at(2026, 12, 17, 9), scheduledEnd: at(2026, 12, 17, 10),
                                        postedAt: at(2026, 12, 17, 8))
        var agreed = try Proposals.propose(id: "p", change: .agreement(text: "Pizza"), by: "me", memberIDs: ["me", "sam"],
                                           existing: [], at: at(2026, 12, 15, 12), calendar: newYork)[0]
        agreed = try Proposals.accept(agreed, by: "sam", memberIDs: ["me", "sam"], at: at(2026, 12, 15, 13), calendar: newYork)
        let open = try Proposals.propose(id: "q", change: .season(nil), by: "me", memberIDs: ["me", "sam"],
                                         existing: [], at: at(2026, 12, 15, 14), calendar: newYork)[0]

        let items = Feed.items(posts: [photo, oldPhoto, photo], cancellations: [cancellation],
                               proposals: [agreed, open], at: thursday, calendar: newYork)
        XCTAssertEqual(items.map(\.id), ["cancellation:c1", "photo:p1", "agreement:p"], "newest first, deduplicated")
        XCTAssertEqual(items.last?.kind, .agreementChanged(proposalID: "p"))

        let reactions = [Reaction(itemID: "photo:p1", memberID: "me", emoji: "🔥", createdAt: thursday)]
        let comments = [
            Comment(id: "b", itemID: "photo:p1", authorID: "me", text: "second", createdAt: at(2026, 12, 16, 11)),
            Comment(id: "a", itemID: "photo:p1", authorID: "sam", text: "first", createdAt: at(2026, 12, 16, 10)),
            Comment(id: "d", itemID: "photo:p1", authorID: "jo", text: "gone", createdAt: at(2026, 12, 16, 10),
                    deletedAt: at(2026, 12, 16, 12)),
            // Sam (the photographer) replies to my comment; a reply to the deleted one is hidden with it.
            Comment(id: "r1", itemID: "photo:p1", authorID: "sam", text: "thanks", createdAt: at(2026, 12, 16, 12),
                    replyToID: "b"),
            Comment(id: "r2", itemID: "photo:p1", authorID: "sam", text: "orphan", createdAt: at(2026, 12, 16, 12),
                    replyToID: "d"),
            Comment(id: "r0", itemID: "photo:p1", authorID: "sam", text: "late duplicate", createdAt: at(2026, 12, 16, 13),
                    replyToID: "b"),
        ]
        let entries = Feed.entries(items: items, reactions: reactions, comments: comments)
        XCTAssertEqual(entries[1].comments.map(\.id), ["a", "b"])
        XCTAssertEqual(entries[1].threads.map { $0.reply?.id }, [nil, "r1"], "oldest reply wins")
        XCTAssertEqual(entries[1].messageCount, 3)
        XCTAssertEqual(entries[1].reactions.map(\.emoji), ["🔥"])
        XCTAssertTrue(entries[0].comments.isEmpty)
    }

    func testFeedItemKindCodableIsForwardCompatible() throws {
        let kinds: [FeedItem.Kind] = [
            .photo(photoID: "p", sessionID: nil), .photo(photoID: "p", sessionID: "s"),
            .photo(photoID: "p", sessionID: "s", caption: "front row 😎"),
            .cancellation(cancellationID: "c"), .agreementChanged(proposalID: "p"), .seasonChanged(proposalID: "p"),
        ]
        for kind in kinds {
            let item = FeedItem(id: "i", memberID: "m", createdAt: thursday, kind: kind)
            XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: JSONEncoder().encode(item)), item)
        }
        let future = #"{"id":"i","memberID":"m","createdAt":0,"kind":{"type":"roast","text":"lol"}}"#
        let decoded = try JSONDecoder().decode(FeedItem.self, from: Data(future.utf8))
        XCTAssertEqual(decoded.kind, .unknown(type: "roast"))
        // Items older builds derived (never stored) now decode as unknown, which screens skip.
        let legacy = #"{"id":"i","memberID":"m","createdAt":0,"kind":{"type":"missedClass","sessionID":"s","classID":"c","classLabel":"C"}}"#
        XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: Data(legacy.utf8)).kind, .unknown(type: "missedClass"))
        // A photo post from before captions decodes without one.
        let old = #"{"id":"i","memberID":"m","createdAt":0,"kind":{"type":"photo","photoID":"p"}}"#
        XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: Data(old.utf8)).kind, .photo(photoID: "p", sessionID: nil))
    }

    func testMemberDecodesWithAndWithoutTheRetiredOptOutKey() throws {
        let old = try JSONDecoder().decode(Member.self, from: Data(#"{"id":"a","displayName":"A"}"#.utf8))
        XCTAssertEqual(old, Member(id: "a", displayName: "A"))
        let legacy = #"{"id":"a","displayName":"A","optedOutOfMissedPosts":true}"#
        XCTAssertEqual(try JSONDecoder().decode(Member.self, from: Data(legacy.utf8)), Member(id: "a", displayName: "A"))
        let m = Member(id: "a", displayName: "A")
        XCTAssertEqual(try JSONDecoder().decode(Member.self, from: JSONEncoder().encode(m)), m)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(m), as: UTF8.self).contains("optedOut"))
    }
}
