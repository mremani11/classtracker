import XCTest
import ClassDomain

final class NewBadgeTests: XCTestCase {
    // Mondays in November 2026 (New York).
    let w1 = at(2026, 11, 2), w2 = at(2026, 11, 9), w3 = at(2026, 11, 16)

    /// Mon, Wed, Fri at `hour`: attended or missed.
    private func mwf(_ member: String, _ monday: Date, _ attended: [Bool], hour: Double = 10,
                     classID: String = "bio") -> [SessionSummary] {
        attended.enumerated().map { i, went in
            session(monday.adding(hours: 48 * Double(i) + hour), present: went ? 50 : 0,
                    status: went ? .verified : .missed, member: member, classID: classID)
        }
    }

    private func kinds(_ member: String, _ sessions: [SessionSummary], crew: [String] = [], at now: Date = later) -> [BadgeKind] {
        Badges.earned(by: member, sessions: sessions, terms: [], calendar: newYork, at: now, crew: crew).map(\.kind)
    }

    func testComebackAfterABadWeek() {
        let sessions = mwf("me", w1, [false, false, true]) + mwf("me", w2, [true, true, true])
        let badges = Badges.earned(by: "me", sessions: sessions, terms: [], calendar: newYork, at: later)
        let comeback = badges.filter { $0.kind == .comeback }
        XCTAssertEqual(comeback.count, 1)
        XCTAssertEqual(comeback.first?.periodStart, w2)
        XCTAssertEqual(comeback.first?.earnedAt, w3)
        XCTAssertEqual(comeback.first?.classLabel, "", "a week-wide badge has no class")
        XCTAssertFalse(BadgeKind.comeback.isPerClass)

        // 50 % the week before isn't bad enough; one class isn't a comeback week; not until the week ends.
        XCTAssertFalse(kinds("me", mwf("me", w1, [true, false]) + mwf("me", w2, [true, true, true])).contains(.comeback))
        XCTAssertFalse(kinds("me", mwf("me", w1, [false, false]) + mwf("me", w2, [true])).contains(.comeback))
        XCTAssertFalse(kinds("me", sessions, at: w3.adding(minutes: -1)).contains(.comeback))
        // A gap week in between: not "right after".
        XCTAssertFalse(kinds("me", mwf("me", w1, [false, false]) + mwf("me", w3, [true, true, true])).contains(.comeback))
    }

    func testEightAMWarriorNeedsAWholeMonthOfEarlyClasses() {
        // Every Mon/Wed/Fri 8:00 in November: 13 early classes, all attended.
        var november: [SessionSummary] = []
        var monday = w1
        while monday < at(2026, 11, 30) {
            november += mwf("me", monday, [true, true, true], hour: 8, classID: "calc")
            monday = monday.adding(hours: 24 * 7)
        }
        november.append(session(at(2026, 11, 30, 8), status: .verified, member: "me", classID: "calc"))
        XCTAssertEqual(kinds("me", november).filter { $0 == .eightAMWarrior }.count, 1)
        // Not before the month is over.
        XCTAssertFalse(kinds("me", november, at: at(2026, 11, 30, 23)).contains(.eightAMWarrior))
        // One miss loses it; 9:00 classes are not early.
        var oneMiss = november
        oneMiss[3].status = .missed
        oneMiss[3].minutesPresent = 0
        XCTAssertFalse(kinds("me", oneMiss).contains(.eightAMWarrior))
        let nine = november.map { s -> SessionSummary in
            var c = s
            c.scheduledStart = s.scheduledStart.adding(hours: 1)
            c.scheduledEnd = s.scheduledEnd.adding(hours: 1)
            return c
        }
        XCTAssertFalse(kinds("me", nine).contains(.eightAMWarrior))
        XCTAssertTrue(Badges.isEarlyClass(november[0], calendar: newYork))
        XCTAssertFalse(Badges.isEarlyClass(nine[0], calendar: newYork))
    }

    func testSleepInSpecialistIsATeasingBadge() {
        let sessions = mwf("me", w1, [false, false, false], hour: 8)
        XCTAssertEqual(kinds("me", sessions).filter { $0 == .sleepInSpecialist }.count, 1)
        XCTAssertTrue(BadgeKind.sleepInSpecialist.isTeasing)
        XCTAssertFalse(BadgeKind.comeback.isTeasing)
        // Two missed 8 a.m.s don't earn it; missed 10 a.m.s never do.
        XCTAssertFalse(kinds("me", mwf("me", w1, [false, true, false], hour: 8)).contains(.sleepInSpecialist))
        XCTAssertFalse(kinds("me", mwf("me", w1, [false, false, false], hour: 10)).contains(.sleepInSpecialist))
    }

    func testGettingBetterGoesToTheCrewsBiggestImprover() {
        let crew = ["me", "jo", "sam"]
        var sessions = mwf("me", w1, [false, false, true]) + mwf("me", w2, [true, true, true])      // +66.7
        sessions += mwf("jo", w1, [false, true, true]) + mwf("jo", w2, [true, true, true])          // +33.3
        sessions += mwf("sam", w1, [true, true, true]) + mwf("sam", w2, [true, true, true])         // 0
        XCTAssertTrue(kinds("me", sessions, crew: crew).contains(.gettingBetter))
        XCTAssertFalse(kinds("jo", sessions, crew: crew).contains(.gettingBetter), "not the biggest")
        XCTAssertFalse(kinds("me", sessions).contains(.gettingBetter), "needs the crew")

        // A small gain doesn't earn it, even when it's the biggest.
        let small = mwf("me", w1, [true, true, false]) + mwf("me", w2, [true, true, true, false]) // 66.7 → 75
        XCTAssertFalse(kinds("me", small, crew: ["me"]).contains(.gettingBetter))

        // Ties share it.
        var tie = mwf("me", w1, [false, true]) + mwf("me", w2, [true, true])
        tie += mwf("jo", w1, [false, true]) + mwf("jo", w2, [true, true])
        XCTAssertTrue(kinds("me", tie, crew: ["me", "jo"]).contains(.gettingBetter))
        XCTAssertTrue(kinds("jo", tie, crew: ["me", "jo"]).contains(.gettingBetter))
    }

    func testImprovementsOrder() {
        let sessions = mwf("me", w1, [false, true]) + mwf("me", w2, [true, true])
            + mwf("jo", w1, [false, false]) + mwf("jo", w2, [true, true])
        let gains = Badges.improvements(crew: ["me", "jo"], sessions: sessions,
                                        period: DateInterval(start: w2, end: w3),
                                        previous: DateInterval(start: w1, end: w2), at: later)
        XCTAssertEqual(gains.map(\.memberID), ["jo", "me"])
        XCTAssertEqual(gains[0].points, 100, accuracy: 0.001)
    }
}
