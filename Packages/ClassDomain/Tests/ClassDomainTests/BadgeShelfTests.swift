import XCTest
@testable import ClassDomain

final class BadgeShelfTests: XCTestCase {
    // Wednesday 16 Dec 2026, New York.
    let now = at(2026, 12, 16, 18)
    let monday = at(2026, 12, 14)

    private func badge(_ kind: BadgeKind, _ start: Date, _ earned: Date, classID: String = "") -> Badge {
        Badge(kind: kind, classID: classID, classLabel: classID.uppercased(), earnedAt: earned, periodStart: start)
    }

    private func weekly(_ kind: BadgeKind, weeksAgo n: Double, classID: String = "") -> Badge {
        badge(kind, monday.adding(hours: -n * 168), monday.adding(hours: -(n - 1) * 168), classID: classID)
    }

    private func shelf(_ badges: [Badge], worn: [BadgeKind] = [], sessions: [SessionSummary] = [], coming: Int = 0) -> BadgeShelf {
        BadgeShelf.build(badges: badges, worn: worn, memberID: "me", sessions: sessions, comingThisMonth: coming,
                         calendar: newYork, at: now)
    }

    func testTheShelfShowsEveryBadgeOnce() {
        let s = shelf([weekly(.comeback, weeksAgo: 1), weekly(.perfectWeek, weeksAgo: 2),
                       weekly(.perfectWeek, weeksAgo: 1)],
                      worn: [.gettingBetter])
        XCTAssertEqual(s.earned.map(\.kind), [.perfectWeek, .comeback, .gettingBetter], "in the drawn order")
        XCTAssertEqual(s.earned.map(\.times), [2, 1, 0], "worn but from another Crew")
        XCTAssertEqual(s.earned.first?.latest?.periodStart, monday.adding(hours: -168))
        XCTAssertEqual(s.stillToGet.map(\.kind), [.earlyBird, .fullMonth, .photoStreak, .fullHouse, .tenStreak, .eightAMWarrior, .fullTerm],
                       "nobody is told to get the teasing one")
        XCTAssertEqual(Set(BadgeShelf.order), Set(BadgeKind.allCases))
        XCTAssertEqual(BadgeShelf.order.count, BadgeKind.allCases.count)
        XCTAssertTrue(shelf([weekly(.sleepInSpecialist, weeksAgo: 1)]).earned.contains { $0.kind == .sleepInSpecialist })
    }

    func testHowCloseTheNextOnesAre() {
        func cls(_ day: Int, photo: Bool = true, went: Bool = true, classID: String = "bio") -> SessionSummary {
            session(at(2026, 12, day, 10), status: went ? .verified : .missed, classID: classID, photoID: photo ? "p\(day)" : nil)
        }
        func progress(_ kind: BadgeKind, _ sessions: [SessionSummary], coming: Int = 0) -> BadgeShelf.Progress? {
            shelf([], sessions: sessions, coming: coming).stillToGet.first { $0.kind == kind }?.progress
        }
        let good = [cls(1), cls(2, photo: false), cls(3), cls(4, classID: "econ"), cls(7)]
        XCTAssertEqual(progress(.fullMonth, good, coming: 7), .classes(done: 5, of: 12))
        XCTAssertEqual(progress(.fullMonth, good, coming: 1), .classes(done: 5, of: 8), "at least eight")
        XCTAssertEqual(progress(.fullMonth, good + [cls(8, photo: false, went: false)], coming: 7), .nextMonth)
        XCTAssertEqual(progress(.photoStreak, good), .classes(done: 3, of: 10), "since the one without a photo")
        XCTAssertEqual(progress(.tenStreak, good), .inClass(label: "BIO", done: 4, of: 10))
        XCTAssertNil(progress(.tenStreak, []))
        XCTAssertNil(progress(.fullHouse, good))
        XCTAssertEqual(progress(.photoStreak, []), .classes(done: 0, of: 10))
    }

