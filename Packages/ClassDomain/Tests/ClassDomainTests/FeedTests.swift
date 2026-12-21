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

    func testMissedClassAutoPostsAndOptOut() {
        let missed = session(at(2026, 12, 15, 9), present: 5, status: .missed)
        let attended = session(at(2026, 12, 16, 9))
        let timedOut = session(at(2026, 12, 14, 9), present: 0, status: .unverified)
        let pending = session(at(2026, 12, 17, 9), present: 0, status: .unverified)
        let cancelled = session(at(2026, 12, 16, 11), present: 0, status: .missed, isCancelled: true)
        let test = session(at(2026, 12, 16, 12), present: 0, status: .missed, isTest: true)
        let sessions = [missed, attended, timedOut, pending, cancelled, test]

        let items = Feed.items(posts: [], members: members, summaries: sessions, cancellations: [], proposals: [],
                               at: thursday, calendar: newYork)
        XCTAssertEqual(Set(items.map(\.id)), [FeedItem.missedClassID(memberID: "me", sessionID: missed.id),
                                              FeedItem.missedClassID(memberID: "me", sessionID: timedOut.id)])
        let timedOutItem = items.first { $0.id.hasSuffix(timedOut.id) }!
        XCTAssertEqual(timedOutItem.createdAt, timedOut.unverifiedDeadline, "dated when it became missed")
        XCTAssertEqual(items.first { $0.id.hasSuffix(missed.id) }?.kind,
                       .missedClass(sessionID: missed.id, classID: "bio", classLabel: "BIO"))

        let optedOut = [Member(id: "me", displayName: "Me", optedOutOfMissedPosts: true)]
        XCTAssertTrue(Feed.items(posts: [], members: optedOut, summaries: sessions, cancellations: [], proposals: [],
                                 at: thursday, calendar: newYork).isEmpty)
        // Not a current member: nothing.
        XCTAssertTrue(Feed.missedClassItems(members: [members[1]], summaries: sessions, at: thursday).isEmpty)
    }

    func testLostStreakFromStreaks() {
        // Three attended, then a miss: a lost streak of 3. Then two attended and a miss: too short.
        var sessions: [SessionSummary] = []
        for day in [7, 8, 9] { sessions.append(session(at(2026, 12, day, 9))) }
        let breaker = session(at(2026, 12, 14, 9), present: 0, status: .missed)
        sessions.append(breaker)
        for day in [15, 16] { sessions.append(session(at(2026, 12, day, 9))) }
        sessions.append(session(at(2026, 12, 17, 9), present: 0, status: .missed))
        // Cancelled and other-class sessions in between don't matter.
        sessions.append(session(at(2026, 12, 10, 9), present: 0, status: .missed, isCancelled: true))
        sessions.append(session(at(2026, 12, 10, 11), present: 0, status: .missed, classID: "chem"))

        let streaks = Feed.lostStreakItems(members: members, summaries: sessions, at: thursday)
        XCTAssertEqual(streaks.count, 1)
        XCTAssertEqual(streaks[0].id, FeedItem.lostStreakID(memberID: "me", sessionID: breaker.id))
        XCTAssertEqual(streaks[0].kind, .lostStreak(sessionID: breaker.id, classID: "bio", classLabel: "BIO", length: 3))
        XCTAssertEqual(streaks[0].createdAt, breaker.scheduledEnd)
        XCTAssertEqual(Feed.lostStreakItems(members: members, summaries: sessions, at: thursday, minimum: 2).count, 2)
        // It matches what Streaks reports as best.
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: sessions, at: thursday).best, 3)
        let optedOut = [Member(id: "me", displayName: "Me", optedOutOfMissedPosts: true)]
        XCTAssertTrue(Feed.lostStreakItems(members: optedOut, summaries: sessions, at: thursday).isEmpty)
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

        let items = Feed.items(posts: [photo, oldPhoto, photo], members: members, summaries: [],
                               cancellations: [cancellation], proposals: [agreed, open], at: thursday, calendar: newYork)
        XCTAssertEqual(items.map(\.id), ["cancellation:c1", "photo:p1", "agreement:p"], "newest first, deduplicated")
        XCTAssertEqual(items.last?.kind, .agreementChanged(proposalID: "p"))

        let reactions = [Reaction(itemID: "photo:p1", memberID: "me", emoji: "🔥", createdAt: thursday)]
        let comments = [
            Comment(id: "b", itemID: "photo:p1", authorID: "me", text: "second", createdAt: at(2026, 12, 16, 11)),
            Comment(id: "a", itemID: "photo:p1", authorID: "sam", text: "first", createdAt: at(2026, 12, 16, 10)),
            Comment(id: "d", itemID: "photo:p1", authorID: "sam", text: "gone", createdAt: at(2026, 12, 16, 10),
                    deletedAt: at(2026, 12, 16, 12)),
        ]
        let entries = Feed.entries(items: items, reactions: reactions, comments: comments)
        XCTAssertEqual(entries[1].comments.map(\.id), ["a", "b"])
        XCTAssertEqual(entries[1].reactions.map(\.emoji), ["🔥"])
        XCTAssertTrue(entries[0].comments.isEmpty)
    }

    func testFeedItemKindCodableIsForwardCompatible() throws {
        let kinds: [FeedItem.Kind] = [
            .photo(photoID: "p", sessionID: nil), .photo(photoID: "p", sessionID: "s"),
            .missedClass(sessionID: "s", classID: "c", classLabel: "C"),
            .lostStreak(sessionID: "s", classID: "c", classLabel: "C", length: 4),
            .cancellation(cancellationID: "c"), .agreementChanged(proposalID: "p"), .seasonChanged(proposalID: "p"),
        ]
        for kind in kinds {
            let item = FeedItem(id: "i", memberID: "m", createdAt: thursday, kind: kind)
            XCTAssertEqual(try JSONDecoder().decode(FeedItem.self, from: JSONEncoder().encode(item)), item)
        }
        let future = #"{"id":"i","memberID":"m","createdAt":0,"kind":{"type":"roast","text":"lol"}}"#
        let decoded = try JSONDecoder().decode(FeedItem.self, from: Data(future.utf8))
        XCTAssertEqual(decoded.kind, .unknown(type: "roast"))
    }

    func testMemberDecodesWithoutOptOutKey() throws {
        let old = try JSONDecoder().decode(Member.self, from: Data(#"{"id":"a","displayName":"A"}"#.utf8))
        XCTAssertFalse(old.optedOutOfMissedPosts)
        let m = Member(id: "a", displayName: "A", optedOutOfMissedPosts: true)
        XCTAssertEqual(try JSONDecoder().decode(Member.self, from: JSONEncoder().encode(m)), m)
    }
}
