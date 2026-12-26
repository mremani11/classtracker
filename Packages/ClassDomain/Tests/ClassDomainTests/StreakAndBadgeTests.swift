import XCTest
import ClassDomain

final class StreakTests: XCTestCase {
    let monday = at(2026, 11, 2, 10) // Monday 2 Nov 2026

    /// One session per day starting `monday`, in order.
    private func daily(_ specs: [SessionSpec], classID: String = "bio") -> [SessionSummary] {
        specs.enumerated().map { i, spec in spec.make(monday.adding(hours: Double(i) * 24), classID) }
    }

    func testClassStreakSkipsCancelledAndPendingSessions() {
        let all = daily([.attended, .attended, .cancelled, .attended, .pending, .attended])
        // 20 h after the pending session ended: still pending, so it is skipped.
        let pendingNow = all[4].scheduledEnd.adding(hours: 20)
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: all, at: pendingNow),
                       Streak(current: 4, best: 4))
    }

    func testPendingThatTurnsMissedBreaksTheStreakRetroactively() {
        let all = daily([.attended, .attended, .attended, .pending, .attended])
        let afterDeadline = all[3].scheduledEnd.adding(hours: 24)
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: all, at: afterDeadline),
                       Streak(current: 1, best: 3))
    }

    func testMissBreaksAndBestIsKept() {
        let all = daily([.attended, .attended, .attended, .missed, .attended, .attended])
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: all, at: later),
                       Streak(current: 2, best: 3))
        let underHalf = daily([.attended, .present(24), .attended])
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: underHalf, at: later),
                       Streak(current: 1, best: 1))
    }

    func testTestSessionsAndOtherMembersAreIgnored() {
        var all = daily([.attended, .attended])
        all.append(session(monday.adding(hours: 72), present: 0, status: .missed, isTest: true))
        all.append(session(monday.adding(hours: 96), present: 0, status: .missed, member: "other"))
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: all, at: later),
                       Streak(current: 2, best: 2))
    }

    func testClassStreaksAreSeparatePerClassAndOrderIndependent() {
        let bio = daily([.attended, .attended, .attended], classID: "bio")
        let chem = daily([.attended, .missed, .attended], classID: "chem")
        let streaks = Streaks.classStreaks(for: "me", sessions: (bio + chem).reversed(), at: later)
        XCTAssertEqual(streaks["bio"], Streak(current: 3, best: 3))
        XCTAssertEqual(streaks["chem"], Streak(current: 1, best: 1))
        XCTAssertNil(streaks["math"])
    }

    func testNoSessionsMeansZeroStreak() {
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: [], at: later), Streak())
        XCTAssertEqual(Streaks.dayStreak(for: "me", sessions: [], calendar: newYork, at: later), Streak())
    }

    func testDayStreakSkipsDaysWithoutClassesAndNeedsEveryClassThatDay() {
        let mon = at(2026, 11, 2, 9), tue = at(2026, 11, 3, 9), thu = at(2026, 11, 5, 9), fri = at(2026, 11, 6, 9)
        let mon2 = at(2026, 11, 9, 9)
        let all = [
            session(mon, present: 50), session(mon.adding(hours: 3), present: 40, classID: "chem"),
            session(tue, present: 50), session(tue.adding(hours: 3), present: 0, status: .missed, classID: "chem"),
            // Wednesday: no classes (skipped).
            session(thu, present: 50),
            session(fri, present: 50), session(fri.adding(hours: 2), present: 0, classID: "chem", isCancelled: true),
            // Weekend: no classes.
            session(mon2, present: 30, status: .lateCheckIn),
        ]
        XCTAssertEqual(Streaks.dayStreak(for: "me", sessions: all, calendar: newYork, at: later),
                       Streak(current: 3, best: 3))
    }

    func testDayStreakGroupsByLocalDay() {
        // 23:30 Monday in New York is Tuesday in UTC; both sessions belong to Monday locally.
        let lateMonday = at(2026, 11, 2, 23, 30)
        let all = [session(at(2026, 11, 2, 9), present: 50), session(lateMonday, minutes: 20, present: 0, status: .missed)]
        XCTAssertEqual(Streaks.dayStreak(for: "me", sessions: all, calendar: newYork, at: later),
                       Streak(current: 0, best: 0))
    }
}

final class BadgeTests: XCTestCase {
    let monday = at(2026, 11, 2, 10)

    private func daily(_ specs: [SessionSpec], classID: String = "bio", from start: Date? = nil) -> [SessionSummary] {
        let first = start ?? monday
        return specs.enumerated().map { i, spec in spec.make(first.adding(hours: Double(i) * 24), classID) }
    }

