import XCTest
@testable import ClassDomain

final class RecapTests: XCTestCase {
    // Week of Mon 14 Dec 2026 (New York); the week before starts Mon 7 Dec.
    let week = DateInterval(start: at(2026, 12, 14), end: at(2026, 12, 21))
    let previous = DateInterval(start: at(2026, 12, 7), end: at(2026, 12, 14))
    let crew = ["jo", "sam", "me"]

    /// Mon–Fri at 10:00, attended or not, for one member and class.
    private func days(_ member: String, from monday: Date, _ attended: [Bool], classID: String = "bio") -> [SessionSummary] {
        attended.enumerated().map { i, went in
            session(monday.adding(hours: 24 * Double(i) + 10), present: went ? 50 : 0,
                    status: went ? .verified : .missed, member: member, classID: classID)
        }
    }

    func testWinnersStakeAndTiebreak() {
        var sessions = days("jo", from: week.start, [true, true, true, true, true])
        sessions += days("sam", from: week.start, [true, true, true, true, true])
        sessions += days("me", from: week.start, [true, false, true, false, true])
        // Jo stayed longer on Friday: hours break the tie.
        sessions[4].minutesPresent = 55
        let r = Recaps.build(period: .week, interval: week, memberIDs: crew, sessions: sessions,
                             agreementText: "Lowest % buys coffee", inTheBet: ["sam", "me", "left"],
                             calendar: newYork, at: later)
        XCTAssertEqual(r.winners, ["jo"])
        XCTAssertTrue(r.isFinal)
        XCTAssertTrue(r.hasActivity)
        XCTAssertEqual(r.stake?.text, "Lowest % buys coffee")
        XCTAssertEqual(r.stake?.inTheBet, ["sam", "me"], "people who left aren't in it")
        XCTAssertEqual(r.stake?.onTheHook, ["me"], "lowest among those in the bet, not on the whole board")

        // A real tie (same % and hours) shares the crown.
        sessions[4].minutesPresent = 50
        let tied = Recaps.build(period: .week, interval: week, memberIDs: crew, sessions: sessions, calendar: newYork, at: later)
        XCTAssertEqual(tied.winners, ["jo", "sam"])
        XCTAssertNil(tied.stake, "no Agreement: no stake")
    }

    func testNobodyOnTheHookWithFewerThanTwoInTheBet() {
        let sessions = days("me", from: week.start, [false, false])
        let r = Recaps.build(period: .week, interval: week, memberIDs: crew, sessions: sessions,
                             agreementText: "Stakes", inTheBet: ["me"], calendar: newYork, at: later)
        XCTAssertEqual(r.stake?.onTheHook, [])
    }

    func testTopPostsByEngagement() {
        func post(_ id: String, _ author: String, _ day: Int) -> FeedItem {
            FeedItem(id: FeedItem.photoID(id), memberID: author, createdAt: week.start.adding(hours: 24 * Double(day) + 10),
                     kind: .photo(photoID: id, sessionID: nil))
        }
        let a = post("a", "jo", 0), b = post("b", "sam", 1), c = post("c", "me", 2), d = post("d", "jo", 3)
        let outside = post("old", "jo", -3)
        func react(_ item: FeedItem, _ who: String, _ emoji: String) -> Reaction {
            Reaction(itemID: item.id, memberID: who, emoji: emoji, createdAt: item.createdAt.adding(minutes: 5))
        }
        func comment(_ item: FeedItem, _ who: String, deleted: Bool = false) -> Comment {
            Comment(id: UUID().uuidString, itemID: item.id, authorID: who, text: "nice", createdAt: item.createdAt.adding(minutes: 9),
                    deletedAt: deleted ? item.createdAt.adding(minutes: 10) : nil)
        }
        let reactions = [
            react(a, "sam", "🔥"), react(a, "me", "🔥"), react(a, "jo", "🔥"), // Jo's own reaction doesn't count
            react(b, "me", "👀"), react(b, "me", "😂"), react(b, "me", "🔥"),
            react(c, "jo", "👏"),
            react(outside, "sam", "🔥"), react(outside, "me", "🔥"), react(outside, "me", "😂"),
        ]
        let comments = [
            comment(a, "sam"), comment(a, "jo"), // the author's reply doesn't count
            comment(b, "jo", deleted: true),      // deleted doesn't count
            comment(c, "sam"),
        ]
        let top = Recaps.topPosts(posts: [d, c, b, a, outside], reactions: reactions, comments: comments, in: week)
        // a: 2 reactions + 2×1 comment = 4 (2 people). b: 3 reactions = 3 (1 person). c: 1 + 2 = 3 (2 people). d: 0, left out.
        XCTAssertEqual(top.map(\.item.id), [a.id, c.id, b.id])
        XCTAssertEqual(top.map(\.score), [4, 3, 3])
        XCTAssertEqual(top[0].reactionCount, 2)
        XCTAssertEqual(top[0].commentCount, 1)
        XCTAssertEqual(top[1].people, 2, "c beats b on distinct people")
        XCTAssertEqual(top[2].people, 1)

        // Only the weekly recap ranks posts.
        let month = Recaps.build(period: .month, interval: week, memberIDs: crew, sessions: [],
                                 posts: [a, b, c], reactions: reactions, comments: comments, calendar: newYork, at: later)
        XCTAssertTrue(month.topPosts.isEmpty)
    }

