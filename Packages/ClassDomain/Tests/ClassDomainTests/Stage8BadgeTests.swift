import XCTest
@testable import ClassDomain

/// Early bird, Full month, Photo streak, Full house (stage 8), and the badges worn on a picture.
final class Stage8BadgeTests: XCTestCase {
    // Mondays in November 2026 (New York).
    let w1 = at(2026, 11, 2), w2 = at(2026, 11, 9)

    private func earned(_ member: String, _ sessions: [SessionSummary], crew: [String] = [],
                        at now: Date = later) -> [Badge] {
        Badges.earned(by: member, sessions: sessions, terms: [], calendar: newYork, at: now, crew: crew)
    }

    private func count(_ kind: BadgeKind, _ member: String, _ sessions: [SessionSummary], crew: [String] = [],
                       at now: Date = later) -> Int {
        earned(member, sessions, crew: crew, at: now).filter { $0.kind == kind }.count
    }

    private func missed(_ s: SessionSummary) -> SessionSummary {
        var out = s
        out.status = .missed
        out.minutesPresent = 0
        return out
    }

    func testNewKindsAreCrewWideAndNotTeasing() {
        for kind in [BadgeKind.earlyBird, .fullMonth, .photoStreak, .fullHouse] {
            XCTAssertFalse(kind.isPerClass)
            XCTAssertFalse(kind.isTeasing)
        }
    }

    // MARK: Early bird

    func testEarlyBirdIsAWeekOfEarlyClassesAllAttended() {
        let early = [session(w1.adding(hours: 8)), session(w1.adding(hours: 48 + 8.5))]
        let badges = earned("me", early).filter { $0.kind == .earlyBird }
        XCTAssertEqual(badges.count, 1)
        XCTAssertEqual(badges.first?.periodStart, w1)
        XCTAssertEqual(badges.first?.earnedAt, w2)
        XCTAssertEqual(badges.first?.classID, "")
        // Later classes that week don't matter.
        XCTAssertEqual(count(.earlyBird, "me", early + [missed(session(w1.adding(hours: 14)))]), 1)
    }

    func testEarlyBirdBoundaries() {
        // One early class isn't enough.
        XCTAssertEqual(count(.earlyBird, "me", [session(w1.adding(hours: 8))]), 0)
        // 9:00 is not early.
        XCTAssertEqual(count(.earlyBird, "me", [session(w1.adding(hours: 8)), session(w1.adding(hours: 48 + 9))]), 0)
        // One early class missed.
        XCTAssertEqual(count(.earlyBird, "me", [session(w1.adding(hours: 8)), missed(session(w1.adding(hours: 56)))]), 0)
        // Not before the week is over, nor while one is still unsure.
        let early = [session(w1.adding(hours: 8)), session(w1.adding(hours: 56))]
        XCTAssertEqual(count(.earlyBird, "me", early, at: w2.adding(minutes: -1)), 0)
        let unsure = [session(w1.adding(hours: 8)),
                      session(w1.adding(hours: 6 * 24 + 8), present: 0, status: .unverified)]
        XCTAssertEqual(count(.earlyBird, "me", unsure, at: w2.adding(hours: 1)), 0)
        // A cancelled early class neither counts nor breaks it.
        let withCancel = early + [session(w1.adding(hours: 4 * 24 + 8), present: 0, status: .missed, isCancelled: true)]
        XCTAssertEqual(count(.earlyBird, "me", withCancel), 1)
    }

    // MARK: Full month

    /// `n` attended 10:00 classes in November, one a day from the 2nd.
    private func november(_ n: Int) -> [SessionSummary] {
        (0..<n).map { session(at(2026, 11, 2 + $0, 10)) }
    }

    func testFullMonthNeedsEveryClassOfACalendarMonth() {
        let badges = earned("me", november(8)).filter { $0.kind == .fullMonth }
        XCTAssertEqual(badges.count, 1)
        XCTAssertEqual(badges.first?.periodStart, at(2026, 11, 1))
        XCTAssertEqual(badges.first?.earnedAt, at(2026, 12, 1))
    }

    func testFullMonthBoundaries() {
        XCTAssertEqual(count(.fullMonth, "me", november(7)), 0, "at least 8 classes")
        var oneMiss = november(12)
        oneMiss[5] = missed(oneMiss[5])
        XCTAssertEqual(count(.fullMonth, "me", oneMiss), 0)
        XCTAssertEqual(count(.fullMonth, "me", november(8), at: at(2026, 11, 30, 23)), 0, "not before the month ends")
        // Test classes don't count toward the 8.
        let withTests = november(7) + [session(at(2026, 11, 20, 10), isTest: true)]
        XCTAssertEqual(count(.fullMonth, "me", withTests), 0)
        // Classes of several courses all count.
        let mixed = november(4) + (0..<4).map { session(at(2026, 11, 20 + $0, 14), classID: "chem") }
        XCTAssertEqual(count(.fullMonth, "me", mixed), 1)
    }