    func testALostClassEndsTheMonth() {
        func cls(_ month: Int, _ day: Int, cancelled: Bool = false) -> SessionSummary {
            var s = session(at(2026, month, day, 10), status: .verified, classID: "bio")
            s.isCancelled = cancelled
            return s
        }
        func fullMonth(lost: [SessionSummary]) -> BadgeShelf.Progress? {
            BadgeShelf.build(badges: [], worn: [], memberID: "me", sessions: [cls(12, 1), cls(12, 3)], lost: lost, comingThisMonth: 7,
                             calendar: newYork, at: now).stillToGet.first { $0.kind == .fullMonth }?.progress
        }
        XCTAssertEqual(fullMonth(lost: []), .classes(done: 2, of: 9))
        XCTAssertEqual(fullMonth(lost: [cls(12, 2)]), .nextMonth)
        XCTAssertEqual(fullMonth(lost: [cls(11, 30)]), .classes(done: 2, of: 9), "that was last month")
        XCTAssertEqual(fullMonth(lost: [cls(12, 2, cancelled: true)]), .classes(done: 2, of: 9), "a cancelled one never counted")
    }

    func testWearingUpToThree() throws {
        let earned = [BadgeKind.perfectWeek, .comeback, .gettingBetter, .earlyBird].map { weekly($0, weeksAgo: 1) }
        XCTAssertEqual(try BadgeShelf.toggling(.comeback, worn: [.perfectWeek], earned: earned), [.perfectWeek, .comeback])
        XCTAssertEqual(try BadgeShelf.toggling(.perfectWeek, worn: [.perfectWeek, .comeback], earned: earned), [.comeback])
        XCTAssertThrowsError(try BadgeShelf.toggling(.fullHouse, worn: [], earned: earned)) { XCTAssertEqual($0 as? SocialError, .badgeNotEarned) }
        XCTAssertThrowsError(try BadgeShelf.toggling(.earlyBird, worn: [.perfectWeek, .comeback, .gettingBetter], earned: earned)) {
            XCTAssertEqual($0 as? SocialError, .tooManyWornBadges(limit: 3))
        }
        // One from another Crew's shelf stays on, and can come off.
        XCTAssertEqual(try BadgeShelf.toggling(.comeback, worn: [.fullHouse], earned: earned), [.fullHouse, .comeback])
        XCTAssertEqual(try BadgeShelf.toggling(.fullHouse, worn: [.fullHouse], earned: []), [])
    }

    private func first(_ badges: [Badge], seen: Set<String>?) -> [Badge] {
        BadgeShelf.newOnes(badges, seen: seen, last: yesterday, at: now).first
    }

    private func again(_ badges: [Badge], seen: Set<String>?) -> [BadgeShelf.Again] {
        BadgeShelf.newOnes(badges, seen: seen, last: yesterday, at: now).again
    }

    /// I looked on Tuesday, with this Crew on screen.
    private var yesterday: BadgeShelf.LastLook {
        .init(inThisCrew: now.adding(hours: -24), anywhere: now.adding(hours: -24))
    }

    /// Full houses on the last `n` finished days, the newest first.
    private func houses(_ n: Int) -> [Badge] {
        (1...n).map { badge(.fullHouse, at(2026, 12, 16 - $0), at(2026, 12, 17 - $0)) }
    }

    func testTheFirstOfAKindGetsTheBigMoment() {
        let comeback = weekly(.comeback, weeksAgo: 1), better = weekly(.gettingBetter, weeksAgo: 1)
        XCTAssertEqual(first([comeback], seen: []), [comeback])
        XCTAssertEqual(first([comeback], seen: [comeback.id]), [])
        XCTAssertEqual(first([comeback, better], seen: []).count, 2)
        XCTAssertEqual(first([comeback, better], seen: nil).count, 1, "not a queue on the first day")
        XCTAssertEqual(first([weekly(.comeback, weeksAgo: 4)], seen: []), [], "too long ago")
        XCTAssertEqual(first([weekly(.sleepInSpecialist, weeksAgo: 1)], seen: []), [])
        XCTAssertEqual(first([weekly(.perfectWeek, weeksAgo: 1)], seen: []), [weekly(.perfectWeek, weeksAgo: 1)])
        // Two of a new kind since I last looked: one moment, the newest.
        let days = [2.0, 1].map { badge(.fullHouse, monday.adding(hours: -24 * $0), monday.adding(hours: -24 * ($0 - 1))) }
        XCTAssertEqual(first(days, seen: []), [days[1]])
        XCTAssertEqual(again(days, seen: []), [])
        // Never more than three, however many come at once.
        let many = [BadgeKind.comeback, .gettingBetter, .perfectWeek, .earlyBird, .fullMonth].map { weekly($0, weeksAgo: 1) }
        XCTAssertEqual(first(many, seen: []).count, 3)
    }

