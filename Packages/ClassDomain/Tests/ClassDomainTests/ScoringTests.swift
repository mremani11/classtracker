import XCTest
import ClassDomain

final class ScoringTests: XCTestCase {
    // MARK: Week boundaries

    func testWeekRunsMondayMidnightToMondayMidnightInLocalTime() {
        let sunday = at(2026, 12, 20, 23, 59)
        let week = Scoring.weekInterval(containing: sunday, calendar: newYork)
        XCTAssertEqual(week.start, at(2026, 12, 14))
        XCTAssertEqual(week.end, at(2026, 12, 21))

        let monday = at(2026, 12, 21, 0, 0)
        XCTAssertEqual(Scoring.weekInterval(containing: monday, calendar: newYork).start, monday)
        XCTAssertEqual(Scoring.weekInterval(containing: at(2026, 12, 16, 12), calendar: newYork).start, at(2026, 12, 14))
    }

    func testWeekBoundaryIsLocalNotUTC() {
        // Sunday 23:59 in New York is already Monday 04:59 UTC.
        let sunday = at(2026, 12, 20, 23, 59)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(utc.component(.weekday, from: sunday), 2)
        XCTAssertEqual(Scoring.weekInterval(containing: sunday, calendar: newYork).start, at(2026, 12, 14))
    }

    func testWeekIgnoresCalendarFirstWeekday() {
        var sundayFirst = newYork
        sundayFirst.firstWeekday = 1
        XCTAssertEqual(Scoring.weekInterval(containing: at(2026, 12, 20, 12), calendar: sundayFirst).start,
                       at(2026, 12, 14))
    }

    func testSessionsOnEitherSideOfTheBoundaryLandInDifferentRounds() {
        let lastMinute = session(at(2026, 12, 20, 23, 59), present: 50)
        let firstMinute = session(at(2026, 12, 21, 0, 0), present: 0, status: .missed)
        let all = [lastMinute, firstMinute]

        let week1 = Scoring.weeklyLeaderboard(memberIDs: ["me"], sessions: all,
                                              weekContaining: at(2026, 12, 15), calendar: newYork, at: later)
        XCTAssertEqual(week1[0].score.countedCount, 1)
        XCTAssertEqual(week1[0].score.attendancePercent, 100)

        let week2 = Scoring.weeklyLeaderboard(memberIDs: ["me"], sessions: all,
                                              weekContaining: at(2026, 12, 21), calendar: newYork, at: later)
        XCTAssertEqual(week2[0].score.countedCount, 1)
        XCTAssertEqual(week2[0].score.attendancePercent, 0)
    }

    func testSpringForwardWeekIs167Hours() {
        // Europe moves clocks forward on Sunday 29 March 2026.
        let week = Scoring.weekInterval(containing: at(2026, 3, 29, 12, 0, amsterdam), calendar: amsterdam)
        XCTAssertEqual(week.start, at(2026, 3, 23, 0, 0, amsterdam))
        XCTAssertEqual(week.end, at(2026, 3, 30, 0, 0, amsterdam))
        XCTAssertEqual(week.duration, 167 * 3600)

        let sundayLate = session(at(2026, 3, 29, 23, 30, amsterdam))
        let mondayEarly = session(at(2026, 3, 30, 0, 0, amsterdam))
        let score = Scoring.score(for: "me", sessions: [sundayLate, mondayEarly], in: week, at: later)
        XCTAssertEqual(score.countedCount, 1)
    }

    func testFallBackWeekIs169Hours() {
        // The US moves clocks back on Sunday 1 November 2026.
        let week = Scoring.weekInterval(containing: at(2026, 11, 1, 23, 30), calendar: newYork)
        XCTAssertEqual(week.start, at(2026, 10, 26))
        XCTAssertEqual(week.end, at(2026, 11, 2))
        XCTAssertEqual(week.duration, 169 * 3600)
        let late = session(at(2026, 11, 1, 23, 30))
        XCTAssertEqual(Scoring.score(for: "me", sessions: [late], in: week, at: later).countedCount, 1)
    }

    // MARK: Score lines

