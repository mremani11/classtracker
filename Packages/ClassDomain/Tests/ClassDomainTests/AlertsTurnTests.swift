import XCTest
@testable import ClassDomain

final class AlertsTurnTests: XCTestCase {
    func testAfterTheFirstPhotoOnceEverythingIsGone() {
        var turn = AlertsTurn()
        XCTAssertFalse(turn.comeUp(on: ScreenTurn()), "no photo yet")
        XCTAssertTrue(turn.photoSent(wasAsked: false))
        XCTAssertTrue(turn.holdsTheScreen, "a badge waits from here on")
        XCTAssertFalse(turn.comeUp(on: ScreenTurn()), "iOS hasn't said")
        turn.checked(canAsk: true)
        for taken in [ScreenTurn(recap: true), ScreenTurn(camera: true), ScreenTurn(stories: true), ScreenTurn(other: true)] {
            XCTAssertFalse(turn.comeUp(on: taken))
        }
        XCTAssertTrue(turn.comeUp(on: ScreenTurn(question: true)), "its own turn isn't in its way")
        turn.cameUp()
        XCTAssertFalse(turn.comeUp(on: ScreenTurn()), "up already")
        XCTAssertEqual(turn.state, .up)
        XCTAssertTrue(turn.answered())
        XCTAssertFalse(turn.answered(), "the sheet says it closed, too")
        XCTAssertFalse(turn.holdsTheScreen)
    }

    func testNeverForSomebodyWhoAnswered() {
        var turn = AlertsTurn()
        XCTAssertFalse(turn.photoSent(wasAsked: true))
        XCTAssertEqual(turn.state, .idle)
        XCTAssertTrue(turn.photoSent(wasAsked: false))
        turn.checked(canAsk: false)   // turned on or refused in iOS
        XCTAssertEqual(turn.state, .idle)
        XCTAssertFalse(turn.comeUp(on: ScreenTurn()))
    }

    func testTheCameraClosingItIsNoAnswer() {
        var turn = AlertsTurn()
        _ = turn.photoSent(wasAsked: false)
        turn.checked(canAsk: true)
        _ = turn.comeUp(on: ScreenTurn())
        turn.cameUp()
        turn.interrupted()
        XCTAssertFalse(turn.answered())
        XCTAssertFalse(turn.photoSent(wasAsked: false), "it waits already")
        XCTAssertFalse(turn.comeUp(on: ScreenTurn(camera: true)))
        XCTAssertTrue(turn.comeUp(on: ScreenTurn()))
        XCTAssertFalse(turn.isSeen, "not yet, this time")
    }

    /// Something else opened in the same moment, and its sheet never appeared.
    func testOneThatNeverAppearedComesLater() {
        var turn = AlertsTurn()
        _ = turn.photoSent(wasAsked: false)
        turn.checked(canAsk: true)
        XCTAssertTrue(turn.comeUp(on: ScreenTurn()))
        XCTAssertFalse(turn.comeUp(on: ScreenTurn(other: true)))
        XCTAssertEqual(turn.state, .up, "it may be on its way, or the other one is in front")
        XCTAssertFalse(turn.comeUp(on: ScreenTurn()), "nothing on screen: it isn't there")
        XCTAssertEqual(turn.state, .waiting)
        XCTAssertTrue(turn.comeUp(on: ScreenTurn()), "so it's asked for again")
        turn.cameUp()
        XCTAssertTrue(turn.answered())
        XCTAssertFalse(turn.holdsTheScreen, "badges go on")
    }

    func testOneINeverSawHasNoAnswer() {
        var turn = AlertsTurn()
        _ = turn.photoSent(wasAsked: false)
        turn.checked(canAsk: true)
        turn.cameUp()
        XCTAssertFalse(turn.isSeen, "not asked for yet")
        _ = turn.comeUp(on: ScreenTurn())
        XCTAssertFalse(turn.answered())
        XCTAssertEqual(turn.state, .waiting, "it comes later")
    }
}
