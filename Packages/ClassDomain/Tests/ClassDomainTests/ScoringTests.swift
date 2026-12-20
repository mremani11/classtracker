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
            session(monday.adding(hours: 1), present: 0, status: .unverified), // > 48 h → missed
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

    func testPendingBecomesMissedInTheScoreAfter48h() {
        let s = session(at(2026, 12, 14, 10), present: 0, status: .unverified)
        let week = Scoring.weekInterval(containing: s.scheduledStart, calendar: newYork)
        let before = Scoring.score(for: "me", sessions: [s], in: week, at: s.scheduledEnd.adding(hours: 47.9))
        XCTAssertEqual(before.countedCount, 0)
        XCTAssertNil(before.attendancePercent)
        let after = Scoring.score(for: "me", sessions: [s], in: week, at: s.scheduledEnd.adding(hours: 48))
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

    func testYearlyLeaderboardOverArbitraryRange() {
        let sept = session(at(2026, 9, 7, 10), present: 50, member: "ann")
        let dec = session(at(2026, 12, 14, 10), present: 0, status: .missed, member: "ann")
        let bobDec = session(at(2026, 12, 14, 10), present: 50, member: "bob")
        let nextYear = session(at(2027, 9, 6, 10), present: 0, status: .missed, member: "bob")
        let year = DateInterval(start: at(2026, 9, 1), end: at(2027, 7, 1))
        let board = Scoring.yearlyLeaderboard(memberIDs: ["ann", "bob"], sessions: [sept, dec, bobDec, nextYear],
                                              range: year, at: later)
        XCTAssertEqual(board.map(\.memberID), ["bob", "ann"])
        XCTAssertEqual(board[1].score.attendancePercent, 50)
        XCTAssertEqual(Scoring.titleHolders(board), ["bob"])
    }

    func testTitleIsSharedOnAFullTie() {
        let all = sessions("ann", [(50, .verified)]) + sessions("bob", [(50, .verified)])
        let board = Scoring.leaderboard(memberIDs: ["ann", "bob"], sessions: all, in: week, at: later)
        XCTAssertEqual(Scoring.titleHolders(board), ["ann", "bob"])
    }
}