    /// One full screen an opening: the others stay new until theirs, also when I earn one of them again meanwhile.
    func testWhatHasNoRoomComesLater() {
        let kinds: [BadgeKind] = [.comeback, .perfectWeek, .fullMonth]
        var earned = kinds.map { weekly($0, weeksAgo: 2) }, seen: Set<String> = [], shown: [Badge] = []
        for opening in 0..<4 {
            if opening == 1 {
                let waiting = kinds.filter { kind in !shown.contains { $0.kind == kind } }
                earned += waiting.map { weekly($0, weeksAgo: 1) }
            }
            let none = BadgeShelf.newOnes(earned, seen: seen, last: yesterday, fullScreens: 0, at: now)
            XCTAssertEqual(none.first, [], "the recap was this opening's")
            XCTAssertEqual(none.later.count, 3 - shown.count)
            let new = BadgeShelf.newOnes(earned, seen: seen, last: yesterday, fullScreens: 1, at: now)
            XCTAssertEqual(new.first.count, opening < 3 ? 1 : 0)
            XCTAssertEqual(new.again, [], "a first one doesn't turn into a repeat by waiting")
            shown += new.first
            seen.formUnion((BadgeShelf.seenWithoutAMoment(earned, new: new, at: now) + new.first).map(\.id))
        }
        XCTAssertEqual(Set(shown.map(\.kind)), Set(kinds), "nothing got lost")
    }

    /// The very first look celebrates one. If that one has to wait, it's still only that one next time.
    func testTheFirstLookCanWaitToo() {
        let earned = [weekly(.comeback, weeksAgo: 1), weekly(.perfectWeek, weeksAgo: 1)]
        let new = BadgeShelf.newOnes(earned, seen: nil, fullScreens: 0, at: now)
        XCTAssertEqual(new.first, [])
        XCTAssertEqual(new.later.count, 1)
        let seen = Set(BadgeShelf.seenWithoutAMoment(earned, new: new, at: now).map(\.id))
        XCTAssertEqual(first(earned, seen: seen), new.later)
    }

    /// A Crew's badge is news compared with the last look, so that look stays the last one while it waits.
    func testALookThatPutsACrewsBadgeOffDoesntCount() {
        let better = weekly(.gettingBetter, weeksAgo: 1), comeback = weekly(.comeback, weeksAgo: 1)
        XCTAssertFalse(BadgeShelf.NewOnes(first: [comeback], later: [better]).countsAsALook)
        XCTAssertTrue(BadgeShelf.NewOnes(first: [better], later: [comeback]).countsAsALook)
        XCTAssertTrue(BadgeShelf.NewOnes().countsAsALook)
    }

    func testEarningOneAgainSaysTheNewCount() {
        let fifteen = (1...15).map { weekly(.perfectWeek, weeksAgo: Double($0)) }
        let old = Set(fifteen.dropFirst().map(\.id))
        XCTAssertEqual(again(fifteen, seen: old), [.init(badge: fifteen[0], times: 15)])
        XCTAssertEqual(first(fifteen, seen: old), [], "no full screen")
        XCTAssertEqual(again(fifteen, seen: old.union([fifteen[0].id])), [], "once")
        // Several at once are one list, a kind only once, with the count on the shelf.
        let early = (1...9).map { weekly(.earlyBird, weeksAgo: Double($0)) }
        let both = again(fifteen + early, seen: old.union(early.dropFirst().map(\.id)))
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual(Set(both.map(\.times)), [15, 9])
        XCTAssertEqual(Set(both.map(\.badge)), [fifteen[0], early[0]])
        // Slept in again: nothing.
        XCTAssertEqual(again((1...3).map { weekly(.sleepInSpecialist, weeksAgo: Double($0)) }, seen: []), [])
    }