    func testAttendancePercentExcludesCancelledTestAndPending() {
        let monday = at(2026, 12, 14, 10)
        let now = at(2026, 12, 18, 12) // Friday
        let sessions = [
            session(monday, present: 50),
            session(monday.adding(hours: 24), present: 40, status: .estimated),
            session(monday.adding(hours: 48), present: 10, status: .missed),
            session(monday.adding(hours: 50), present: 30, status: .lateCheckIn),
            session(monday.adding(hours: 51), present: 0, isCancelled: true),
            session(monday.adding(hours: 52), present: 50, isTest: true),
            session(now.adding(hours: -2), present: 0, status: .unverified),   // pending
            session(monday.adding(hours: 1), present: 0, status: .unverified), // > 24 h → missed
            session(monday, present: 50, member: "someone-else"),
        ]
        let week = Scoring.weekInterval(containing: monday, calendar: newYork)
        let score = Scoring.score(for: "me", sessions: sessions, in: week, at: now)
        XCTAssertEqual(score.countedCount, 5)
        XCTAssertEqual(score.attendedCount, 3)
        XCTAssertEqual(score.pendingCount, 1)
        XCTAssertEqual(score.attendancePercent!, 60, accuracy: 1e-9)
        // Hours include every counted session's minutes, attended or not; not test/cancelled/pending.
        XCTAssertEqual(score.minutesPresent, 50 + 40 + 10 + 30 + 0)
        XCTAssertEqual(score.hours, 130.0 / 60, accuracy: 1e-9)
    }

    func testPendingBecomesMissedInTheScoreAfter24h() {
        let s = session(at(2026, 12, 14, 10), present: 0, status: .unverified)
        let week = Scoring.weekInterval(containing: s.scheduledStart, calendar: newYork)
        let before = Scoring.score(for: "me", sessions: [s], in: week, at: s.scheduledEnd.adding(hours: 23.9))
        XCTAssertEqual(before.countedCount, 0)
        XCTAssertNil(before.attendancePercent)
        let after = Scoring.score(for: "me", sessions: [s], in: week, at: s.scheduledEnd.adding(hours: 24))
        XCTAssertEqual(after.countedCount, 1)
        XCTAssertEqual(after.attendancePercent, 0)
    }

    // MARK: Leaderboard

    private let week = Scoring.weekInterval(containing: at(2026, 12, 14), calendar: newYork)
    private let monday = at(2026, 12, 14, 10)

    private func sessions(_ member: String, _ outcomes: [(present: Int, status: SessionStatus)]) -> [SessionSummary] {
        outcomes.enumerated().map { i, o in
            session(monday.adding(hours: Double(i) * 24), present: o.present, status: o.status, member: member)
        }
    }

    func testTiebreakByHours() {
        let all = sessions("ann", [(50, .verified), (50, .verified)])
            + sessions("bob", [(45, .verified), (45, .verified)])
        let board = Scoring.leaderboard(memberIDs: ["bob", "ann"], sessions: all, in: week, at: later)
        XCTAssertEqual(board.map(\.memberID), ["ann", "bob"])
        XCTAssertEqual(board.map(\.rank), [1, 2])
        XCTAssertNil(board[0].gapToAbove)
        XCTAssertEqual(board[1].gapToAbove?.percentPoints, 0)
        XCTAssertEqual(board[1].gapToAbove?.minutes, 10)
        XCTAssertEqual(board[1].gapToAbove?.hours ?? 0, 10.0 / 60, accuracy: 1e-9)
    }

    func testPercentBeatsHours() {
        let all = sessions("ann", [(26, .verified), (26, .verified)])         // 100 %, 52 min
            + sessions("bob", [(60, .verified), (10, .verified)])             // 50 %, 70 min
        let board = Scoring.leaderboard(memberIDs: ["ann", "bob"], sessions: all, in: week, at: later)
        XCTAssertEqual(board.map(\.memberID), ["ann", "bob"])
        XCTAssertEqual(board[1].gapToAbove?.percentPoints, 50)
        XCTAssertNil(board[1].gapToAbove?.minutes, "hours gap only when tied on %")
    }