    // MARK: Photo streak

    /// `n` attended classes a day apart from 2 Nov; `photo` says which have an in-class photo.
    private func run(_ n: Int, photo: (Int) -> Bool = { _ in true }) -> [SessionSummary] {
        (0..<n).map { i in
            session(at(2026, 11, 2, 10).adding(hours: 24 * Double(i)), photoID: photo(i) ? "p\(i)" : nil)
        }
    }

    func testPhotoStreakIsTenAttendedClassesInARowWithAPhoto() {
        let badges = earned("me", run(10)).filter { $0.kind == .photoStreak }
        XCTAssertEqual(badges.count, 1)
        XCTAssertEqual(badges.first?.periodStart, at(2026, 11, 2, 10))
        XCTAssertEqual(badges.first?.earnedAt, at(2026, 11, 11, 10, 50))
        XCTAssertEqual(count(.photoStreak, "me", run(9)), 0)
        XCTAssertEqual(count(.photoStreak, "me", run(19)), 1)
        XCTAssertEqual(count(.photoStreak, "me", run(25)), 2, "one for each full ten")
        XCTAssertEqual(Set(earned("me", run(30)).filter { $0.kind == .photoStreak }.map(\.id)).count, 3)
    }

    func testPhotoStreakBreaksOnAClassWithoutAPhoto() {
        // Attended, but by location only: breaks the run.
        XCTAssertEqual(count(.photoStreak, "me", run(15) { $0 != 5 }), 0)
        // A "went" fact from a Crew that didn't get the photo counts like the photo.
        let fanned = run(10).map { s -> SessionSummary in
            var c = s
            c.photoID = nil
            c.classPhotoTaken = true
            return c
        }
        XCTAssertEqual(count(.photoStreak, "me", fanned), 1)
        // A cancelled class in the middle is skipped.
        var withCancel = run(10)
        withCancel.insert(session(at(2026, 11, 5, 15), present: 0, status: .missed, isCancelled: true), at: 4)
        XCTAssertEqual(count(.photoStreak, "me", withCancel), 1)
        // Two runs, two badges.
        XCTAssertEqual(count(.photoStreak, "me", run(21) { $0 != 10 }), 2)
    }

    // MARK: Full house

    private let crew = ["me", "jo", "sam"]

    /// Everyone in `members` has two classes on Tue 3 Nov, attended unless listed in `misses`.
    private func houseDay(_ members: [String], misses: Set<String> = []) -> [SessionSummary] {
        members.flatMap { m in
            [session(at(2026, 11, 3, 9), member: m),
             misses.contains(m) ? missed(session(at(2026, 11, 3, 13), member: m)) : session(at(2026, 11, 3, 13), member: m)]
        }
    }

    func testFullHouseGoesToEveryMember() {
        let sessions = houseDay(crew)
        for m in crew {
            let badges = earned(m, sessions, crew: crew).filter { $0.kind == .fullHouse }
            XCTAssertEqual(badges.count, 1, m)
            XCTAssertEqual(badges.first?.periodStart, at(2026, 11, 3))
            XCTAssertEqual(badges.first?.earnedAt, at(2026, 11, 4))
        }
    }

    func testFullHouseBoundaries() {
        XCTAssertEqual(count(.fullHouse, "me", houseDay(crew, misses: ["sam"]), crew: crew), 0, "one class missed")
        XCTAssertEqual(count(.fullHouse, "me", houseDay(["me", "jo"]), crew: ["me", "jo"]), 0, "at least 3 members")
        XCTAssertEqual(count(.fullHouse, "me", houseDay(["me", "jo"]), crew: crew), 0, "only two had a class that day")
        XCTAssertEqual(count(.fullHouse, "me", houseDay(crew), crew: crew, at: at(2026, 11, 3, 23)), 0,
                       "not before the day is over")
        XCTAssertEqual(count(.fullHouse, "me", houseDay(crew)), 0, "needs the Crew")
        // Still unsure: wait.
        var unsure = houseDay(crew)
        unsure[5] = session(at(2026, 11, 3, 13), present: 0, status: .unverified, member: "sam")
        XCTAssertEqual(count(.fullHouse, "me", unsure, crew: crew, at: at(2026, 11, 4, 1)), 0)
    }

