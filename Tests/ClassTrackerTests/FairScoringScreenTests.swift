import XCTest
import ClassDomain
@testable import ClassTracker

/// What the Board and the recap say about ties, sitting out and results that aren't in.
final class FairScoringScreenTests: XCTestCase {
    private func row(_ attended: Int, _ counted: Int, notes: Int = 0, off: Int = 0, notAllIn: Bool = false, notInBet: Bool = false,
                     photos: Int = 0, streak: Int = 0) -> String {
        BoardWords.row(attended: attended, counted: counted, makeup: .init(notes: notes, off: off), notAllIn: notAllIn,
                       notInBet: notInBet, photos: photos, streak: streak)
    }

    func testARowSaysHowTheScoreCameAbout() {
        XCTAssertEqual(row(8, 9, notes: 2, off: 1, photos: 5, streak: 12), "8 of 9 · 2 notes · 1 off")
        XCTAssertEqual(row(8, 9, notes: 1), "8 of 9 · 1 note")
        XCTAssertEqual(row(3, 3, notAllIn: true, photos: 2), "3 of 3 · not all in yet")
        XCTAssertEqual(row(3, 4, notInBet: true, streak: 12), "3 of 4 · not in bet")
        XCTAssertEqual(row(8, 9, photos: 5, streak: 12), "8 of 9 · 12 streak")
        XCTAssertEqual(row(8, 9, photos: 1), "8 of 9 · 1 photo")
        XCTAssertEqual(row(8, 9), "8 of 9")
        XCTAssertEqual(row(0, 0, streak: 12), "No classes yet")
        XCTAssertEqual(row(0, 0, off: 2), "No classes yet · 2 off")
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

    func testTheRecapSaysWhenResultsArentIn() {
        var story = LabRats.story()
        XCTAssertNil(ReelCopy.notAllIn(story))
        story.recap.notAllIn = ["sam"]
        story.recap.stake = .init(text: "buys everyone coffee", inTheBet: ["jo", "sam"], onTheHook: [], waitingFor: ["sam"])
        XCTAssertEqual(ReelCopy.notAllIn(story), "Not all of Sam’s results are in yet. This can still change.")
        XCTAssertEqual(ReelCopy.onTheHook(story)?.headline, "The bet is waiting for results")
        XCTAssertEqual(ReelCopy.onTheHook(story)?.detail, "Nobody’s on the hook until they’re in")
        story.recap.notAllIn = ["sam", "me"]
        XCTAssertEqual(ReelCopy.notAllIn(story), "Not all results are in yet: You and Sam. This can still change.")
        XCTAssertEqual(ReelCopy.winnerLine(story), "Never missed a class.", "my own place would be a guess")
        story.recap.winners = []
        XCTAssertEqual(ReelCopy.winner(story), "No winner yet")
        XCTAssertEqual(ReelCopy.winnerLine(story), "A few results still have to come in.")
    }

    func testThePageSaysItWasMadeWithoutThem() throws {
        var page = try XCTUnwrap(LabRats.story().page)
        XCTAssertNil(ReelCopy.pageNote(page))
        page.notAllIn = [.init(memberID: "sam", name: "Sam", attended: 3, counted: 3)]
        XCTAssertEqual(ReelCopy.pageNote(page), "Made without all the results of Sam")
    }
}