    func testTiesOnBothShareARankAndTheNextRankSkips() {
        let all = sessions("ann", [(50, .verified), (0, .missed)])
            + sessions("bob", [(50, .verified), (0, .missed)])
            + sessions("cat", [(50, .verified), (0, .missed), (0, .missed), (30, .verified)])
            + sessions("dan", [(10, .missed)])
        let board = Scoring.leaderboard(memberIDs: ["dan", "cat", "bob", "ann"], sessions: all, in: week, at: later)
        // cat: 2/4 = 50 %, 80 min; ann and bob: 1/2 = 50 %, 50 min each; dan: 0 %.
        XCTAssertEqual(board.map(\.memberID), ["cat", "ann", "bob", "dan"])
        XCTAssertEqual(board.map(\.rank), [1, 2, 2, 4])
        XCTAssertNil(board[0].gapToAbove)
        XCTAssertEqual(board[1].gapToAbove, .init(percentPoints: 0, minutes: 30))
        XCTAssertEqual(board[2].gapToAbove, .init(percentPoints: 0, minutes: 30), "shares rank 2, gap is to cat")
        XCTAssertEqual(board[3].gapToAbove, .init(percentPoints: 50, minutes: nil))
    }

    func testFullTieAtTheTopHasNoGap() {
        let all = sessions("ann", [(50, .verified)]) + sessions("bob", [(50, .verified)])
        let board = Scoring.leaderboard(memberIDs: ["bob", "ann"], sessions: all, in: week, at: later)
        XCTAssertEqual(board.map(\.rank), [1, 1])
        XCTAssertEqual(board.map(\.memberID), ["ann", "bob"], "ties ordered by member id for stability")
        XCTAssertNil(board[1].gapToAbove)
    }

    func testGapToPersonDirectlyAbove() {
        let all = sessions("ann", [(50, .verified), (50, .verified), (50, .verified), (50, .verified)]) // 100 %
            + sessions("bob", [(50, .verified), (50, .verified), (50, .verified), (0, .missed)])      // 75 %
            + sessions("cat", [(50, .verified), (0, .missed)])                                          // 50 %, 50
            + sessions("dan", [(50, .verified), (0, .missed)])                                          // 50 %, 50
            + sessions("eve", [(40, .verified), (0, .missed)])                                          // 50 %, 40
        let board = Scoring.leaderboard(memberIDs: ["ann", "bob", "cat", "dan", "eve"], sessions: all, in: week, at: later)
        XCTAssertEqual(board.map(\.memberID), ["ann", "bob", "cat", "dan", "eve"])
        XCTAssertEqual(board.map(\.rank), [1, 2, 3, 3, 5])
        XCTAssertEqual(board[1].gapToAbove, .init(percentPoints: 25, minutes: nil))
        XCTAssertEqual(board[2].gapToAbove, .init(percentPoints: 25, minutes: nil))
        XCTAssertEqual(board[3].gapToAbove, .init(percentPoints: 25, minutes: nil), "tied with cat, so gap is to bob")
        XCTAssertEqual(board[4].gapToAbove, .init(percentPoints: 0, minutes: 10))
    }

    func testMembersWithNothingCountedRankLast() {
        let all = sessions("ann", [(0, .missed)])
        let board = Scoring.leaderboard(memberIDs: ["zed", "ann"], sessions: all, in: week, at: later)
        XCTAssertEqual(board.map(\.memberID), ["ann", "zed"])
        XCTAssertEqual(board.map(\.rank), [1, 2])
        XCTAssertNil(board[1].score.attendancePercent)
        XCTAssertEqual(board[1].gapToAbove?.percentPoints, 0)
        XCTAssertEqual(Scoring.titleHolders(board), ["ann"])
    }

    func testNobodyHoldsTheTitleWithNothingCounted() {
        let board = Scoring.leaderboard(memberIDs: ["a", "b"], sessions: [], in: week, at: later)
        XCTAssertEqual(board.map(\.rank), [1, 1])
        XCTAssertEqual(Scoring.titleHolders(board), [])
    }

    func testTitleIsSharedOnAFullTie() {
        let all = sessions("ann", [(50, .verified)]) + sessions("bob", [(50, .verified)])
        let board = Scoring.leaderboard(memberIDs: ["ann", "bob"], sessions: all, in: week, at: later)
        XCTAssertEqual(Scoring.titleHolders(board), ["ann", "bob"])
    }

    // MARK: Month

