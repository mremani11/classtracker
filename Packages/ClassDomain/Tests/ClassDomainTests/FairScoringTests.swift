import XCTest
@testable import ClassDomain

/// The owner's rules of 28 December 2026 (`ScoringRules.fair`, `Recaps.settle`).
final class FairScoringTests: XCTestCase {
    /// Mon 11 Jan 2027, New York.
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

    private func recap(_ sessions: [SessionSummary], crew: [String], bet: [String]? = nil) -> Recap {
        Recaps.build(period: .week, interval: week, memberIDs: crew, sessions: sessions, agreementText: "buys coffee",
                     inTheBet: bet ?? crew, calendar: newYork, at: after)
    }

    private func settle(_ lines: [ScoreLine]) -> Recap.Stake {
        Recaps.settle("buys coffee", inTheBet: lines.map(\.memberID), lines: lines)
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
        XCTAssertEqual(try JSONDecoder().decode(WeekPage.self, from: JSONEncoder().encode(perfect)), perfect)

        // A page saved before this version doesn't have the new part.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(named)) as? [String: Any])
        var stake = try XCTUnwrap(json["stake"] as? [String: Any])
        stake["people"] = nil
        json["stake"] = stake
        let old = try JSONDecoder().decode(WeekPage.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.stake?.losers.map(\.memberID), ["me"])
        XCTAssertNil(old.stake?.people)
    }
}
