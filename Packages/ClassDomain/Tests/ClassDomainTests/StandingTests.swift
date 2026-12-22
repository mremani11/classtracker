import XCTest
@testable import ClassDomain

final class StandingTests: XCTestCase {
    private let monday = at(2026, 1, 12)
    private var week: DateInterval { Scoring.weekInterval(containing: monday, calendar: newYork) }

    private func line(_ id: String, _ attended: Int, _ counted: Int) -> ScoreLine {
        ScoreLine(memberID: id, attendedCount: attended, countedCount: counted)
    }

    func testGapReadsLikeTheDesign() {
        XCTAssertEqual(Standings.gap(line("me", 8, 9), line("jo", 9, 9)), .behind(1), "as drawn: 8 of 9 next to 9 of 9")
        XCTAssertEqual(Standings.gap(line("jo", 9, 9), line("me", 8, 9)), .ahead(1))
        XCTAssertEqual(Standings.gap(line("me", 8, 9), line("jo", 9, 10)), .behind(1))
        XCTAssertEqual(Standings.gap(line("me", 7, 9), line("jo", 7, 9)), .level)
        XCTAssertNil(Standings.gap(line("me", 0, 0), line("jo", 0, 0)))
        XCTAssertEqual(Standings.gap(line("me", 0, 0), line("jo", 1, 1)), .behind(1))
        XCTAssertEqual(Standings.gap(line("me", 4, 6), line("jo", 8, 9)), .behind(1), "12 more classes says nothing; one more miss does")
    }

    func testStandingNextToTheRightPerson() throws {
        let board = Scoring.rank([line("me", 8, 9), line("jo", 9, 9), line("sam", 7, 9)])
        let mine = try XCTUnwrap(Standings.standing(of: "me", in: board))
        XCTAssertEqual(mine.rank, 2)
        XCTAssertEqual(mine.neighbor?.memberID, "jo")
        XCTAssertEqual(mine.gap, .behind(1))
        XCTAssertTrue(mine.countsClasses)
        let jo = try XCTUnwrap(Standings.standing(of: "jo", in: board))
        XCTAssertEqual(jo.neighbor?.memberID, "me", "on top: the one below")
        XCTAssertEqual(jo.gap, .ahead(1))
        XCTAssertNil(Standings.standing(of: "nobody", in: board))
        let alone = try XCTUnwrap(Standings.standing(of: "me", in: Scoring.rank([line("me", 1, 1)])))
        XCTAssertNil(alone.neighbor)
        XCTAssertNil(alone.gap)
    }

    func testTiedOnTopIsNextToTheOtherOne() throws {
        let board = Scoring.rank([line("me", 5, 5), line("ana", 5, 5), line("zoe", 1, 5)])
        let mine = try XCTUnwrap(Standings.standing(of: "me", in: board))
        XCTAssertEqual(mine.rank, 1)
        XCTAssertEqual(mine.neighbor?.memberID, "ana")
        XCTAssertEqual(mine.gap, .level)
    }

    func testPercentWhenWeTakeDifferentClasses() throws {
        func counts(_ mine: ScoreLine, _ theirs: ScoreLine) throws -> Bool {
            try XCTUnwrap(Standings.standing(of: "me", in: Scoring.rank([mine, theirs]))).countsClasses
        }
        XCTAssertFalse(try counts(line("me", 8, 9), line("priya", 10, 12)), "9 classes and 12 can't be compared by counting")
        XCTAssertTrue(try counts(line("me", 8, 9), line("jo", 9, 10)))
        XCTAssertFalse(try counts(line("me", 8, 9), line("jo", 8, 8)), "8 and 8 would look level")
    }

    private func went(_ member: String, day: Int, hour: Int, _ present: Bool = true) -> SessionSummary {
        session(newYork.date(byAdding: .day, value: day, to: at(2026, 1, 12, hour))!, present: present ? 50 : 0,
                status: present ? .verified : .missed, member: member)
    }

    func testSomeonePassesYou() throws {
        let now = at(2026, 1, 13, 12)
        var sessions = [went("me", day: 0, hour: 9), went("me", day: 0, hour: 11, false), went("me", day: 1, hour: 9),
                        went("jo", day: 0, hour: 9), went("jo", day: 0, hour: 13, false), went("jo", day: 0, hour: 15)]
        let ids = ["me", "jo"]
        XCTAssertNil(Standings.overtake(of: "me", memberIDs: ids, sessions: sessions, in: week, at: now), "level")
        sessions.append(went("jo", day: 1, hour: 10))
        let passed = try XCTUnwrap(Standings.overtake(of: "me", memberIDs: ids, sessions: sessions, in: week, at: now))
        XCTAssertEqual(passed.memberID, "jo")
        XCTAssertEqual(passed.classesAhead, 1)
        XCTAssertEqual(passed.theirs.attendedCount, 3)
        XCTAssertNil(Standings.overtake(of: "me", memberIDs: ids, sessions: sessions, in: week, at: at(2026, 1, 13, 15)), "old news")
        XCTAssertNil(Standings.overtake(of: "me", memberIDs: ["me"], sessions: sessions, in: week, at: now), "left the Crew")
        sessions.append(went("jo", day: 1, hour: 11))
        XCTAssertEqual(Standings.overtake(of: "me", memberIDs: ids, sessions: sessions, in: week, at: now)?.id, passed.id,
                       "already ahead before the newest class: still the same news")
    }