    func testMonthRunsFirstToFirstInLocalTime() {
        let month = Scoring.monthInterval(containing: at(2026, 12, 31, 23, 59), calendar: newYork)
        XCTAssertEqual(month.start, at(2026, 12, 1))
        XCTAssertEqual(month.end, at(2027, 1, 1))
        XCTAssertEqual(Scoring.monthInterval(containing: at(2026, 12, 1, 0, 0), calendar: newYork).start, at(2026, 12, 1))
        XCTAssertEqual(Scoring.monthInterval(containing: at(2027, 1, 1, 0, 0), calendar: newYork).start, at(2027, 1, 1))
        // February in a non-leap year.
        let feb = Scoring.monthInterval(containing: at(2026, 2, 14, 12), calendar: newYork)
        XCTAssertEqual(feb.start, at(2026, 2, 1))
        XCTAssertEqual(feb.end, at(2026, 3, 1))
    }

    func testMonthBoundaryIsLocalNotUTC() {
        // 30 Nov 22:00 in New York is already 1 Dec 03:00 UTC: still November locally.
        let lateNovember = at(2026, 11, 30, 22, 0)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(utc.component(.month, from: lateNovember), 12)
        let month = Scoring.monthInterval(containing: lateNovember, calendar: newYork)
        XCTAssertEqual(month.start, at(2026, 11, 1))
        XCTAssertEqual(month.end, at(2026, 12, 1))
        XCTAssertEqual(Scoring.monthInterval(containing: lateNovember, calendar: utc).start,
                       utc.date(from: DateComponents(year: 2026, month: 12, day: 1))!)
    }

    func testMonthWithDSTChangeInAmsterdam() {
        // March 2026 loses an hour on the 29th: 31 days minus 1 hour.
        let march = Scoring.monthInterval(containing: at(2026, 3, 29, 12, 0, amsterdam), calendar: amsterdam)
        XCTAssertEqual(march.start, at(2026, 3, 1, 0, 0, amsterdam))
        XCTAssertEqual(march.end, at(2026, 4, 1, 0, 0, amsterdam))
        XCTAssertEqual(march.duration, 31 * 86_400 - 3600)
    }

    func testMonthlyLeaderboardUsesOnlyThatMonth() {
        let lastOfMonth = session(at(2026, 11, 30, 23, 0), present: 0, status: .missed, member: "ann")
        let firstOfNext = session(at(2026, 12, 1, 0, 0), present: 50, member: "ann")
        let bobDec = session(at(2026, 12, 15, 10), present: 0, status: .missed, member: "bob")
        let bobDec2 = session(at(2026, 12, 16, 10), present: 50, member: "bob")
        let all = [lastOfMonth, firstOfNext, bobDec, bobDec2]

        let december = Scoring.monthlyLeaderboard(memberIDs: ["ann", "bob"], sessions: all,
                                                  monthContaining: at(2026, 12, 20), calendar: newYork, at: later)
        XCTAssertEqual(december.map(\.memberID), ["ann", "bob"])
        XCTAssertEqual(december[0].score.countedCount, 1, "30 Nov 23:00 belongs to November")
        XCTAssertEqual(december[0].score.attendancePercent, 100)
        XCTAssertEqual(december[1].score.attendancePercent, 50)
        XCTAssertEqual(december[1].gapToAbove?.percentPoints, 50)
        XCTAssertEqual(Scoring.titleHolders(december), ["ann"])

        let november = Scoring.monthlyLeaderboard(memberIDs: ["ann", "bob"], sessions: all,
                                                  monthContaining: at(2026, 11, 2), calendar: newYork, at: later)
        XCTAssertEqual(november[0].memberID, "ann")
        XCTAssertEqual(november[0].score.attendancePercent, 0)
        XCTAssertEqual(Scoring.titleHolders(november), ["ann"], "nothing counted for bob: ann holds it at 0 %")
    }

    // MARK: Season

    /// "Second semester", 6 Jan – 30 Apr 2026 (end exclusive: 1 May 00:00).
    private let semester = Season(id: "s2", name: "Second semester", start: at(2026, 1, 6), end: at(2026, 5, 1))

