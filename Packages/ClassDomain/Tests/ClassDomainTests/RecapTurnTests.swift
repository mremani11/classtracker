import XCTest
@testable import ClassDomain

/// Last week's recap on Home and full screen, and who may cover the screen.
final class RecapTurnTests: XCTestCase {
    private let monday = at(2026, 1, 12, 8)
    private var lastWeek: DateInterval { Recaps.lastFinishedWeek(before: monday, calendar: newYork) }
    private var weekAfter: DateInterval { Recaps.lastFinishedWeek(before: at(2026, 1, 19, 8), calendar: newYork) }

    private func recap(_ winner: String = "jo", week: DateInterval? = nil, counted: Int = 9) -> Recap {
        Recap(period: .week, interval: week ?? lastWeek,
              leaderboard: [LeaderboardEntry(rank: 1, score: ScoreLine(memberID: winner, attendedCount: counted, countedCount: counted))],
              winners: counted > 0 ? [winner] : [], isFinal: true)
    }

    private func card(_ winner: String = "jo", crew: String = "lab", week: DateInterval? = nil) -> RecapTurn.Card {
        RecapTurn.Card(crewID: crew, recap: recap(winner, week: week))
    }

    private func waiting(_ winner: String = "jo") -> RecapTurn {
        var turn = RecapTurn()
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(winner), seen: nil, isSettled: true)
        return turn
    }

    // MARK: Waiting

    func testItWaitsOnceTheDataIsInAndNobodyHasSeenIt() {
        var turn = RecapTurn()
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: nil, seen: nil, isSettled: false)
        XCTAssertNil(turn.waiting, "still loading")
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(), seen: nil, isSettled: false)
        XCTAssertNil(turn.waiting, "it can be Friday's data")
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(), seen: nil, isSettled: true)
        XCTAssertEqual(turn.waiting, card())
        XCTAssertNil(turn.open, "waiting isn't showing")
        XCTAssertFalse(turn.holdsTheScreen(at: monday))

        turn = RecapTurn()
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(), seen: lastWeek.start, isSettled: true)
        XCTAssertNil(turn.waiting, "watched")
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(), seen: lastWeek.start.adding(hours: -7 * 24), isSettled: true)
        XCTAssertNotNil(turn.waiting, "I watched the one before")
        turn = RecapTurn()
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(counted: 0), seen: nil, isSettled: true)
        XCTAssertNil(turn.waiting, "nobody had a class: nothing to show")
    }

    func testAnIgnoredOneMakesPlaceForTheNext() {
        var turn = waiting()
        // Monday a week later, before anything has loaded: the old one is gone at once.
        turn.update(crewID: "lab", lastWeek: weekAfter, recap: nil, seen: nil, isSettled: false)
        XCTAssertNil(turn.waiting)
        turn.update(crewID: "lab", lastWeek: weekAfter, recap: recap("sam", week: weekAfter), seen: nil, isSettled: true)
        XCTAssertEqual(turn.waiting, card("sam", week: weekAfter))
    }

    func testWhileItWaitsItFollowsTheCrew() {
        var turn = waiting("jo")
        // At once, also while more is coming in: Home and the Board change together.
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap("sam"), seen: nil, isSettled: false)
        XCTAssertEqual(turn.waiting, card("sam"))
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: nil, seen: nil, isSettled: false)
        XCTAssertEqual(turn.waiting, card("sam"), "loading again says nothing new")
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap(counted: 0), seen: nil, isSettled: false)
        XCTAssertNil(turn.waiting, "every class turned out to be cancelled")
    }

    func testOnlyTheCrewOnScreen() {
        var turn = waiting()
        turn.update(crewID: "roomies", lastWeek: lastWeek, recap: nil, seen: nil, isSettled: false)
        XCTAssertNil(turn.waiting, "the other Crew's data isn't here any more")
        turn = waiting()
        turn.update(crewID: nil, lastWeek: lastWeek, recap: nil, seen: nil, isSettled: false)
        XCTAssertNil(turn.waiting, "I left")
    }

    // MARK: Open

    func testOpenAndWatched() {
        var turn = waiting()
        turn.open(card(), at: monday)
        XCTAssertTrue(turn.holdsTheScreen(at: monday), "about to come up")
        turn.cameUp()
        XCTAssertTrue(turn.holdsTheScreen(at: monday.adding(minutes: 30)))
        // Jo's Friday turned out to be a miss while I'm watching: the open one is the screen's own business.
        turn.update(crewID: "lab", lastWeek: lastWeek, recap: recap("sam"), seen: nil, isSettled: false)
        XCTAssertEqual(turn.open?.card, card("jo"))
        XCTAssertEqual(turn.close(watched: true), card("jo"), "what to remember as watched")
        XCTAssertNil(turn.open)
        XCTAssertNil(turn.waiting)
        XCTAssertNil(turn.close(watched: true), "once")
    }

    func testTheCameraInterruptsIt() {
        var turn = waiting()
        turn.open(card(), at: monday)
        turn.cameUp()
        XCTAssertNil(turn.close(watched: false))
        XCTAssertFalse(turn.holdsTheScreen(at: monday))
        XCTAssertEqual(turn.waiting, card(), "I haven't seen it: it still waits")
    }

    func testTheWeekEndsWhileItIsOpen() {
        var turn = waiting()
        turn.open(card(), at: monday)
        turn.cameUp()
        turn.update(crewID: "lab", lastWeek: weekAfter, recap: recap("sam", week: weekAfter), seen: nil, isSettled: true)
        XCTAssertNotNil(turn.open, "it doesn't go away under my thumb")
        XCTAssertEqual(turn.close(watched: true), card("jo"))
        XCTAssertEqual(turn.waiting, card("sam", week: weekAfter), "the next one still waits")
    }

    func testWatchedFromStories() {
        var turn = waiting()
        turn.watched(card(crew: "roomies"))
        XCTAssertNotNil(turn.waiting)
        turn.watched(card())
        XCTAssertNil(turn.waiting)
    }

    /// Something else came up at the very same moment: nothing may wait for it forever.
    func testOneThatNeverComesUpHoldsNothing() {
        var turn = waiting()
        turn.open(card(), at: monday)
        XCTAssertTrue(turn.holdsTheScreen(at: monday.addingTimeInterval(1)))
        let later = monday.addingTimeInterval(ScreenTurn.comingUp + 0.1)
        XCTAssertFalse(turn.holdsTheScreen(at: later))
        XCTAssertFalse(turn.holdsTheScreen(at: monday.adding(hours: -1)), "the clock was set back")
        turn.giveUp(at: monday.addingTimeInterval(1))
        XCTAssertNotNil(turn.open, "give it a moment")
        turn.giveUp(at: later)
        XCTAssertNil(turn.open, "it won't show up later out of nowhere")
        XCTAssertEqual(turn.waiting, card())
        turn.open(card(), at: later)
        XCTAssertTrue(turn.holdsTheScreen(at: later), "asked for again")
        turn.cameUp()
        turn.giveUp(at: later.adding(hours: 1))
        XCTAssertNotNil(turn.open, "I'm watching it")
    }

    // MARK: One thing at a time

    func testANewBadgeComesOnlyWhenNothingIsOnScreen() {
        XCTAssertTrue(ScreenTurn().isFreeForABadge)
        for taken in [ScreenTurn(recap: true), ScreenTurn(camera: true), ScreenTurn(stories: true), ScreenTurn(other: true),
                      ScreenTurn(question: true)] {
            XCTAssertFalse(taken.isFreeForABadge)
        }
    }

    // MARK: One opening of the app

    /// Sunday night: a recap and new badges. The recap first, and no badge straight after it.
    func testTheRecapGoesFirstAndABadgeWaitsForTheNextOpening() {
        var opening = OpeningTurn()
        XCTAssertNil(opening.newBadges(recapWaits: true), "not even the small card")
        opening.sawAFullScreen()   // I watched it
        XCTAssertEqual(opening.newBadges(recapWaits: false), 0, "only the small card")
        opening.openedAgain()
        XCTAssertEqual(opening.newBadges(recapWaits: false), 1)
    }

    func testOneFullScreenAnOpening() {
        var opening = OpeningTurn()
        XCTAssertEqual(opening.newBadges(recapWaits: false), 1)
        XCTAssertEqual(opening.newBadges(recapWaits: false), 1, "asking takes nothing: it may not have come up")
        opening.sawAFullScreen()
        XCTAssertEqual(opening.newBadges(recapWaits: false), 0)
        XCTAssertNil(opening.newBadges(recapWaits: true), "another Crew's recap")
        opening.openedAgain()
        XCTAssertEqual(opening.newBadges(recapWaits: false), 1)
    }
}