    /// A photo finishes a streak during class; the badge is dated at the end of it.
    func testABadgeDatedLaterIsNotSeenYet() {
        let end = now.adding(hours: 0.5), after = now.adding(hours: 1)
        for kind in [BadgeKind.tenStreak, .photoStreak] {
            let old = Badge(kind: kind, classID: "bio", classLabel: "BIO", earnedAt: monday, periodStart: monday.adding(hours: -900))
            let new = Badge(kind: kind, classID: "bio", classLabel: "BIO", earnedAt: end, periodStart: monday.adding(hours: -900), round: 2)
            // The first one, and another round of one I have.
            for earned in [[new], [old, new]] {
                let before = Set(earned.filter { $0 == old }.map(\.id))
                let during = BadgeShelf.newOnes(earned, seen: before, last: yesterday, at: now)
                XCTAssertEqual(during, .init(), "not before the class is over")
                let seen = before.union(BadgeShelf.seenWithoutAMoment(earned, new: during, at: now).map(\.id))
                XCTAssertEqual(seen, before)
                let later = BadgeShelf.newOnes(earned, seen: seen, last: .init(inThisCrew: now, anywhere: now), at: after)
                XCTAssertEqual(later.first + later.again.map(\.badge), [new], "\(kind), \(earned.count)")
                XCTAssertFalse(BadgeShelf.seenWithoutAMoment(earned, new: later, at: after).contains(new), "until it has been on screen")
            }
        }
    }

    func testOldRepeatsAreNeverReplayed() {
        let fifteen = (1...15).map { weekly(.perfectWeek, weeksAgo: Double($0)) }
        // A new phone.
        XCTAssertEqual(BadgeShelf.newOnes(fifteen, seen: nil, at: now), .init())
        // An update: this phone never looked for repeats, or a rule has just added some.
        let extra = Badge(kind: .tenStreak, classID: "bio", classLabel: "BIO", earnedAt: monday, periodStart: monday.adding(hours: -900), round: 2)
        let ten = badge(.tenStreak, monday.adding(hours: -900), monday.adding(hours: -500), classID: "bio")
        XCTAssertEqual(BadgeShelf.newOnes(fifteen + [ten, extra], seen: [ten.id], last: .init(), at: now), .init())
        // More than two weeks old: not even when it wasn't seen.
        XCTAssertEqual(again(Array(fifteen.dropFirst(2)), seen: []), [])
    }

    func testAThirdFriendsHistoryIsOldNews() {
        // Two people never have a Full house. The third joins this morning, and twelve past days become one.
        var last = yesterday
        last.newestJoin = at(2026, 12, 16, 9)
        let history = houses(12)
        XCTAssertEqual(BadgeShelf.newOnes(history, seen: [], last: last, at: now), .init())
        XCTAssertEqual(BadgeShelf.newOnes(houses(1), seen: [], last: last, at: now), .init(), "nor the big moment for just one")
        XCTAssertEqual(BadgeShelf.newOnes([weekly(.gettingBetter, weeksAgo: 1)], seen: [], last: last, at: now), .init())
        // Never "again" to someone who never had one, even when nobody knows when they joined.
        XCTAssertEqual(again(history, seen: []), [])
        // Our first real one, seen together with that history (some of it older than two weeks): the big moment.
        let ours = badge(.fullHouse, at(2026, 12, 17), at(2026, 12, 18))
        XCTAssertEqual(BadgeShelf.newOnes([ours] + houses(15), seen: [], last: last, at: at(2026, 12, 18, 9)), .init(first: [ours]))
        // The next real one is news.
        let real = badge(.fullHouse, at(2026, 12, 17), at(2026, 12, 18))
        last.inThisCrew = now
        last.anywhere = now
        XCTAssertEqual(BadgeShelf.newOnes([real] + history, seen: Set(history.map(\.id)), last: last, at: at(2026, 12, 18, 9)).again,
                       [.init(badge: real, times: 13)])
        // My own badges have nothing to do with who joined.
        let perfect = weekly(.perfectWeek, weeksAgo: 1)
        XCTAssertEqual(BadgeShelf.newOnes([perfect], seen: [], last: last, at: now).first, [perfect])
    }

