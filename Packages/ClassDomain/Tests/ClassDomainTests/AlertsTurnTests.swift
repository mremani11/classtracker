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
        XCTAssertFalse(turn.comeUp(on: ScreenTurn()), "up already")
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
        turn.interrupted()
        XCTAssertFalse(turn.answered())
        XCTAssertFalse(turn.photoSent(wasAsked: false), "it waits already")
        XCTAssertFalse(turn.comeUp(on: ScreenTurn(camera: true)))
        XCTAssertTrue(turn.comeUp(on: ScreenTurn()))
    }
}