    func testNobodyPassesYouBeforeYourFirstClass() {
        let sessions = [went("jo", day: 0, hour: 9)]
        XCTAssertNil(Standings.overtake(of: "me", memberIDs: ["me", "jo"], sessions: sessions, in: week, at: at(2026, 1, 12, 10)))
    }

    func testWeekStreakSkipsBreaksAndForgivesTheRunningWeek() {
        // Five weeks back: none; four: half; three: a break; two and last: all; this week: a miss so far.
        let sessions = [went("me", day: -35, hour: 9, false),
                        went("me", day: -28, hour: 9), went("me", day: -27, hour: 9, false),
                        went("me", day: -14, hour: 9), went("me", day: -7, hour: 9),
                        went("me", day: 0, hour: 9, false), went("jo", day: -21, hour: 9, false)]
        XCTAssertEqual(Standings.weekStreak(for: "me", sessions: sessions, calendar: newYork, at: at(2026, 1, 13)), 3)
        let better = sessions + [went("me", day: 1, hour: 9)]
        XCTAssertEqual(Standings.weekStreak(for: "me", sessions: better, calendar: newYork, at: at(2026, 1, 14)), 4)
        XCTAssertEqual(Standings.weekStreak(for: "me", sessions: [], calendar: newYork, at: monday), 0)
    }

    func testWeeksWonCountsFinishedWeeksOnly() {
        let sessions = [went("me", day: -14, hour: 9), went("jo", day: -14, hour: 9, false),
                        went("me", day: -7, hour: 9, false), went("jo", day: -7, hour: 9),
                        went("me", day: 0, hour: 9)]
        let now = at(2026, 1, 13)
        XCTAssertEqual(Standings.weeksWon(by: "me", memberIDs: ["me", "jo"], sessions: sessions, calendar: newYork, at: now), 1)
        XCTAssertEqual(Standings.weeksWon(by: "jo", memberIDs: ["me", "jo"], sessions: sessions, calendar: newYork, at: now), 1)
    }

    // MARK: The vote card

    private let crew = ["casey", "me", "sam", "ria"]

    private func cancellation(challenged: Bool, votes: [(String, Bool)] = []) -> Cancellation {
        let start = at(2026, 1, 13, 9)
        var c = Cancellation(id: "c", posterID: "casey", sessionID: "s", classID: "phys", classLabel: "PHYS 151",
                             scheduledStart: start, scheduledEnd: start.adding(minutes: 50), postedAt: start)
        if challenged {
            c.challenge = .init(challengerID: "sam", challengedAt: start.adding(hours: 1), votes: votes.map {
                .init(memberID: $0.0, keepCancellation: $0.1, votedAt: start.adding(hours: 2))
            })
        }
        return c
    }

    func testVoteCardCountsVotesAndGoesAwayAfterMine() throws {
        let now = at(2026, 1, 13, 14)
        let open = cancellation(challenged: true, votes: [("sam", false), ("ria", true)])
        let ask = try XCTUnwrap(CancellationAsk(open, for: "me", memberIDs: crew + ["dev", "lee"], at: now))
        XCTAssertEqual(ask.voted, 2)
        XCTAssertEqual(ask.eligible, 5)
        XCTAssertFalse(ask.startsVote)
        func waiting(_ id: String, _ time: Date) -> Int {
            CancellationAsk.waiting(for: id, in: [open], memberIDs: crew + ["dev", "lee"], at: time).count
        }
        XCTAssertEqual(waiting("me", now), 1)
        XCTAssertEqual(waiting("sam", now), 0, "Sam voted")
        XCTAssertEqual(waiting("casey", now), 0, "the poster has no vote")
        XCTAssertEqual(waiting("me", now.adding(hours: 72)), 0, "over")
        XCTAssertEqual(CancellationAsk(open, for: "sam", memberIDs: crew + ["dev", "lee"], at: now)?.iVoted, true)
    }

    func testNobodyDoubtedItYet() throws {
        let ask = try XCTUnwrap(CancellationAsk.waiting(for: "me", in: [cancellation(challenged: false)], memberIDs: crew,
                                                        at: at(2026, 1, 13, 14)).first)
        XCTAssertTrue(ask.startsVote)
        XCTAssertEqual(ask.voted, 0)
        XCTAssertEqual(ask.eligible, 3)
    }
}
