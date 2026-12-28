import XCTest
@testable import ClassDomain

/// The owner's rules of 28 December 2026 (`ScoringRules.fair`, `Recaps.settle`, `ResultsIn`).
final class FairScoringTests: XCTestCase {
    /// Mon 11 Jan 2027, New York, with two weeks of classes before it.
    let monday = at(2027, 1, 11)
    var week: DateInterval { Scoring.weekInterval(containing: monday, calendar: newYork) }
    /// The Monday after, 9:00: when the recap is watched.
    let after = at(2027, 1, 18, 9)

    private func line(_ id: String, _ attended: Int, _ counted: Int, minutes: Int = 0) -> ScoreLine {
        ScoreLine(memberID: id, attendedCount: attended, countedCount: counted, minutesPresent: minutes)
    }

    /// 10:00 on the days of the week that starts `weeks` after `monday`, attended or not.
    private func days(_ member: String, weeks: Int = 0, _ went: [Bool], classID: String = "bio", present: Int = 50) -> [SessionSummary] {
        went.enumerated().map { i, went in
            let start = newYork.date(byAdding: .day, value: 7 * weeks + i, to: monday)!.adding(hours: 10)
            return session(start, present: went ? present : 0, status: went ? .verified : .missed, member: member, classID: classID)
        }
    }

    private func recap(_ sessions: [SessionSummary], crew: [String], bet: [String]? = nil, lastSigns: [String: Date] = [:],
                       now: Date? = nil) -> Recap {
        Recaps.build(period: .week, interval: week, memberIDs: crew, sessions: sessions, agreementText: "buys coffee",
                     inTheBet: bet ?? crew, lastSigns: lastSigns, calendar: newYork, at: now ?? after)
    }

    private func settle(_ lines: [ScoreLine], open: [String: Int] = [:]) -> Recap.Stake {
        Recaps.settle("buys coffee", inTheBet: lines.map(\.memberID), lines: lines, open: open)
    }

    // MARK: The same % is the same rank

    func testMinutesBreakNoTie() {
        let board = Scoring.rank([line("jo", 4, 4, minutes: 0), line("sam", 4, 4, minutes: 200), line("ria", 2, 4), line("me", 1, 2, minutes: 90)])
        XCTAssertEqual(board.map(\.memberID), ["jo", "sam", "me", "ria"])
        XCTAssertEqual(board.map(\.rank), [1, 1, 3, 3])
        XCTAssertTrue(board.allSatisfy { $0.gapToAbove?.minutes == nil })
        let shared = recap(days("jo", [true, true], present: 30) + days("sam", [true, true]) + days("me", [true, false]), crew: ["jo", "sam", "me"])
        XCTAssertEqual(shared.winners, ["jo", "sam"])
        XCTAssertEqual(shared.stake?.onTheHook, ["me"])
    }

    func testFinishedWeeksKeepTheirRules() {
        for calendar in [newYork, amsterdam, makeCalendar("Pacific/Kiritimati"), makeCalendar("Etc/GMT+12")] {
            let last = Scoring.weekInterval(containing: at(2026, 12, 23, 12, 0, calendar), calendar: calendar)
            let first = Scoring.weekInterval(containing: at(2026, 12, 30, 12, 0, calendar), calendar: calendar)
            XCTAssertEqual(ScoringRules.rules(for: last), .hoursBreakTies, "\(calendar.timeZone)")
            XCTAssertEqual(ScoringRules.rules(for: first), .fair, "\(calendar.timeZone)")
        }
        // Everything the old rules did, in the last week they count for.
        let old = DateInterval(start: at(2026, 12, 21), end: at(2026, 12, 28))
        func cls(_ who: String, _ minutes: Int) -> SessionSummary { session(at(2026, 12, 21, 10), present: minutes, member: who) }
        func build(_ sessions: [SessionSummary]) -> Recap {
            Recaps.build(period: .week, interval: old, memberIDs: ["jo", "sam", "leo"], sessions: sessions, agreementText: "buys coffee",
                         inTheBet: ["jo", "sam", "leo"], calendar: newYork, at: later)
        }
        let r = build([cls("jo", 50), cls("sam", 40)])
        XCTAssertEqual(r.winners, ["jo"], "hours decided")
        XCTAssertEqual(r.stake?.onTheHook, ["leo"], "no classes was last")
        XCTAssertEqual(r.notAllIn, [])
        XCTAssertEqual(build([cls("jo", 50), cls("sam", 50), cls("leo", 50)]).stake?.onTheHook.count, 3, "a perfect tie was on everyone")
        // December was still running, so it's scored fairly.
        XCTAssertEqual(ScoringRules.rules(for: DateInterval(start: at(2026, 12, 1), end: at(2027, 1, 1))), .fair)
    }

