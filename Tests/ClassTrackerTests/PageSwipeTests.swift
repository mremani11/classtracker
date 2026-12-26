import XCTest
@testable import ClassTracker

/// Which page a swipe goes to, and when it gets there.
final class PageSwipeTests: XCTestCase {
    private func target(_ step: PageStep, on tab: TabRouter.Tab, content: Bool = false, crews: [String] = ["a", "b", "c"],
                        crew: String? = "a") -> SwipeTarget {
        .decide(step, on: tab, contentMoves: content, crewIDs: crews, crewID: crew)
    }

    func testThePagesAreInTheOrderOfTheBar() {
        XCTAssertEqual(target(.next, on: .home), .tab(.stories))
        XCTAssertEqual(target(.back, on: .board), .tab(.stories))
        XCTAssertEqual(target(.back, on: .me), .tab(.board))
        XCTAssertEqual(target(.back, on: .home), .end)
        XCTAssertEqual(target(.next, on: .me), .end)
    }

    func testTheBoardGoesThroughTheCrewsFirst() {
        XCTAssertEqual(target(.next, on: .board, crew: "a"), .crew("b"))
        XCTAssertEqual(target(.next, on: .board, crew: "c"), .tab(.me))
        XCTAssertEqual(target(.back, on: .board, crew: "c"), .crew("b"))
        XCTAssertEqual(target(.back, on: .board, crew: "a"), .tab(.stories))
        XCTAssertEqual(target(.next, on: .board, crew: "one I left"), .crew("b"), "the Board then shows the first")
        for crews in [[], ["a"]] {
            XCTAssertEqual(target(.next, on: .board, crews: crews, crew: crews.first), .tab(.me))
            XCTAssertEqual(target(.back, on: .board, crews: crews, crew: crews.first), .tab(.stories))
        }
    }

    /// Only a tap changes the photo.
    func testASwipeInStoriesAlwaysLeaves() {
        for content in [false, true] {
            XCTAssertEqual(target(.next, on: .stories, content: content), .tab(.board))
            XCTAssertEqual(target(.back, on: .stories, content: content), .tab(.home))
        }
    }

    func testTheHighlightGoesWithThePages() {
        func at(_ shown: TabRouter.Tab, under: TabRouter.Tab = .home, shift: CGFloat = 0, drop: CGFloat? = nil) -> CGFloat {
            PageRow.highlight(shown: shown, under: under, shift: shift, drop: drop)
        }
        XCTAssertEqual(at(.home), 0)
        XCTAssertEqual(at(.home, shift: -0.4), 0.4, accuracy: 0.001)
        // It lands: the other page is the one on screen, and nothing jumps.
        XCTAssertEqual(at(.home, shift: -0.7), at(.stories, shift: 0.3), accuracy: 0.001)
        XCTAssertEqual(at(.board, shift: 0.25), 1.75, accuracy: 0.001)
        XCTAssertEqual(at(.home, shift: 0.1), 0, "it doesn't leave the bar")
        XCTAssertEqual(at(.me, shift: -0.1), 3)
        // Stories over the tab they were opened from.
        XCTAssertEqual(at(.stories, under: .me, drop: 1), 3)
        XCTAssertEqual(at(.stories, under: .me, drop: 0.5), 2)
        XCTAssertEqual(at(.stories, under: .me, drop: 0), 1)
    }

    func testReduceMotionFadesInsteadOfSliding() {
        XCTAssertEqual(PageRow.pose(place: 1, shift: -0.25, reduceMotion: false).x, 0.75, accuracy: 0.001)
        XCTAssertEqual(PageRow.pose(place: 1, shift: -0.25, reduceMotion: false).opacity, 1)
        let coming = PageRow.pose(place: 1, shift: -0.25, reduceMotion: true), leaving = PageRow.pose(place: 0, shift: -0.25, reduceMotion: true)
        XCTAssertEqual(coming.x, 0)
        XCTAssertEqual(coming.opacity, 0.25, accuracy: 0.001)
        XCTAssertEqual(leaving.x, 0)
        XCTAssertEqual(leaving.opacity, 0.75, accuracy: 0.001)
    }

    func testWhatIsUnderTheFingerComesFirst() {
        XCTAssertEqual(target(.next, on: .home, content: true), .content)
        XCTAssertEqual(target(.back, on: .board, content: true), .content)
    }

    func testThePagesFollowTheFinger() {
        XCTAssertEqual(PageStep(finger: -10), .next)
        XCTAssertEqual(PageStep(finger: 10), .back)
        let next = PageDrag(step: .next, hasPage: true), back = PageDrag(step: .back, hasPage: true)
        XCTAssertEqual(next.shift(finger: -100, width: 400), -0.25, accuracy: 0.001)
        XCTAssertEqual(next.shift(finger: -900, width: 400), -1, accuracy: 0.001)
        XCTAssertEqual(next.shift(finger: 100, width: 400), 0, accuracy: 0.001, "not to the other side")
        XCTAssertEqual(back.shift(finger: 100, width: 400), 0.25, accuracy: 0.001)
        XCTAssertEqual(PageDrag(step: .back, hasPage: false).shift(finger: 400, width: 400), 0.12, accuracy: 0.001, "it only gives a little")
        XCTAssertEqual(next.shift(finger: -100, width: 0), 0)
    }

    func testWhenASwipeGoesThrough() {
        let next = PageDrag(step: .next, hasPage: true)
        XCTAssertTrue(next.lands(finger: -210, speed: 0, width: 400), "over half")
        XCTAssertFalse(next.lands(finger: -190, speed: 0, width: 400))
        XCTAssertTrue(next.lands(finger: -40, speed: -600, width: 400), "a flick")
        XCTAssertFalse(next.lands(finger: -10, speed: -600, width: 400), "a twitch")
        XCTAssertFalse(next.lands(finger: -300, speed: 500, width: 400), "thrown back")
        XCTAssertFalse(PageDrag(step: .next, hasPage: false).lands(finger: -400, speed: -900, width: 400))
        XCTAssertTrue(PageDrag(step: .back, hasPage: true).lands(finger: 40, speed: 600, width: 400))
    }

    func testDraggingStoriesDown() {
        XCTAssertEqual(CloseDrag.offset(finger: 80), 80)
        XCTAssertEqual(CloseDrag.offset(finger: -80), 0)
        XCTAssertTrue(CloseDrag.closes(finger: 200, speed: 0))
        XCTAssertTrue(CloseDrag.closes(finger: 60, speed: 1200))
        XCTAssertFalse(CloseDrag.closes(finger: 60, speed: 0), "let go early")
        XCTAssertFalse(CloseDrag.closes(finger: 250, speed: -400), "on its way back up")
    }
}

/// The short messages at the top of the screen.
@MainActor
final class FeedbackTests: XCTestCase {
    func testAProblemIsSaidLikeASuccess() {
        let feedback = Feedback()
        XCTAssertNil(feedback.message)
        feedback.result(of: nil, done: "Comment posted")
        XCTAssertEqual(feedback.message?.text, "Comment posted")
        XCTAssertEqual(feedback.message?.isProblem, false)
        feedback.result(of: "No connection", done: "Comment posted")
        XCTAssertEqual(feedback.message?.text, "No connection")
        XCTAssertEqual(feedback.message?.isProblem, true)
    }

    func testAMessageGoesAwayByItself() async throws {
        let feedback = Feedback()
        feedback.done("OK")
        for _ in 0..<200 where feedback.message != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(feedback.message)
    }
}