    private func badges(_ sessions: [SessionSummary], terms: [TermRange] = [], at now: Date = later) -> [Badge] {
        Badges.earned(by: "me", sessions: sessions, terms: terms, calendar: newYork, at: now)
    }

    // MARK: Ten streak

    func testTenStreakEarnedOnTheTenthAttendedSession() {
        let ten = daily(Array(repeating: .attended, count: 10))
        let earned = badges(ten).filter { $0.kind == .tenStreak }
        XCTAssertEqual(earned.count, 1)
        XCTAssertEqual(earned[0].earnedAt, ten[9].scheduledEnd)
        XCTAssertEqual(earned[0].periodStart, ten[0].scheduledStart)
        XCTAssertEqual(earned[0].classID, "bio")

        XCTAssertTrue(badges(Array(ten.prefix(9))).filter { $0.kind == .tenStreak }.isEmpty)
    }

    func testTenStreakSurvivesCancellationsAndComesAgainEveryTen() {
        let withCancel = daily(Array(repeating: .attended, count: 5) + [.cancelled] + Array(repeating: .attended, count: 5))
        XCTAssertEqual(badges(withCancel).filter { $0.kind == .tenStreak }.count, 1)

        let long = daily(Array(repeating: .attended, count: 25))
        let tens = badges(long).filter { $0.kind == .tenStreak }
        XCTAssertEqual(tens.map(\.earnedAt), [long[9].scheduledEnd, long[19].scheduledEnd], "25 in a row are two full tens")
        XCTAssertEqual(tens.map(\.periodStart), [long[0].scheduledStart, long[0].scheduledStart], "the same run")
        XCTAssertEqual(tens.map(\.round), [nil, 2])
        // The first ten keeps the id it had before there was a second: it was seen.
        XCTAssertEqual(tens[0].id, "tenStreak|bio||\(Int(long[0].scheduledStart.timeIntervalSince1970))")
        XCTAssertEqual(tens[1].id, tens[0].id + "|2")
        XCTAssertEqual(badges(daily(Array(repeating: .attended, count: 19))).filter { $0.kind == .tenStreak }.count, 1)

        let twoRuns = daily(Array(repeating: .attended, count: 10) + [.missed] + Array(repeating: .attended, count: 10))
        XCTAssertEqual(badges(twoRuns).filter { $0.kind == .tenStreak }.count, 2)

        let broken = daily(Array(repeating: .attended, count: 9) + [.missed] + [.attended])
        XCTAssertTrue(badges(broken).filter { $0.kind == .tenStreak }.isEmpty)
    }

    func testTenStreakIsPerClass() {
        let mixed = daily(Array(repeating: .attended, count: 5), classID: "bio")
            + daily(Array(repeating: .attended, count: 5), classID: "chem", from: monday.adding(hours: 2))
        XCTAssertTrue(badges(mixed).filter { $0.kind == .tenStreak }.isEmpty)
    }

    // MARK: Perfect week

    func testPerfectWeekNeedsAFinishedWeekWithEveryCountedSessionAttended() {
        // Mon, Wed, Fri of the week 2–8 Nov 2026; the week ends Mon 9 Nov 00:00.
        let week = [session(at(2026, 11, 2, 10)), session(at(2026, 11, 4, 10)), session(at(2026, 11, 6, 10), present: 25)]
        let weekEnd = at(2026, 11, 9)

        let earned = badges(week, at: weekEnd).filter { $0.kind == .perfectWeek }
        XCTAssertEqual(earned.count, 1)
        XCTAssertEqual(earned.first?.earnedAt, weekEnd)
        XCTAssertEqual(earned.first?.periodStart, at(2026, 11, 2))

        XCTAssertTrue(badges(week, at: at(2026, 11, 8, 23, 59)).filter { $0.kind == .perfectWeek }.isEmpty,
                      "week still running")

        let oneMiss = week + [session(at(2026, 11, 7, 10), present: 24)]
        XCTAssertTrue(badges(oneMiss, at: weekEnd).filter { $0.kind == .perfectWeek }.isEmpty)
    }

    func testPerfectWeekIgnoresCancellationsButNeedsOneCountedSession() {
        let withCancel = [session(at(2026, 11, 2, 10)), session(at(2026, 11, 4, 10), present: 0, isCancelled: true)]
        XCTAssertEqual(badges(withCancel).filter { $0.kind == .perfectWeek }.count, 1)

        let onlyCancelled = [session(at(2026, 11, 2, 10), present: 0, isCancelled: true)]
        XCTAssertTrue(badges(onlyCancelled).filter { $0.kind == .perfectWeek }.isEmpty)

        let onlyTest = [session(at(2026, 11, 2, 10), isTest: true)]
        XCTAssertTrue(badges(onlyTest).filter { $0.kind == .perfectWeek }.isEmpty)
    }