    // MARK: Sitting out

    func testNoClassesSitsOut() {
        let board = Scoring.rank([line("leo", 0, 0), line("jo", 3, 3), line("me", 0, 3)])
        XCTAssertEqual(board.map(\.memberID), ["jo", "me", "leo"])
        XCTAssertEqual(board.map(\.sitsOut), [false, false, true])

        let stake = settle([line("leo", 0, 0), line("jo", 3, 3), line("me", 2, 3)])
        XCTAssertEqual(stake.onTheHook, ["me"], "not Leo")
        XCTAssertEqual(stake.sittingOut, ["leo"])

        let nobody = recap([], crew: ["jo", "me"])
        XCTAssertEqual(nobody.winners, [])
        XCTAssertEqual(nobody.stake?.onTheHook, [])
        XCTAssertEqual(nobody.stake?.isPerfect, false)
    }

    func testOneLeftHasNobodyToLoseTo() {
        let alone = settle([line("jo", 1, 3), line("leo", 0, 0), line("ria", 0, 0)])
        XCTAssertEqual(alone.onTheHook, [])
        XCTAssertFalse(alone.isPerfect)
        XCTAssertFalse(settle([line("jo", 3, 3), line("leo", 0, 0)]).isPerfect, "a perfect week takes two")
    }

    // MARK: Ties

    func testAPerfectWeekPutsNobodyOnTheHook() {
        let all = settle([line("jo", 3, 3), line("me", 5, 5)])
        XCTAssertTrue(all.isPerfect)
        XCTAssertEqual(all.onTheHook, [])
        XCTAssertTrue(settle([line("jo", 3, 3), line("me", 5, 5), line("leo", 0, 0)]).isPerfect, "Leo sat out")
        // Somebody outside the bet missed one: that changes nothing for the bet.
        let r = recap(days("jo", [true]) + days("me", [true]) + days("ria", [false]), crew: ["jo", "me", "ria"], bet: ["jo", "me"])
        XCTAssertEqual(r.stake?.isPerfect, true)
    }

    func testAnyOtherFullTieIsOnEveryone() {
        XCTAssertEqual(settle([line("jo", 1, 2), line("me", 2, 4)]).onTheHook, ["jo", "me"])
        XCTAssertEqual(settle([line("jo", 0, 2), line("me", 0, 4)]).onTheHook, ["jo", "me"], "nobody went at all")
        let withLeo = settle([line("jo", 1, 2), line("me", 2, 4), line("leo", 0, 0)])
        XCTAssertEqual(withLeo.onTheHook, ["jo", "me"])
        XCTAssertEqual(withLeo.sittingOut, ["leo"])
    }

    // MARK: Results that aren't in

    func testTheBetNamesOnlyWhatCantChange() {
        // Sam can still drop below me: wait.
        let sam = settle([line("sam", 4, 4), line("me", 4, 5), line("jo", 5, 5)], open: ["sam": 2])
        XCTAssertEqual(sam.waitingFor, ["sam"])
        XCTAssertEqual(sam.onTheHook, [])
        // Even if they missed it Sam stays above me: it's me.
        let me = settle([line("sam", 4, 4), line("me", 1, 5), line("jo", 5, 5)], open: ["sam": 1])
        XCTAssertEqual(me.onTheHook, ["me"])
        XCTAssertEqual(me.waitingFor, [])
        // Even if they went Sam stays below everyone: it's Sam.
        XCTAssertEqual(settle([line("sam", 0, 4), line("me", 4, 5)], open: ["sam": 1]).onTheHook, ["sam"])
        // They could end level: that would be on both, so it waits.
        XCTAssertEqual(settle([line("sam", 1, 3), line("me", 2, 4)], open: ["sam": 1]).waitingFor, ["sam"])
        // Not perfect while something is missing.
        let almost = settle([line("sam", 4, 4), line("me", 5, 5)], open: ["sam": 1])
        XCTAssertFalse(almost.isPerfect)
        XCTAssertEqual(almost.waitingFor, ["sam"])
        // Nothing from Sam at all isn't sitting out.
        let silent = settle([line("sam", 0, 0), line("me", 5, 5)], open: ["sam": 3])
        XCTAssertEqual(silent.waitingFor, ["sam"])
        XCTAssertEqual(silent.sittingOut, [])
    }

