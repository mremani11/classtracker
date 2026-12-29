import SwiftUI
import XCTest
import ClassDomain
@testable import ClassTracker

/// What the Board and the recap say about ties, sitting out and perfect weeks.
final class FairScoringScreenTests: XCTestCase {
    private func row(_ attended: Int, _ counted: Int, notes: Int = 0, off: Int = 0, notInBet: Bool = false,
                     photos: Int = 0, streak: Int = 0) -> String {
        BoardWords.row(attended: attended, counted: counted, makeup: .init(notes: notes, off: off),
                       notInBet: notInBet, photos: photos, streak: streak)
    }

    func testARowSaysHowTheScoreCameAbout() {
        XCTAssertEqual(row(8, 9, notes: 2, off: 1, photos: 5, streak: 12), "8 of 9 · 2 notes · 1 off")
        XCTAssertEqual(row(8, 9, notes: 1), "8 of 9 · 1 note")
        XCTAssertEqual(row(3, 4, notInBet: true, streak: 12), "3 of 4 · not in bet")
        XCTAssertEqual(row(8, 9, photos: 5, streak: 12), "8 of 9 · 12 streak")
        XCTAssertEqual(row(8, 9, photos: 1), "8 of 9 · 1 photo")
        XCTAssertEqual(row(8, 9), "8 of 9")
        XCTAssertEqual(row(0, 0, streak: 12), "No classes yet")
        XCTAssertEqual(row(0, 0, off: 2), "No classes yet · 2 off")
    }

    func testARowSaysWhenNobodyHeardFromSomeone() {
        func away(_ attended: Int, _ counted: Int, notInBet: Bool = false, sitsOut: Bool = false) -> String {
            BoardWords.row(attended: attended, counted: counted, makeup: .init(notes: 0, off: 0), notInBet: notInBet, isAway: true,
                           sitsOut: sitsOut, photos: 0, streak: 0)
        }
        XCTAssertEqual(away(0, 0, sitsOut: true), "No word for 35 days · sits out")
        XCTAssertEqual(away(1, 2, sitsOut: true), "1 of 2 · no word for 35 days · sits out")
        XCTAssertEqual(away(0, 0, notInBet: true), "No word for 35 days · not in bet")
        XCTAssertEqual(away(0, 0), "No word for 35 days", "a Crew without a bet")
        XCTAssertNil(BetCopy.away([]))
        XCTAssertEqual(BetCopy.away(["Kim"]), "Kim sits out: their app hasn’t run for 35 days")
        XCTAssertEqual(BetCopy.away(["Kim", "Leo"]), "Kim and Leo sit out: their apps haven’t run for 35 days")
    }

