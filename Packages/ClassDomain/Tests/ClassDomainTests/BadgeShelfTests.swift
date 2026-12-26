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
        BadgeShelf.newOnes(badges, seen: seen, at: now).first
    }

    private func again(_ badges: [Badge], seen: Set<String>?, noticesAgain: Bool = true) -> [BadgeShelf.Again] {
        BadgeShelf.newOnes(badges, seen: seen, noticesAgain: noticesAgain, at: now).again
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

    func testEarningOneAgainSaysTheNewCount() {
        let fifteen = (1...15).map { weekly(.perfectWeek, weeksAgo: Double($0)) }
        let old = Set(fifteen.dropFirst().map(\.id))
        XCTAssertEqual(again(fifteen, seen: old), [.init(badge: fifteen[0], times: 15)])
        XCTAssertEqual(first(fifteen, seen: old), [], "no full screen")
        XCTAssertEqual(again(fifteen, seen: old.union([fifteen[0].id])), [], "once")
        // Several at once are one list, a kind only once, with the count on the shelf.
        let early = (1...9).map { weekly(.earlyBird, weeksAgo: Double($0)) }
        let both = again(fifteen + early, seen: [fifteen[5].id])
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual(Set(both.map(\.times)), [15, 9])
        XCTAssertEqual(Set(both.map(\.badge)), [fifteen[0], early[0]])
        // Slept in again: nothing.
        XCTAssertEqual(again((1...3).map { weekly(.sleepInSpecialist, weeksAgo: Double($0)) }, seen: []), [])
    }

    func testOldRepeatsAreNeverReplayed() {
        let fifteen = (1...15).map { weekly(.perfectWeek, weeksAgo: Double($0)) }
        // A new phone.
        XCTAssertEqual(BadgeShelf.newOnes(fifteen, seen: nil, at: now), .init())
        // An update: this phone never looked for repeats, or a rule has just added some.
        let extra = Badge(kind: .tenStreak, classID: "bio", classLabel: "BIO", earnedAt: monday, periodStart: monday.adding(hours: -900), round: 2)
        let ten = badge(.tenStreak, monday.adding(hours: -900), monday.adding(hours: -500), classID: "bio")
        XCTAssertEqual(again(fifteen + [ten, extra], seen: [ten.id], noticesAgain: false), [])
        XCTAssertEqual(first(fifteen + [ten, extra], seen: [ten.id]), [])
        // More than two weeks old: not even when it wasn't seen.
        XCTAssertEqual(again(Array(fifteen.dropFirst(2)), seen: []), [])
    }

    func testTheSameWeekInAnotherTimeZoneIsStillSeen() {
        let seen = weekly(.perfectWeek, weeksAgo: 1)
        var abroad = seen
        abroad.periodStart = seen.periodStart.adding(hours: -6)
        abroad.earnedAt = seen.earnedAt.adding(hours: -6)
        XCTAssertEqual(BadgeShelf.newOnes([abroad], seen: [seen.id], at: now), .init())
        // The next day is another day, and another class another badge.
        let monday = badge(.fullHouse, self.monday, self.monday.adding(hours: 24))
        let sunday = badge(.fullHouse, self.monday.adding(hours: -24), self.monday)
        XCTAssertEqual(again([sunday, monday], seen: [sunday.id]).map(\.badge), [monday])
        XCTAssertFalse(BadgeShelf.isSeen(weekly(.fullTerm, weeksAgo: 1, classID: "bio"), in: [weekly(.fullTerm, weeksAgo: 1, classID: "econ").id]))
    }

    func testTheSetKeepsItsPlaces() {
        let ten = BadgeShelf.order.filter { !$0.isTeasing }
        XCTAssertEqual(shelf([]).collection.map(\.id), ten)
        let s = shelf([weekly(.fullHouse, weeksAgo: 1), weekly(.fullHouse, weeksAgo: 2)], worn: [.comeback])
        XCTAssertEqual(s.collection.map(\.id), ten, "earning one moves nothing")
        XCTAssertEqual(s.collection.filter { if case .earned = $0 { true } else { false } }.map(\.id), [.comeback, .fullHouse])
        XCTAssertEqual(shelf([weekly(.sleepInSpecialist, weeksAgo: 1)]).collection.map(\.id), ten + [.sleepInSpecialist])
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
