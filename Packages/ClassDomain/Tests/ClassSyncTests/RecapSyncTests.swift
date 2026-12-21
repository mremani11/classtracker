import XCTest
import ClassDomain
import ClassSync

final class RecapSyncTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// Monday 21 Dec 2026, 9:00 New York: the first open after last week closed.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))! }

    func testSeededLastWeekRecap() throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let snap = seed.snapshot
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: calendar)
        let recap = try XCTUnwrap(snap.recap(.week, containing: lastWeek.start, at: now, calendar: calendar))
        XCTAssertEqual(recap.interval, lastWeek)
        XCTAssertTrue(recap.isFinal)
        XCTAssertTrue(recap.hasActivity)
        XCTAssertFalse(recap.winners.isEmpty)
        XCTAssertEqual(recap.stake?.text, seed.group.agreement)
        XCTAssertEqual(recap.stake?.inTheBet, ["sam", "riley", "casey"])
        XCTAssertFalse(recap.stake?.onTheHook.isEmpty ?? true)
        XCTAssertEqual(recap.topPosts.count, 3)
        XCTAssertEqual(recap.topPosts.map(\.score), recap.topPosts.map(\.score).sorted(by: >))
        XCTAssertTrue(recap.topPosts.allSatisfy { lastWeek.contains($0.item.createdAt) })
        // Last week's posts are not in this week's feed.
        let feed = Set(snap.feedItems(at: now, calendar: calendar).map(\.id))
        XCTAssertTrue(recap.topPosts.allSatisfy { !feed.contains($0.item.id) })
    }

    func testSeededStoryEarnsTheNewBadges() {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let ids = seed.members.map(\.id)
        let sam = Badges.earned(by: "sam", sessions: seed.snapshot.summaries, terms: [], calendar: calendar,
                                at: now, crew: ids).map(\.kind)
        XCTAssertTrue(sam.contains(.sleepInSpecialist))
        XCTAssertTrue(sam.contains(.comeback))
        XCTAssertTrue(sam.contains(.gettingBetter))
        let alex = Badges.earned(by: "alex", sessions: seed.snapshot.summaries, terms: [], calendar: calendar,
                                 at: now, crew: ids).map(\.kind)
        XCTAssertTrue(alex.contains(.eightAMWarrior), "Alex never misses 8 a.m. Calculus")
    }

    func testMonthAndSeasonRecaps() throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let snap = seed.snapshot
        let month = Recaps.lastFinishedMonth(before: now, calendar: calendar)
        let m = try XCTUnwrap(snap.recap(.month, containing: month.start, at: now, calendar: calendar))
        XCTAssertTrue(m.topPosts.isEmpty)
        XCTAssertFalse(m.weeksWon.isEmpty)
        XCTAssertNil(snap.recap(.season, containing: now.addingTimeInterval(-30 * 86_400), at: now, calendar: calendar),
                     "no season in force back then")
        let s = try XCTUnwrap(snap.recap(.season, containing: now, season: seed.season, at: now, calendar: calendar))
        XCTAssertEqual(s.seasonName, seed.season.name)
        XCTAssertFalse(s.isFinal)
    }

    func testFirstAgreementIsPostedAtOnceAndSignedByItsProposer() throws {
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
        var snap = GroupSnapshot(group: FriendGroup(id: "g", name: "Crew", memberIDs: ["a", "b", "c"], agreement: ""),
                                 members: ["a", "b", "c"].map { Member(id: $0, displayName: $0) }, summaries: [])
        XCTAssertFalse(snap.hasAgreement(at: wednesday))
        XCTAssertThrowsError(try snap.signAgreement(by: "b", at: wednesday, calendar: calendar)) {
            XCTAssertEqual($0 as? SocialError, .noAgreementToSign)
        }
        // A season with no bet still needs everyone.
        let season = try snap.propose(id: "s", change: .season(nil), by: "a", at: wednesday, calendar: calendar)[0]
        XCTAssertTrue(season.isOpen)
        XCTAssertEqual(snap.waitingOn(season), ["b", "c"])

        let first = try snap.propose(id: "p", change: .agreement(text: "Loser buys coffee"), by: "a",
                                     at: wednesday, calendar: calendar)[0]
        XCTAssertEqual(first.outcome, .agreed)
        XCTAssertEqual(snap.signers, ["a"])
        XCTAssertTrue(snap.hasAgreement(at: wednesday))
        XCTAssertEqual(snap.inTheBet(at: wednesday), [], "nothing in force until Monday")
        let monday = Scoring.weekInterval(containing: wednesday, calendar: calendar).end
        XCTAssertEqual(snap.inTheBet(at: monday), ["a"])
        // B signs; the open season proposal now waits only on the people in the bet.
        try snap.signAgreement(by: "b", at: wednesday, calendar: calendar)
        XCTAssertEqual(snap.waitingOn(snap.proposal("s")!), ["b"])
        XCTAssertThrowsError(try snap.acceptProposal("s", by: "c", at: wednesday, calendar: calendar)) {
            XCTAssertEqual($0 as? SocialError, .notInTheBet)
        }
        XCTAssertEqual(try snap.acceptProposal("s", by: "b", at: wednesday, calendar: calendar).outcome, .agreed)
        // A later change needs both signers.
        let change = try snap.propose(id: "p2", change: .agreement(text: "Loser buys pizza"), by: "b",
                                      at: monday, calendar: calendar)[0]
        XCTAssertTrue(change.isOpen)
        XCTAssertEqual(snap.waitingOn(change), ["a"])
    }

    func testFakeSyncSignAndRoundTrip() async throws {
        let t = now
        let sync = FakeSync(seed: SeedData.generate(now: t, calendar: calendar), calendar: calendar, now: { t })
        try await sync.signAgreement()
        let snap = await sync.snapshot()
        XCTAssertNotNil(snap.signature("alex"))
        let decoded = try JSONDecoder().decode(GroupSnapshot.self, from: JSONEncoder().encode(snap))
        XCTAssertEqual(decoded.signatures, snap.signatures)
    }
}