    func testTheRecapSaysWhySomeoneSatOut() {
        var story = LabRats.story()
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: ["me", "jo", "leo"], onTheHook: [], sittingOut: ["leo"],
                                  away: ["leo"], isPerfect: true)
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "A perfect week for everyone else in the bet")
        XCTAssertEqual(ReelCopy.away(story), "\(story.names["leo"] ?? "Someone") sat out: their app hadn’t run for 35 days")
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: ["me", "jo", "leo"], onTheHook: ["me", "jo"], sittingOut: ["leo"],
                                  away: ["leo"])
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "Everyone else in the bet tied, so it’s on all of them")
        story.recap.stake?.away = ["me"]
        XCTAssertEqual(ReelCopy.away(story), "You sat out: your app hadn’t run for 35 days")
        story.recap.stake?.away = []
        XCTAssertNil(ReelCopy.away(story), "no classes: the line above says it")
    }

    @MainActor
    func testARowBreaksOnlyBetweenItsParts() {
        XCTAssertEqual(BoardWords.pieces("1 of 2 · 1 off · not in bet"), ["1 of 2 ·", "1 off ·", "not in bet"])
        XCTAssertEqual(BoardWords.pieces("No classes yet"), ["No classes yet"])
        func size(_ words: String, in width: CGFloat = 1000) -> CGSize {
            UIHostingController(rootView: BoardLine(words: words).font(.system(size: 12)).fixedSize(horizontal: width == 1000, vertical: true))
                .sizeThatFits(in: CGSize(width: width, height: 1000))
        }
        let whole = size("1 of 2 · 1 off · not in bet"), line = whole.height
        XCTAssertGreaterThan(line, 0)
        // Room for "not" but not for all of "not in bet": it goes to the next line, in one piece.
        XCTAssertEqual(size("1 of 2 · 1 off · not in bet", in: whole.width - 10).height, 2 * line, accuracy: 1)
        XCTAssertEqual(size("No classes yet · not in bet", in: size("No classes yet ·").width + 5).height, 2 * line, accuracy: 1)
        // Wider than the row by itself (large text): it wraps, and nothing is cut off.
        XCTAssertGreaterThan(size("No classes yet", in: size("No classes yet").width / 2).height, 1.5 * line)
        // 177 is what a row leaves for its words on a 375 pt phone.
        func height(_ words: String) -> CGFloat {
            UIHostingController(rootView: BoardLine(words: words).font(.figtree(.caption)).fixedSize(horizontal: false, vertical: true))
                .sizeThatFits(in: CGSize(width: 177, height: 1000)).height
        }
        XCTAssertEqual(height("No word for 35 days · sits out"), height("1 of 2"), accuracy: 1)
    }

    func testTheRecapCelebratesAPerfectWeek() {
        var story = LabRats.story()
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: ["me", "jo"], onTheHook: [], isPerfect: true)
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "A perfect week for everyone in the bet")
        XCTAssertEqual(ReelCopy.onTheHook(story)?.detail, "Nobody’s on the hook")
        story.recap.stake?.sittingOut = ["leo"]
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "A perfect week for everyone in the bet who had classes")
    }

    func testATieLeavesOutWhoSatOut() {
        var story = LabRats.story()
        let stake = Recap.Stake(text: "buys everyone coffee", inTheBet: ["me", "jo", "leo"], onTheHook: ["me", "jo"], sittingOut: ["leo"])
        story.recap.stake = stake
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "Everyone in the bet who had classes tied, so it’s on all of them")
        XCTAssertFalse(ReelCopy.everyoneTied(stake))
        // One left: nobody to compare with.
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: ["me", "leo"], onTheHook: [], sittingOut: ["leo"])
        XCTAssertNil(ReelCopy.onTheHook(story))
    }

    // MARK: The card on Home

    /// A week under the new rules (Mon 11 Jan 2027). What somebody did in their classes; nothing: no classes.
    private func story(_ went: [String: [Bool]], bet: [String]) -> RecapStory {
        let calendar = LabRats.calendar
        let week = Scoring.weekInterval(containing: calendar.date(from: DateComponents(year: 2027, month: 1, day: 13))!, calendar: calendar)
        let sessions = went.flatMap { who, list in
            list.enumerated().map { i, went -> SessionSummary in
                let start = calendar.date(byAdding: .hour, value: 24 * i + 10, to: week.start)!
                return SessionSummary(id: "\(who)\(i)", memberID: who, classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                                      scheduledEnd: start.addingTimeInterval(3000), minutesPresent: went ? 50 : 0,
                                      status: went ? .verified : .missed)
            }
        }
        var story = LabRats.story()
        story.recap = Recaps.build(period: .week, interval: week, memberIDs: ["me", "jo", "leo"], sessions: sessions,
                                   agreementText: "buys everyone coffee", inTheBet: bet, calendar: calendar,
                                   at: week.end.addingTimeInterval(3 * 86_400))
        return story
    }

    /// The card, then the winner and the bet on the recap it opens.
    private func words(_ story: RecapStory) -> [String?] {
        [CrewCopy.recapTitle(story.recap, names: story.names, me: "me"), ReelCopy.winner(story), ReelCopy.onTheHook(story)?.headline]
    }

    func testTheCardOnHomeSaysWhatItsRecapSays() {
        let all = ["me", "jo", "leo"]
        // A perfect week, also when Leo had no classes.
        XCTAssertEqual(words(story(["me": [true], "jo": [true, true], "leo": [true]], bet: all)),
                       ["3 of you win. Nobody’s on the hook", "You, Jo and Leo win the week", "A perfect week for everyone in the bet"])
        let leoOut = story(["me": [true], "jo": [true, true]], bet: all)
        XCTAssertEqual(words(leoOut), ["You and Jo win. Nobody’s on the hook", "You and Jo win the week",
                                       "A perfect week for everyone in the bet who had classes"])
        XCTAssertEqual(CrewCopy.recapSub(leoOut.recap, me: "leo"), "Tap to watch last week", "Leo has no place")
        // Leo sits out: the lowest of the others, and a tie between them.
        XCTAssertEqual(words(story(["me": [true, false], "jo": [true]], bet: all)),
                       ["Jo wins. You’re on the hook", "Jo wins the week", "You’re on the hook"])
        XCTAssertEqual(words(story(["me": [true, false], "jo": [false, true]], bet: all)),
                       ["You and Jo win. 2 on the hook", "You and Jo win the week",
                        "Everyone in the bet who had classes tied, so it’s on all of them"])
        // One left, and nobody at all: the bet isn't mentioned.
        XCTAssertEqual(words(story(["jo": [true, false]], bet: all)), ["Jo wins.", "Jo wins the week", nil])
        let empty = story([:], bet: all)
        XCTAssertEqual(words(empty), ["Nobody wins the week", "Nobody wins the week", nil])
        XCTAssertFalse(empty.recap.hasActivity, "so it never waits on Home")
        // Nobody went: on all of them, and nobody wins.
        XCTAssertEqual(words(story(["me": [false], "jo": [false], "leo": [false]], bet: all)),
                       ["Everyone tied. You’re all on the hook", "Nobody wins the week", "Everyone tied, so you’re all on the hook"])
        let leoOutToo = story(["me": [false], "jo": [false]], bet: all)
        XCTAssertEqual(words(leoOutToo), ["Nobody wins the week. 2 on the hook", "Nobody wins the week",
                                          "Everyone in the bet who had classes tied, so it’s on all of them"])
        XCTAssertEqual(CrewCopy.recapSub(leoOutToo.recap, me: "me") + ".", ReelCopy.winnerLine(leoOutToo))
    }
}