    func testAnotherCrewsHistoryIsOldNews() {
        let days = houses(12), better = weekly(.gettingBetter, weeksAgo: 1)
        let never = BadgeShelf.LastLook(inThisCrew: nil, anywhere: now.adding(hours: -2))
        // I had one in the Crew I came from, and never looked with this one.
        XCTAssertEqual(BadgeShelf.newOnes(days + [better], seen: [days[3].id], last: never, at: now), .init())
        XCTAssertEqual(BadgeShelf.newOnes([days[0]], seen: [], last: never, at: now), .init(), "nor the first of a kind")
        // Back in a Crew after a week: only what came since, however much more there is.
        let weekAgo = BadgeShelf.LastLook(inThisCrew: at(2026, 12, 14, 12), anywhere: at(2026, 12, 18))
        XCTAssertEqual(BadgeShelf.newOnes(days, seen: [days[11].id], last: weekAgo, at: now).again, [.init(badge: days[0], times: 12)])
        XCTAssertEqual(BadgeShelf.newOnes(Array(days.dropFirst(4)), seen: [days[11].id], last: weekAgo, at: now), .init())
        // My own first badge is news whatever Crew is on screen.
        let perfect = weekly(.perfectWeek, weeksAgo: 1)
        XCTAssertEqual(BadgeShelf.newOnes([perfect], seen: [], last: never, at: now).first, [perfect])
    }

    func testAFlightWestMakesNoNewEarlyBirds() {
        var last = yesterday
        last.inAnotherZone = true
        let early = (1...8).map { weekly(.earlyBird, weeksAgo: Double($0)) }
        XCTAssertEqual(BadgeShelf.newOnes(early, seen: [early[4].id], last: last, at: now), .init())
        XCTAssertEqual(BadgeShelf.newOnes([early[0]], seen: [], last: last, at: now), .init())
        // A perfect week is one anywhere.
        let perfect = weekly(.perfectWeek, weeksAgo: 1)
        XCTAssertEqual(BadgeShelf.newOnes([perfect], seen: [], last: last, at: now).first, [perfect])
        // Looked again there: from now on they count.
        XCTAssertEqual(again(early, seen: Set(early.dropFirst().map(\.id))), [.init(badge: early[0], times: 8)])
    }

    func testAResultThatSettlesLateIsStillNews() {
        // Sunday evening's class was unsure until Monday evening; I looked on Monday at noon.
        let perfect = [weekly(.perfectWeek, weeksAgo: 1), weekly(.perfectWeek, weeksAgo: 2)]
        func seenAt(_ look: Date) -> [BadgeShelf.Again] {
            BadgeShelf.newOnes(perfect, seen: [perfect[1].id], last: .init(inThisCrew: look, anywhere: look), at: now).again
        }
        XCTAssertEqual(seenAt(monday.adding(hours: 12)).map(\.times), [2])
        XCTAssertEqual(seenAt(monday.adding(hours: 47)).count, 1)
        XCTAssertEqual(seenAt(monday.adding(hours: 49)), [], "longer than anything takes to settle")
    }

    func testTheSameWeekInAnotherTimeZoneIsStillSeen() {
        let seen = weekly(.perfectWeek, weeksAgo: 1)
        var abroad = seen
        abroad.periodStart = seen.periodStart.adding(hours: -6)
        abroad.earnedAt = seen.earnedAt.adding(hours: -6)
        XCTAssertEqual(BadgeShelf.newOnes([abroad], seen: [seen.id], at: now), .init())
        abroad.periodStart = seen.periodStart.adding(hours: -14)   // Toronto to Tokyo
        abroad.earnedAt = seen.earnedAt.adding(hours: -14)
        XCTAssertEqual(BadgeShelf.newOnes([abroad], seen: [seen.id], at: now), .init())
        // The next day is another day, and another class another badge.
        let monday = badge(.fullHouse, self.monday, self.monday.adding(hours: 24))
        let sunday = badge(.fullHouse, self.monday.adding(hours: -24), self.monday)
        XCTAssertEqual(again([sunday, monday], seen: [sunday.id]).map(\.badge), [monday])
        XCTAssertFalse(BadgeShelf.isSeen(weekly(.fullTerm, weeksAgo: 1, classID: "bio"), in: [weekly(.fullTerm, weeksAgo: 1, classID: "econ").id]))
    }