    func testSeasonContainsStartButNotEnd() {
        XCTAssertTrue(semester.isValid)
        XCTAssertTrue(semester.contains(at(2026, 1, 6)))
        XCTAssertTrue(semester.contains(at(2026, 4, 30, 23, 59)))
        XCTAssertFalse(semester.contains(at(2026, 5, 1)))
        XCTAssertFalse(semester.contains(at(2026, 1, 5, 23, 59)))
        XCTAssertEqual(semester.interval, DateInterval(start: at(2026, 1, 6), end: at(2026, 5, 1)))

        let backwards = Season(id: "x", name: "x", start: at(2026, 5, 1), end: at(2026, 1, 6))
        XCTAssertFalse(backwards.isValid)
        XCTAssertEqual(backwards.interval.duration, 0)
        XCTAssertFalse(Season(id: "y", name: "y", start: at(2026, 1, 6), end: at(2026, 1, 6)).isValid)
    }

    func testSeasonLeaderboardCountsOnlySessionsInsideTheRange() {
        let sessions = [
            session(at(2026, 1, 5, 10), present: 50, member: "ann"),             // day before: out
            session(at(2026, 1, 6, 0, 0), present: 0, status: .missed, member: "ann"), // first moment: in
            session(at(2026, 4, 30, 10), present: 50, member: "ann"),            // last day: in
            session(at(2026, 5, 1, 0, 0), present: 50, member: "ann"),           // end: out
            session(at(2026, 2, 10, 10), present: 50, member: "bob"),
            session(at(2026, 3, 10, 10), present: 50, member: "bob"),
            session(at(2026, 6, 10, 10), present: 0, status: .missed, member: "bob"), // after: out
        ]
        let board = Scoring.seasonLeaderboard(memberIDs: ["ann", "bob"], sessions: sessions, season: semester, at: later)
        XCTAssertEqual(board.map(\.memberID), ["bob", "ann"])
        XCTAssertEqual(board[0].score.countedCount, 2)
        XCTAssertEqual(board[0].score.attendancePercent, 100)
        XCTAssertEqual(board[1].score.countedCount, 2)
        XCTAssertEqual(board[1].score.attendancePercent, 50)
        XCTAssertEqual(Scoring.titleHolders(board), ["bob"])
        XCTAssertEqual(board, Scoring.leaderboard(memberIDs: ["ann", "bob"], sessions: sessions,
                                                  in: semester.interval, at: later))
    }

    func testEachPeriodHasItsOwnTitleHolder() {
        // Bob wins the last week of April; Ann wins April; Cat wins the season.
        let sessions = [
            // Cat: perfect all season, sessions in February and March only.
            session(at(2026, 2, 3, 10), present: 50, member: "cat"),
            session(at(2026, 3, 3, 10), present: 50, member: "cat"),
            session(at(2026, 3, 4, 10), present: 50, member: "cat"),
            // Ann: one miss in February, perfect April (three classes).
            session(at(2026, 2, 4, 10), present: 0, status: .missed, member: "ann"),
            session(at(2026, 4, 6, 10), present: 50, member: "ann"),
            session(at(2026, 4, 8, 10), present: 50, member: "ann"),
            session(at(2026, 4, 27, 10), present: 40, member: "ann"),
            // Bob: misses early April, perfect last week with more hours.
            session(at(2026, 4, 7, 10), present: 0, status: .missed, member: "bob"),
            session(at(2026, 4, 27, 10), present: 50, member: "bob"),
        ]
        let ids = ["ann", "bob", "cat"]
        let week = Scoring.weeklyLeaderboard(memberIDs: ids, sessions: sessions,
                                             weekContaining: at(2026, 4, 28), calendar: newYork, at: later)
        let month = Scoring.monthlyLeaderboard(memberIDs: ids, sessions: sessions,
                                               monthContaining: at(2026, 4, 28), calendar: newYork, at: later)
        let season = Scoring.seasonLeaderboard(memberIDs: ids, sessions: sessions, season: semester, at: later)
        XCTAssertEqual(Scoring.titleHolders(week), ["bob"], "tied at 100 %, Bob has more hours")
        XCTAssertEqual(Scoring.titleHolders(month), ["ann"])
        XCTAssertEqual(Scoring.titleHolders(season), ["cat"])
    }

    func testSeasonRoundTripsThroughJSON() throws {
        let decoded = try JSONDecoder().decode(Season.self, from: JSONEncoder().encode(semester))
        XCTAssertEqual(decoded, semester)
    }
}