    func testFullHouseOnlyLooksAtMembersWhoHadAClassThatDay() {
        // Dev has no class on Tuesdays (or joined later): the others still filled the house, and Dev
        // doesn't get the badge. So a new member never takes away badges already earned.
        let bigger = crew + ["dev"]
        XCTAssertEqual(count(.fullHouse, "me", houseDay(crew), crew: bigger), 1)
        XCTAssertEqual(count(.fullHouse, "dev", houseDay(crew), crew: bigger), 0)
        // A day off ("Not on this week", cancelled) is the same as no class.
        var off = session(at(2026, 11, 3, 9), present: 0, status: .unverified, member: "dev")
        off.notOnThisWeek = true
        XCTAssertEqual(count(.fullHouse, "me", houseDay(crew) + [off], crew: bigger), 1)
        XCTAssertEqual(count(.fullHouse, "dev", houseDay(crew) + [off], crew: bigger), 0)
        // But a member who had a class and missed it empties it for everyone.
        XCTAssertEqual(count(.fullHouse, "me", houseDay(bigger, misses: ["dev"]), crew: bigger), 0)
        // Someone who left the Crew doesn't count.
        XCTAssertEqual(count(.fullHouse, "me", houseDay(crew + ["ex"], misses: ["ex"]), crew: crew), 1)
    }

    /// Whoever joins sends their whole history: what they missed before isn't the Crew's.
    func testSomeoneJoiningLaterTakesNothingAway() {
        let bigger = crew + ["dev"]
        func badges(_ m: String, _ kind: BadgeKind, _ sessions: [SessionSummary], joined: [String: Date]) -> Int {
            Badges.earned(by: m, sessions: sessions, terms: [], calendar: newYork, at: later, crew: bigger, joined: joined)
                .filter { $0.kind == kind }.count
        }
        let sessions = houseDay(bigger, misses: ["dev"])
        XCTAssertEqual(badges("me", .fullHouse, sessions, joined: ["dev": at(2026, 11, 10)]), 1)
        XCTAssertEqual(badges("dev", .fullHouse, sessions, joined: ["dev": at(2026, 11, 10)]), 0)
        XCTAssertEqual(badges("me", .fullHouse, sessions, joined: ["dev": at(2026, 11, 2)]), 0, "in the Crew by then")
        XCTAssertEqual(badges("me", .fullHouse, sessions, joined: ["dev": at(2026, 11, 3, 10)]), 1, "joined during that day")
        XCTAssertEqual(badges("me", .fullHouse, sessions, joined: ["dev": at(2026, 11, 3)]), 0, "there from its start")
        XCTAssertEqual(badges("me", .fullHouse, sessions, joined: [:]), 0, "not known: as if always there")

        // Getting better: my jump was the biggest until Dev's older, bigger one arrived.
        let bad = missed(session(at(2026, 11, 3, 9))), good = session(at(2026, 11, 3, 13))
        let up = [bad, good, session(at(2026, 11, 10, 9))]                       // 50 → 100
        let dev = [missed(session(at(2026, 11, 3, 9), member: "dev")), session(at(2026, 11, 10, 9), member: "dev")]   // 0 → 100
        XCTAssertEqual(badges("me", .gettingBetter, up, joined: [:]), 1)
        XCTAssertEqual(badges("me", .gettingBetter, up + dev, joined: [:]), 0)
        XCTAssertEqual(badges("me", .gettingBetter, up + dev, joined: ["dev": at(2026, 11, 20)]), 1)
        XCTAssertEqual(badges("me", .gettingBetter, up + dev, joined: ["dev": at(2026, 11, 11)]), 1, "joined during that week")
        XCTAssertEqual(badges("me", .gettingBetter, up + dev, joined: ["dev": at(2026, 11, 9)]), 0)

        // The recap names the same one.
        let week = DateInterval(start: w2, end: at(2026, 11, 16))
        func recap(_ joined: [String: Date]) -> Recap {
            Recaps.build(period: .week, interval: week, memberIDs: bigger, sessions: up + dev,
                         improvement: (Badges.previousWeek(week, calendar: newYork), week), joined: joined, calendar: newYork, at: later)
        }
        XCTAssertEqual(recap(["dev": at(2026, 11, 11)]).mostImproved?.memberID, "me")
        XCTAssertTrue(recap(["dev": at(2026, 11, 11)]).newBadges.contains { $0.memberID == "me" && $0.badge.kind == .gettingBetter })
        XCTAssertEqual(recap([:]).mostImproved?.memberID, "dev")
        let justBegun = Dictionary(uniqueKeysWithValues: bigger.map { ($0, at(2026, 11, 11)) })
        XCTAssertEqual(recap(justBegun).mostImproved?.memberID, "dev", "a Crew that began that week: everyone")

        // I was there first, but my gain is too small for the badge (67 → 80 %): Dev has it, and the recap says so.
        let small: [SessionSummary] = [missed(session(at(2026, 11, 3, 9))), session(at(2026, 11, 3, 13)), session(at(2026, 11, 4, 13))]
            + [missed(session(at(2026, 11, 10, 9)))] + (0..<4).map { session(at(2026, 11, 11 + $0, 9)) }
        let joined = ["dev": at(2026, 11, 11)]
        let mixed = Recaps.build(period: .week, interval: week, memberIDs: bigger, sessions: small + dev,
                                 improvement: (Badges.previousWeek(week, calendar: newYork), week), joined: joined, calendar: newYork, at: later)
        XCTAssertEqual(mixed.mostImproved?.memberID, "dev")
        XCTAssertEqual(badges("me", .gettingBetter, small + dev, joined: joined), 0)
        XCTAssertEqual(badges("dev", .gettingBetter, small + dev, joined: joined), 1)
    }