    /// In the set's order, not in the order they were earned; the teasing one is never a goal.
    func testTheSetKeepsItsOrder() {
        let ten = BadgeShelf.order.filter { !$0.isTeasing }
        XCTAssertEqual(shelf([]).stillToGet.map(\.kind), ten)
        let s = shelf([weekly(.fullHouse, weeksAgo: 1), weekly(.fullHouse, weeksAgo: 2)], worn: [.comeback])
        XCTAssertEqual(s.earned.map(\.kind), [.comeback, .fullHouse])
        XCTAssertEqual(s.stillToGet.map(\.kind), ten.filter { ![.comeback, .fullHouse].contains($0) })
        let teased = shelf([weekly(.sleepInSpecialist, weeksAgo: 1)])
        XCTAssertEqual(teased.earned.map(\.kind), [.sleepInSpecialist])
        XCTAssertEqual(teased.stillToGet.map(\.kind), ten)
    }

    func testTallies() {
        let badges = [weekly(.comeback, weeksAgo: 3), weekly(.perfectWeek, weeksAgo: 4), weekly(.perfectWeek, weeksAgo: 1)]
        XCTAssertEqual(Badges.tallies(badges), [.init(kind: .perfectWeek, times: 2), .init(kind: .comeback, times: 1)])
        XCTAssertEqual(Badges.tallies([]), [])
    }

    func testWhoElseHasIt() {
        let early = [0.0, 24, 48].map { session(at(2026, 12, 7, 8).adding(hours: $0), member: "me") }
            + [0.0, 24].map { session(at(2026, 12, 7, 8).adding(hours: $0), member: "jo") }
            + [session(at(2026, 12, 7, 8), member: "sam")]
        XCTAssertEqual(BadgeShelf.holders(of: .earlyBird, memberIDs: ["jo", "me", "sam"], sessions: early, calendar: newYork, at: now),
                       ["jo", "me"])
    }

    func testThePhotoThatEarnedIt() {
        func cls(_ day: Int, _ hour: Int, _ classID: String) -> SessionSummary {
            var s = session(at(2026, 12, day, hour), classID: classID, photoID: "x")
            s.id = "\(classID)-\(day)"
            return s
        }
        let early = cls(7, 8, "calc"), late = cls(8, 14, "bio"), next = cls(14, 8, "calc")
        let posts = [early, late, next].map { s in
            FeedItem(id: "photo:\(s.id)", memberID: "me", createdAt: s.scheduledStart.adding(minutes: -3),
                     kind: .photo(photoID: s.id, sessionID: s.id))
        }
        func photo(_ b: Badge, by member: String = "me") -> String? {
            BadgeShelf.photo(for: b, by: member, posts: posts, sessions: [early, late, next], calendar: newYork)?.id
        }
        XCTAssertEqual(photo(weekly(.earlyBird, weeksAgo: 1)), "photo:calc-7")
        XCTAssertEqual(photo(weekly(.comeback, weeksAgo: 1)), "photo:bio-8")
        XCTAssertEqual(photo(weekly(.perfectWeek, weeksAgo: 1)), "photo:bio-8", "any class of the week")
        XCTAssertEqual(photo(weekly(.fullTerm, weeksAgo: 1, classID: "calc")), "photo:calc-7", "only that class")
        XCTAssertNil(photo(weekly(.fullTerm, weeksAgo: 1, classID: "econ")))
        XCTAssertNil(photo(weekly(.comeback, weeksAgo: 2)))
        XCTAssertNil(photo(weekly(.comeback, weeksAgo: 1), by: "jo"))
        // A streak starts with a class: its photo may be a few minutes early.
        XCTAssertEqual(photo(badge(.photoStreak, next.scheduledStart, next.scheduledEnd)), "photo:calc-14")
    }
}