    func testPerfectWeekWaitsForPendingSessionsToSettle() {
        let week = [session(at(2026, 11, 2, 10)), session(at(2026, 11, 8, 10), present: 0, status: .unverified)]
        // Sunday's class ended 10:50; Monday 9:00 is under 24 h later, so it is still pending.
        XCTAssertTrue(badges(week, at: at(2026, 11, 9, 9)).filter { $0.kind == .perfectWeek }.isEmpty)
        // After 24 h it is Missed, so no badge either.
        XCTAssertTrue(badges(week, at: later).filter { $0.kind == .perfectWeek }.isEmpty)

        // Resolving with a note counts it as attended, with no minutes claimed.
        var resolved = week
        resolved[1].resolutionNote = "Was there, phone off"
        XCTAssertEqual(resolved[1].minutesPresent, 0)
        XCTAssertEqual(badges(resolved, at: at(2026, 11, 9, 9)).filter { $0.kind == .perfectWeek }.count, 1)
    }

    func testPerfectWeekCountsAllClassesTogether() {
        let bio = session(at(2026, 11, 2, 10), classID: "bio")
        let missedChem = session(at(2026, 11, 3, 10), present: 0, status: .missed, classID: "chem")
        XCTAssertTrue(badges([bio, missedChem]).filter { $0.kind == .perfectWeek }.isEmpty, "every BIO isn't enough")

        let earned = badges([bio, session(at(2026, 11, 3, 10), classID: "chem")]).filter { $0.kind == .perfectWeek }
        XCTAssertEqual(earned.count, 1, "one for the week, not one per class")
        XCTAssertEqual(earned.first?.classID, "")
        XCTAssertFalse(BadgeKind.perfectWeek.isPerClass)
    }

    // MARK: Full term

    private let term = TermRange(id: "fall", name: "Fall", start: at(2026, 9, 1), end: at(2026, 12, 19))

    private var termSessions: [SessionSummary] {
        [session(at(2026, 9, 2, 10)), session(at(2026, 10, 14, 10), present: 30, status: .estimated),
         session(at(2026, 12, 18, 10)), session(at(2026, 11, 26, 10), present: 0, isCancelled: true)]
    }

    func testFullTermEarnedWhenEveryCountedSessionInAFinishedTermWasAttended() {
        let earned = badges(termSessions, terms: [term], at: at(2026, 12, 19)).filter { $0.kind == .fullTerm }
        XCTAssertEqual(earned.count, 1)
        XCTAssertEqual(earned.first?.termID, "fall")
        XCTAssertEqual(earned.first?.earnedAt, term.end)
        XCTAssertEqual(earned.first?.periodStart, term.start)
    }

    func testFullTermNotBeforeTheTermEnds() {
        XCTAssertTrue(badges(termSessions, terms: [term], at: at(2026, 12, 18, 23)).filter { $0.kind == .fullTerm }.isEmpty)
    }

    func testFullTermBrokenByOneMiss() {
        let all = termSessions + [session(at(2026, 10, 1, 10), present: 0, status: .missed)]
        XCTAssertTrue(badges(all, terms: [term]).filter { $0.kind == .fullTerm }.isEmpty)
    }

    func testFullTermOnlyLooksInsideTheTermAndRespectsClassFilter() {
        let outside = session(at(2026, 12, 20, 10), present: 0, status: .missed) // after term end
        XCTAssertEqual(badges(termSessions + [outside], terms: [term]).filter { $0.kind == .fullTerm }.count, 1)

        let chemOnly = TermRange(id: "chem-fall", name: "Chem fall", start: term.start, end: term.end, classID: "chem")
        XCTAssertTrue(badges(termSessions, terms: [chemOnly]).filter { $0.kind == .fullTerm }.isEmpty)
    }

    func testBadgesAreSortedByDateAndHaveStableIDs() {
        let all = daily(Array(repeating: .attended, count: 12))
        let earned = badges(all)
        XCTAssertEqual(earned.map(\.earnedAt), earned.map(\.earnedAt).sorted())
        XCTAssertEqual(Set(earned.map(\.id)).count, earned.count)
        XCTAssertEqual(earned, badges(all.reversed()))
    }
}

/// Shorthand for building sessions in streak and badge tests.
enum SessionSpec {
    case attended, missed, cancelled, pending
    case present(Int)

    func make(_ start: Date, _ classID: String) -> SessionSummary {
        switch self {
        case .attended: return session(start, present: 50, classID: classID)
        case .missed: return session(start, present: 0, status: .missed, classID: classID)
        case .cancelled: return session(start, present: 0, classID: classID, isCancelled: true)
        case .pending: return session(start, present: 0, status: .unverified, classID: classID)
        case .present(let m): return session(start, present: m, classID: classID)
        }
    }
}