    /// A whole school year adds up: 30 perfect weeks are 30.
    func testAWholeYearAddsUp() {
        let year = (0..<30).map { session(at(2026, 9, 7, 8).adding(hours: 168 * Double($0))) }
            + (0..<30).map { session(at(2026, 9, 8, 8).adding(hours: 168 * Double($0))) }
        let badges = Badges.earned(by: "me", sessions: year, terms: [], calendar: newYork, at: at(2027, 9, 1))
        let times = Dictionary(uniqueKeysWithValues: Badges.tallies(badges).map { ($0.kind, $0.times) })
        XCTAssertEqual(times[.perfectWeek], 30)
        XCTAssertEqual(times[.earlyBird], 30)
        XCTAssertEqual(times[.tenStreak], 6)
        XCTAssertEqual(Set(badges.map(\.id)).count, badges.count)
    }

    func testABadgeSavedBeforeRoundsStillOpens() throws {
        let old = #"{"kind":"tenStreak","classID":"bio","classLabel":"BIO","earnedAt":100,"periodStart":0}"#
        XCTAssertNil(try JSONDecoder().decode(Badge.self, from: Data(old.utf8)).round)
    }

    func testNewBadgesDontChangeScores() {
        let sessions = houseDay(crew) + run(10)
        let week = Scoring.weekInterval(containing: at(2026, 11, 3), calendar: newYork)
        let before = Scoring.score(for: "me", sessions: sessions, in: week, at: later)
        _ = earned("me", sessions, crew: crew)
        XCTAssertEqual(Scoring.score(for: "me", sessions: sessions, in: week, at: later), before)
    }

    // MARK: Worn badges

    private var shelf: [Badge] {
        [BadgeKind.perfectWeek, .earlyBird, .comeback, .gettingBetter].map {
            Badge(kind: $0, classID: "", classLabel: "", earnedAt: w2, periodStart: w1)
        }
    }

    func testWearUpToThreeEarnedBadges() throws {
        XCTAssertEqual(WornBadges.maxWorn, 3)
        XCTAssertEqual(try WornBadges.validate([.earlyBird, .perfectWeek], earned: shelf), [.earlyBird, .perfectWeek])
        XCTAssertEqual(try WornBadges.validate([.earlyBird, .earlyBird, .comeback], earned: shelf), [.earlyBird, .comeback],
                       "duplicates dropped")
        XCTAssertEqual(try WornBadges.validate([], earned: shelf), [])
        XCTAssertThrowsError(try WornBadges.validate([.earlyBird, .perfectWeek, .comeback, .gettingBetter], earned: shelf)) {
            XCTAssertEqual($0 as? SocialError, .tooManyWornBadges(limit: 3))
        }
        XCTAssertThrowsError(try WornBadges.validate([.fullHouse], earned: shelf)) {
            XCTAssertEqual($0 as? SocialError, .badgeNotEarned)
        }
        // Without a shelf (e.g. the sync layer), only the count and duplicates are checked.
        XCTAssertEqual(try WornBadges.validate([.fullHouse, .fullMonth]), [.fullHouse, .fullMonth])
    }

    func testWornBadgesDecodeFromStringsSkippingUnknownOnes() {
        XCTAssertEqual(WornBadges.kinds(from: ["earlyBird", "someFutureBadge", "comeback", "earlyBird"]),
                       [.earlyBird, .comeback])
        XCTAssertEqual(WornBadges.kinds(from: ["a", "b", "c", "perfectWeek", "comeback", "earlyBird", "fullMonth"]),
                       [.perfectWeek, .comeback, .earlyBird], "never more than 3")
    }

    func testMemberCarriesWornBadges() throws {
        let m = Member(id: "me", displayName: "Me", wornBadges: [.earlyBird])
        XCTAssertEqual(try JSONDecoder().decode(Member.self, from: JSONEncoder().encode(m)).wornBadges, [.earlyBird])
        let old = try JSONDecoder().decode(Member.self, from: Data(#"{"id":"u","displayName":"Sam"}"#.utf8))
        XCTAssertEqual(old.wornBadges, [])
        let future = try JSONDecoder().decode(Member.self,
                                              from: Data(#"{"id":"u","displayName":"Sam","wornBadges":["x","comeback"]}"#.utf8))
        XCTAssertEqual(future.wornBadges, [.comeback])
    }
}