    func testNotOpeningTheAppCrownsNobody() {
        // Sam had three classes in both weeks before. This week only Monday's came in: 100% so far.
        let before = days("sam", weeks: -2, [true, true, true]) + days("sam", weeks: -1, [true, true, true])
        let sessions = before + days("sam", [true]) + days("jo", [true, true, false])
        let r = recap(sessions, crew: ["jo", "sam"])
        XCTAssertEqual(r.notAllIn, ["sam"])
        XCTAssertEqual(r.leaderboard.map(\.memberID), ["jo", "sam"])
        XCTAssertEqual(r.winners, ["jo"])
        XCTAssertEqual(r.stake?.waitingFor, ["sam"])
        // Their app runs: the skipped classes arrive.
        let all = recap(before + days("sam", [true, false, false]) + days("jo", [true, true, false]), crew: ["jo", "sam"])
        XCTAssertEqual(all.notAllIn, [])
        XCTAssertEqual(all.stake?.onTheHook, ["sam"])
        // Only Sam had classes: no winner yet.
        XCTAssertEqual(recap(before + days("sam", [true]), crew: ["jo", "sam"]).winners, [])
        // Sam commented on Friday, so the app ran and there was nothing more to come.
        let comment = recap(sessions, crew: ["jo", "sam"], lastSigns: ["sam": at(2027, 1, 15, 12)])
        XCTAssertEqual(comment.notAllIn, [])
        XCTAssertEqual(comment.winners, ["sam"])
    }

    func testAnUnsureClassIsStillOpen() {
        let unsure = session(at(2027, 1, 17, 20), present: 0, status: .unverified, member: "sam")
        let sessions = days("sam", [true, true]) + [unsure] + days("jo", [true, false])
        XCTAssertEqual(recap(sessions, crew: ["jo", "sam"]).notAllIn, ["sam"])
        let dayLater = recap(sessions, crew: ["jo", "sam"], now: at(2027, 1, 19, 9))
        XCTAssertEqual(dayLater.notAllIn, [], "a miss by then")
        XCTAssertEqual(dayLater.winners, ["sam"])
    }

    private func missing(_ sessions: [SessionSummary], signs: [String: Date] = [:], at now: Date? = nil, patience: TimeInterval = 0) -> Int {
        ResultsIn.missing(memberIDs: ["sam"], sessions: sessions, lastSigns: signs, in: week, calendar: newYork, at: now ?? after,
                          patience: patience)["sam"] ?? 0
    }

    func testWhatIsExpected() {
        let two = days("sam", weeks: -2, [true, true]) + days("sam", weeks: -1, [true, true])
        XCTAssertEqual(missing(two), 2)
        XCTAssertEqual(missing(days("sam", weeks: -1, [true, true])), 0, "one week says nothing yet")
        XCTAssertEqual(missing([]), 0)
        // Every two weeks: never in two weeks in a row.
        XCTAssertEqual(missing(days("sam", weeks: -2, [true], classID: "lab")), 0)
        // A silent week in between: the two before it say what to expect.
        XCTAssertEqual(missing(days("sam", weeks: -3, [true, true]) + days("sam", weeks: -2, [true, true])), 2)
        // After two silent weeks (a break) nothing is expected.
        XCTAssertEqual(missing(days("sam", weeks: -3, [true, true])), 0)
        // Test classes and other people's don't count.
        XCTAssertEqual(missing(two.map { var s = $0; s.isTest = true; return s }), 0)
        XCTAssertEqual(missing(two.map { var s = $0; s.memberID = "jo"; return s }), 0)
    }