    func testComebackStreakAndMostImproved() {
        // Sam: missed the last bio of the week before, then came back (one credit), and missed and
        // came back again in chem (a second credit).
        var sessions = days("sam", from: previous.start, [true, true, true, false, false])
        sessions += days("sam", from: week.start, [true, true, true, true, true])
        sessions += days("sam", from: week.start, [false, true, true], classID: "chem")
        // Jo: steady, with a longer bio streak.
        sessions += days("jo", from: previous.start, [true, true, true, true, true])
        sessions += days("jo", from: week.start, [true, true, true, true, true])
        // Me: one credit.
        sessions += days("me", from: previous.start, [false, false, false, false, false])
        sessions += days("me", from: week.start, [true, true, true, false, true])

        XCTAssertEqual(Recaps.comebackCredits(for: "sam", sessions: sessions, in: week, at: later).count, 2)
        XCTAssertEqual(Recaps.comebackCredits(for: "me", sessions: sessions, in: week, at: later).count, 2,
                       "back after last week's misses, and again on Friday")
        let r = Recaps.build(period: .week, interval: week, memberIDs: crew, sessions: sessions,
                             improvement: (previous, week), calendar: newYork, at: later)
        // Sam and me both have 2; Sam ranks higher this week.
        XCTAssertEqual(r.biggestComeback?.memberID, "sam")
        XCTAssertEqual(r.biggestComeback?.count, 2)
        XCTAssertEqual(r.biggestComeback?.classLabels, ["BIO", "CHEM"])
        XCTAssertEqual(r.longestStreak?.memberID, "jo")
        XCTAssertEqual(r.longestStreak?.length, 10)
        // Me: 0 % → 80 %. Sam: 60 % → 7/8.
        XCTAssertEqual(r.mostImproved?.memberID, "me")
        XCTAssertEqual(r.mostImproved?.points ?? 0, 80, accuracy: 0.001)
    }

    func testNewBadgesAndWeeksWonInAMonth() {
        // November 2026: Sam wins the first two full weeks, Jo the next two.
        let month = DateInterval(start: at(2026, 11, 1), end: at(2026, 12, 1))
        var sessions: [SessionSummary] = []
        for (monday, winner) in [(at(2026, 11, 2), "sam"), (at(2026, 11, 9), "sam"), (at(2026, 11, 16), "jo"), (at(2026, 11, 23), "jo")] {
            for member in ["jo", "sam"] {
                sessions += days(member, from: monday, member == winner ? [true, true] : [true, false])
            }
        }
        let r = Recaps.build(period: .month, interval: month, memberIDs: ["jo", "sam"], sessions: sessions,
                             calendar: newYork, at: later)
        XCTAssertEqual(r.weeksWon, [Recap.WeeksWon(memberID: "jo", count: 2), Recap.WeeksWon(memberID: "sam", count: 2)])
        // Perfect weeks are badges earned inside the month (every week ends by 30 Nov).
        XCTAssertEqual(r.newBadges.filter { $0.badge.kind == .perfectWeek }.count, 4)
        XCTAssertTrue(r.newBadges.allSatisfy { month.start < $0.badge.earnedAt && $0.badge.earnedAt <= month.end })
    }

    func testPeriodsAndSeasonHalves() {
        let monday = at(2026, 12, 21, 9)
        XCTAssertEqual(Recaps.lastFinishedWeek(before: monday, calendar: newYork), week)
        XCTAssertEqual(Recaps.lastFinishedMonth(before: monday, calendar: newYork),
                       DateInterval(start: at(2026, 11, 1), end: at(2026, 12, 1)))
        let season = Season(id: "s", name: "Spring", start: at(2027, 1, 4), end: at(2027, 5, 3))
        let halves = try? XCTUnwrap(Recaps.seasonHalves(season))
        XCTAssertEqual(halves?.first.start, season.start)
        XCTAssertEqual(halves?.second.end, season.end)
        XCTAssertNil(Recaps.seasonHalves(Season(id: "x", name: "x", start: week.start, end: week.end)))
    }
}
