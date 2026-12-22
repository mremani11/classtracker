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
        let s = shelf([weekly(.comeback, weeksAgo: 1), weekly(.perfectWeek, weeksAgo: 2, classID: "bio"),
                       weekly(.perfectWeek, weeksAgo: 1, classID: "bio"), weekly(.perfectWeek, weeksAgo: 1, classID: "econ")],
                      worn: [.gettingBetter])
        XCTAssertEqual(s.earned.map(\.kind), [.perfectWeek, .comeback, .gettingBetter], "in the drawn order")
        XCTAssertEqual(s.earned.map(\.times), [2, 1, 0], "two weeks, not three classes; worn but from another Crew")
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

    func testOnlyNewBadgesGetAMoment() {
        let comeback = weekly(.comeback, weeksAgo: 1), better = weekly(.gettingBetter, weeksAgo: 1)
        XCTAssertEqual(BadgeShelf.toCelebrate([comeback], seen: [], at: now), [comeback])
        XCTAssertEqual(BadgeShelf.toCelebrate([comeback], seen: [comeback.id], at: now), [])
        XCTAssertEqual(BadgeShelf.toCelebrate([comeback, better], seen: [], at: now).count, 2)
        XCTAssertEqual(BadgeShelf.toCelebrate([comeback, better], seen: nil, at: now).count, 1, "not a queue on the first day")
        XCTAssertEqual(BadgeShelf.toCelebrate([weekly(.comeback, weeksAgo: 4)], seen: [], at: now), [], "too long ago")
        XCTAssertEqual(BadgeShelf.toCelebrate([weekly(.sleepInSpecialist, weeksAgo: 1)], seen: [], at: now), [])
        // A second comeback is worth it, a second perfect week isn't.
        XCTAssertEqual(BadgeShelf.toCelebrate([weekly(.comeback, weeksAgo: 5), comeback], seen: [], at: now), [comeback])
        let perfect = weekly(.perfectWeek, weeksAgo: 1, classID: "bio")
        XCTAssertEqual(BadgeShelf.toCelebrate([weekly(.perfectWeek, weeksAgo: 5, classID: "econ"), perfect], seen: [], at: now), [])
        XCTAssertEqual(BadgeShelf.toCelebrate([perfect, weekly(.perfectWeek, weeksAgo: 1, classID: "econ")], seen: [], at: now).count, 1)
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
        XCTAssertEqual(photo(weekly(.perfectWeek, weeksAgo: 1, classID: "calc")), "photo:calc-7")
        XCTAssertNil(photo(weekly(.perfectWeek, weeksAgo: 1, classID: "econ")))
        XCTAssertNil(photo(weekly(.comeback, weeksAgo: 2)))
        XCTAssertNil(photo(weekly(.comeback, weeksAgo: 1), by: "jo"))
        // A streak starts with a class: its photo may be a few minutes early.
        XCTAssertEqual(photo(badge(.photoStreak, next.scheduledStart, next.scheduledEnd)), "photo:calc-14")
    }
}