    func testWhatIsHere() {
        let two = days("sam", weeks: -2, [true, true]) + days("sam", weeks: -1, [true, true])
        // Marked off counts as an answer, but says nothing about the other class.
        var off = days("sam", [false, false])[1]
        off.notOnThisWeek = true
        XCTAssertEqual(missing(two + [off]), 1)
        // Moved to another day: the same class, so it's here.
        let moved = session(at(2027, 1, 14, 15), member: "sam", classID: "bio")
        XCTAssertEqual(missing(two + [moved] + days("sam", [true])), 0)
        // A later result means the app ran: a class that isn't there wasn't on the timetable any more.
        XCTAssertEqual(missing(two + [session(at(2027, 1, 15, 9), member: "sam", classID: "chem")]), 0)
    }

    func testOnTheBoardALateResultGetsADay() {
        let two = days("sam", weeks: -2, [true, true]) + days("sam", weeks: -1, [true, true])
        let evening = at(2027, 1, 11, 20)
        XCTAssertEqual(missing(two, at: evening), 1, "Monday's; Tuesday's hasn't been")
        XCTAssertEqual(missing(two, at: evening, patience: ResultsIn.patience), 0)
        XCTAssertEqual(missing(two, at: at(2027, 1, 12, 20), patience: ResultsIn.patience), 1)
    }

    func testTheHourAClassIsDueFollowsTheClock() {
        // Summer time starts on Sunday 14 March 2027.
        let week = Scoring.weekInterval(containing: at(2027, 3, 17), calendar: newYork)
        let sessions = [at(2027, 3, 1, 10), at(2027, 3, 8, 10)].map { session($0, member: "sam") }
        func missing(_ now: Date) -> Int {
            ResultsIn.missing(memberIDs: ["sam"], sessions: sessions, in: week, calendar: newYork, at: now)["sam"] ?? 0
        }
        XCTAssertEqual(missing(at(2027, 3, 15, 10, 54)), 0)
        XCTAssertEqual(missing(at(2027, 3, 15, 10, 56)), 1)
    }

    // MARK: How a score came about

    func testNotesAndClassesThatWereOff() {
        let photo = session(monday.adding(hours: 9), present: 0, status: .unverified, member: "sam", photoID: "p", note: "phone died")
        let note = session(monday.adding(hours: 11), present: 0, status: .unverified, member: "sam", note: "phone died")
        let notMine = session(monday.adding(hours: 11), present: 0, status: .unverified, member: "jo", note: "phone died")
        let lastWeek = session(monday.adding(hours: -30), present: 0, status: .unverified, member: "sam", note: "phone died")
        var off = session(monday.adding(hours: 60), present: 0, status: .unverified, member: "sam", note: "strike")
        off.notOnThisWeek = true
        let all = [photo, note, notMine, lastWeek, off] + days("sam", [true, false])
        XCTAssertEqual(ScoreMakeup(of: "sam", sessions: all, in: week, at: monday.adding(hours: 12)), .init(notes: 1, off: 1))
    }

    // MARK: Saved pages

    private func page(_ r: Recap) throws -> WeekPage {
        try XCTUnwrap(WeekPages.page(from: r, crewID: "g", crewName: "G", names: [:], sessions: [], posts: [], reactions: [], comments: [],
                                     season: nil, calendar: newYork))
    }

    func testAPageCanStillBecomePerfectAndOldPagesStillOpen() throws {
        let crew = ["jo", "me"]
        let named = try page(recap(days("jo", [true, true]) + days("me", [true, false]), crew: crew))
        let perfect = try page(recap(days("jo", [true, true]) + days("me", [true, true]), crew: crew))
        XCTAssertEqual(named.stake?.losers.map(\.memberID), ["me"])
        XCTAssertEqual(perfect.stake?.losers, [])
        XCTAssertTrue(WeekPages.mayReplace(named, with: perfect, memberIDs: crew, hasPosts: true))
        XCTAssertNil(perfect.notAllIn)
        XCTAssertEqual(try JSONDecoder().decode(WeekPage.self, from: JSONEncoder().encode(perfect)), perfect)

        // A page saved before this version has neither of the new parts.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(named)) as? [String: Any])
        var stake = try XCTUnwrap(json["stake"] as? [String: Any])
        stake["people"] = nil
        json["stake"] = stake
        json["notAllIn"] = nil
        let old = try JSONDecoder().decode(WeekPage.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.stake?.losers.map(\.memberID), ["me"])
        XCTAssertNil(old.stake?.people)
        XCTAssertNil(old.notAllIn)
    }
}
