import XCTest
import UIKit
@testable import ClassTracker

extension Swiping {
    /// Sideways only.
    func move(_ x: CGFloat) { move(CGPoint(x: x, y: 0)) }
    func end(_ x: CGFloat, speed: CGFloat?) { end(CGPoint(x: x, y: 0), speed: speed.map { CGPoint(x: $0, y: 0) }) }
}

/// The finger between pages: what starts, what is left when it ends in an odd way, and which Crew gets loaded.
@MainActor
final class SwipingTests: XCTestCase {
    private var selected = "a"
    private var loaded: [String] = []
    private var router: TabRouter!
    private var swiping: Swiping!

    override func setUp() async throws {
        selected = "a"
        loaded = []
        router = TabRouter(myCrewIDs: { ["a", "b", "c"] })
        router.select(.board)
        swiping = Swiping(router: router, crewIDs: { ["a", "b", "c"] }, selectedCrewID: { self.selected },
                          selectCrew: { self.selected = $0; self.loaded.append($0) }, pause: .milliseconds(150))
        swiping.width = 400
        swiping.height = 800
    }

    private func start(_ x: CGFloat, on view: UIView? = nil) -> PanStart {
        PanStart(way: CGPoint(x: x, y: 0), touched: view, point: .zero, window: nil)
    }

    private func swipe(_ x: CGFloat) {
        XCTAssertTrue(swiping.begin(start(x)))
        swiping.move(0)
        swiping.move(x)
        swiping.end(x, speed: 0)
    }

    /// The pages glide to their place; without a screen that can be at once.
    private func until(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what, line: line)
    }

    private func inWindow() -> [TabRouter.Tab] { TabRouter.Tab.allCases.filter(swiping.isInWindow) }

    private func expectAtRest(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(swiping.tabShift, 0, file: file, line: line)
        XCTAssertEqual(swiping.crewPart, 0, file: file, line: line)
    }

    func testCancelledGoesBack() {
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(0)
        swiping.move(-300)
        XCTAssertEqual(swiping.crewPart, 0.75, accuracy: 0.001)
        XCTAssertEqual(swiping.crewMove, Swiping.CrewMove(from: "a", to: "b"))
        XCTAssertEqual(swiping.tabShift, 0, "the page itself stays")
        XCTAssertEqual(swiping.barPosition, 2, "and so does the bar")
        swiping.end(-300, speed: nil)
        expectAtRest()
        XCTAssertEqual(swiping.boardCrewID, "a")
        XCTAssertEqual(router.tab, .board)
    }

    /// Allowed to start, but something else got the finger: no end will come.
    func testNothingMovesBeforeTheFirstMove() {
        XCTAssertTrue(swiping.begin(start(-10)))
        XCTAssertFalse(swiping.isMovingCrews)
        XCTAssertFalse(swiping.isMovingTabs)
    }

    func testANewDragWhileTheLastOneSettles() {
        swipe(-300)
        XCTAssertEqual(swiping.boardCrewID, "b")
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(0)
        swiping.move(-100)
        XCTAssertTrue(swiping.isMovingCrews, "the first one's end doesn't stop this one")
        XCTAssertEqual(swiping.crewPart, 0.25, accuracy: 0.001)
        XCTAssertEqual(swiping.crewMove, Swiping.CrewMove(from: "b", to: "c"))
        swiping.end(-300, speed: 0)
        XCTAssertEqual(swiping.boardCrewID, "c")
    }

    func testTheScreenChangesUnderTheFinger() {
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(-200)
        router.select(.me)
        swiping.screenChanged()
        expectAtRest()
        XCTAssertFalse(swiping.isMovingCrews)
        swiping.move(-300)   // the finger is still down
        swiping.end(-300, speed: 0)
        expectAtRest()
        XCTAssertEqual(swiping.boardCrewID, "a")
        XCTAssertEqual(router.tab, .me)
    }

    func testTheAppGoesAway() {
        router.select(.home)
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(-200)
        XCTAssertTrue(swiping.isMovingTabs)
        XCTAssertNotNil(swiping.storiesDrawn)
        swiping.reset()
        expectAtRest()
        XCTAssertFalse(swiping.isMovingTabs)
        XCTAssertNil(swiping.storiesDrawn)
        XCTAssertEqual(router.shown, .home)
    }

    /// The bar isn't inside the opened screen, so looking under the finger isn't enough.
    func testNoSwipeWhileAScreenIsOpen() {
        let navigation = UINavigationController(rootViewController: UIViewController())
        swiping.watch(navigation, on: .board)
        XCTAssertTrue(swiping.begin(start(-10)))
        navigation.pushViewController(UIViewController(), animated: false)
        XCTAssertFalse(swiping.begin(start(-10, on: UIView())), "over the tab bar, with the bet open")
        router.select(.me)
        XCTAssertTrue(swiping.begin(start(10)), "it's open on another tab")
    }

    func testWhichPagesAreInTheWindow() async throws {
        router.select(.home)
        XCTAssertEqual(inWindow(), [.home])
        XCTAssertTrue(swiping.begin(start(-10)))
        XCTAssertEqual(inWindow(), [.home], "nothing moves yet")
        swiping.move(0)
        XCTAssertEqual(inWindow(), [.home, .stories])
        swiping.reset()
        XCTAssertEqual(inWindow(), [.home])
        XCTAssertTrue(swiping.begin(start(10)))
        swiping.move(0)
        XCTAssertEqual(inWindow(), [.home], "nothing before the first one")
        swiping.reset()

        router.select(.me)
        XCTAssertTrue(swiping.begin(start(10)))
        swiping.move(0)
        XCTAssertEqual(inWindow(), [.board, .me], "only the one that comes in")
        swiping.end(300, speed: 0)
        XCTAssertEqual(router.shown, .board)
        try await until("they settle") { !swiping.isMovingTabs }
        XCTAssertEqual(inWindow(), [.board])
    }

    // MARK: Stories

    /// Home → Stories → Board and back, with a finger. Stories count as watched only once they're at rest.
    func testThroughStoriesAndBack() async throws {
        router.select(.home)
        swipe(-300)
        XCTAssertEqual(router.shown, .stories)
        XCTAssertEqual(swiping.barPosition, 1)
        let first = try XCTUnwrap(router.stories?.id)
        XCTAssertEqual(swiping.storiesDrawn?.id, first)
        XCTAssertNil(swiping.storiesDrop, "from the side, not from below")
        try await until("they land") { swiping.landed == first }
        XCTAssertTrue(swiping.isBarAway)
        XCTAssertEqual(inWindow(), [.stories], "nothing behind them")

        XCTAssertTrue(swiping.begin(start(-10)))
        XCTAssertTrue(swiping.isBarAway, "nothing moves yet")
        swiping.move(-100)
        XCTAssertFalse(swiping.isBarAway, "the bar is back, to see where it goes")
        XCTAssertEqual(inWindow(), [.stories, .board])
        XCTAssertEqual(swiping.barPosition, 1.25, accuracy: 0.001)
        swiping.end(-300, speed: 0)
        XCTAssertEqual(router.shown, .board)
        try await until("they're gone") { swiping.storiesDrawn == nil }
        XCTAssertNil(swiping.landed)
        XCTAssertFalse(swiping.isBarAway)

        swipe(300)
        XCTAssertEqual(router.shown, .stories)
        XCTAssertNotEqual(router.stories?.id, first, "afresh")
        try await until("they land again") { swiping.landed != nil }
        swipe(300)
        XCTAssertEqual(router.shown, .home)
        XCTAssertNil(router.stories)
    }

    /// Half dragged in and let go: nobody has watched anything.
    func testStoriesThatDontMakeIt() async throws {
        router.select(.home)
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(-190)
        XCTAssertNotNil(swiping.storiesDrawn)
        XCTAssertNil(swiping.landed)
        XCTAssertNil(router.stories, "not open")
        XCTAssertEqual(swiping.barPosition, 0.475, accuracy: 0.001)
        swiping.end(-190, speed: 0)
        XCTAssertEqual(router.shown, .home)
        try await until("they're gone") { swiping.storiesDrawn == nil }
        XCTAssertNil(swiping.landed)
    }

    /// Opened by a tap they come up over their tab, and dragged down they go back to it.
    func testStoriesUpAndDownOverTheirTab() async throws {
        router.select(.me)
        router.openStories()
        XCTAssertEqual(swiping.storiesDrop, 1, "below the screen before anything moves: no flash")
        XCTAssertEqual(swiping.barPosition, 3, "still on Me")
        XCTAssertEqual(inWindow(), [.stories, .me])
        XCTAssertEqual(swiping.place(of: .me), 0, "right behind them")
        swiping.screenChanged()
        try await until("they land") { swiping.landed == router.stories?.id }
        XCTAssertEqual(swiping.barPosition, 1)
        XCTAssertEqual(inWindow(), [.stories])

        let down = PanStart(way: CGPoint(x: 0, y: 10), touched: nil, point: .zero, window: nil)
        XCTAssertTrue(swiping.begin(down))
        swiping.move(CGPoint(x: 0, y: 100))
        XCTAssertEqual(try XCTUnwrap(swiping.storiesDrop), 0.125, accuracy: 0.001)
        swiping.end(CGPoint(x: 0, y: 100), speed: .zero)
        XCTAssertEqual(router.shown, .stories, "let go early")
        try await until("back in place") { swiping.storiesDrop == nil }

        XCTAssertTrue(swiping.begin(down))
        swiping.move(CGPoint(x: 0, y: 400))
        XCTAssertEqual(inWindow(), [.stories, .me])
        XCTAssertEqual(swiping.barPosition, 2, accuracy: 0.001, "half way back to Me")
        swiping.end(CGPoint(x: 0, y: 400), speed: .zero)
        try await until("closed") { router.stories == nil }
        XCTAssertEqual(router.shown, .me)
        XCTAssertEqual(swiping.barPosition, 3)
        XCTAssertFalse(swiping.begin(down), "only Stories go down")
    }

    /// Up or slanting: taken, so the photo doesn't get it for a tap, and nothing moves.
    func testADragInStoriesIsNeverATap() async throws {
        let up = PanStart(way: CGPoint(x: 0, y: -10), touched: nil, point: .zero, window: nil)
        XCTAssertFalse(swiping.begin(up), "on the Board the list scrolls")
        router.openStories()
        swiping.screenChanged()
        try await until("they land") { swiping.landed != nil }
        for way in [CGPoint(x: 0, y: -10), CGPoint(x: 10, y: 10), CGPoint(x: -10, y: -10)] {
            let before = Date.now
            XCTAssertTrue(swiping.begin(PanStart(way: way, touched: nil, point: .zero, window: nil)))
            swiping.move(CGPoint(x: way.x * 30, y: way.y * 30))
            XCTAssertEqual(inWindow(), [.stories])
            XCTAssertTrue(swiping.isBarAway)
            swiping.end(CGPoint(x: way.x * 30, y: way.y * 30), speed: CGPoint(x: way.x * 100, y: way.y * 100))
            XCTAssertEqual(router.shown, .stories)
            XCTAssertGreaterThanOrEqual(swiping.dragEndedAt, before, "a tap at this moment doesn't count")
        }
        // At the end of Stories there's a list: it scrolls.
        let list = UIScrollView()
        XCTAssertFalse(swiping.begin(PanStart(way: CGPoint(x: 0, y: -10), touched: list, point: .zero, window: nil)))
    }

    func testClosedFromOutside() async throws {
        router.select(.home)
        router.openStories()
        swiping.screenChanged()
        try await until("they land") { swiping.landed != nil }
        router.openBoard()   // the camera, or "See the board"
        swiping.screenChanged()
        XCTAssertEqual(inWindow(), [.board])
        XCTAssertNil(swiping.landed)
        XCTAssertFalse(swiping.isBarAway)
        XCTAssertNil(swiping.storiesDrawn)
    }

    /// Home stays in the window for a moment, right under Stories.
    func testHomesPhotosDontTakeAStoriesSwipe() {
        router.select(.home)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let photo = SwipeZone.Marker(in: swiping)
        photo.frame = window.bounds
        photo.tab = .home
        photo.goes = { _ in }
        window.addSubview(photo)
        let left = PanStart(way: CGPoint(x: -10, y: 0), touched: nil, point: CGPoint(x: 200, y: 200), window: window)
        XCTAssertTrue(swiping.begin(left))
        swiping.move(-200)
        XCTAssertNil(swiping.storiesDrawn, "on Home, one more photo")
        swiping.end(0, speed: 0)
        router.openStories()
        swiping.reset()
        XCTAssertTrue(swiping.begin(left))
        swiping.move(-200)
        XCTAssertEqual(inWindow(), [.stories, .board])
        swiping.reset()
    }

    func testNoSwipeStartsOnTheBar() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let bar = SwipeZone.Marker(in: swiping)
        bar.frame = window.bounds
        window.addSubview(bar)
        let on = PanStart(way: CGPoint(x: -10, y: 0), touched: nil, point: CGPoint(x: 200, y: 400), window: window)
        XCTAssertTrue(on.isInside(bar))
        XCTAssertFalse(swiping.begin(on))
        // Home's photo, with one more to go: the swipe is for that.
        var went: [PageStep] = []
        bar.goes = { went.append($0) }
        XCTAssertTrue(swiping.begin(on))
        swiping.move(0)
        swiping.move(-100)
        expectAtRest()
        swiping.end(-100, speed: 0)
        XCTAssertEqual(went, [.next])
        XCTAssertEqual(swiping.boardCrewID, "a")
    }

    /// Past two Crews: only the one it stays on is loaded in full.
    func testACrewIsLoadedOnceTheSwipingIsOver() async throws {
        swipe(-300)
        swipe(-300)
        XCTAssertEqual(swiping.boardCrewID, "c", "on the Board at once")
        XCTAssertEqual(loaded, [])
        for _ in 0..<100 where loaded.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(loaded, ["c"])
        XCTAssertEqual(swiping.boardCrewID, "c")
    }

    /// The bet's page signs for the selected Crew: it has to be the one on the Board, also right after a swipe.
    func testTheBetAndFriendsOpenForTheCrewShown() async throws {
        swipe(-300)
        XCTAssertEqual(selected, "a", "not loaded in full yet")
        var whenOpened: String?
        swiping.openFromBoard { whenOpened = selected }
        XCTAssertEqual(whenOpened, "b", "selected before it opens")
        XCTAssertEqual(swiping.boardCrewID, "b")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(loaded, ["b"], "and only once")
    }

    func testAnotherCrewPickedMeanwhileWins() {
        swipe(-300)
        selected = "c"   // on Home, or from a Crew card
        XCTAssertEqual(swiping.boardCrewID, "c")
        swiping.settleCrew()
        XCTAssertEqual(loaded, [])
        swiping.pickCrew("a")
        XCTAssertEqual(swiping.boardCrewID, "a")
    }

    /// By its name, over several: straight from one to the other, once both are drawn.
    func testACrewPickedByItsNameGoesOverInPlace() async throws {
        swiping.pickCrew("c")
        XCTAssertEqual(swiping.boardCrewID, "c")
        XCTAssertEqual(loaded, [], "not while it glides")
        XCTAssertEqual(swiping.crewMove, Swiping.CrewMove(from: "a", to: "c", isPicked: true))
        XCTAssertEqual(swiping.crewPart, 0, "still as the old one looks")
        swiping.glideCrew()
        try await until("it settles") { swiping.crewMove == nil }
        expectAtRest()
        try await until("loaded in full") { loaded == ["c"] }
        XCTAssertEqual(swiping.boardCrewID, "c")
        swiping.pickCrew("c")
        XCTAssertNil(swiping.crewMove, "it's there already")
        // Its bet, right after the tap: never the other Crew's.
        swiping.pickCrew("a")
        var whenOpened: String?
        swiping.openFromBoard { whenOpened = selected }
        XCTAssertEqual(whenOpened, "a")
    }

    // MARK: The finger itself

    func testLeavingTheWindowEndsTheDrag() async throws {
        var ends: [CGPoint?] = []
        let coordinator = PanWatcher.Coordinator(PanWatcher(begins: { _ in true }, moves: { _ in }, ends: { ends.append($1) }))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }
        let anchor = PanWatcher.Anchor(coordinator)
        window.rootViewController?.view.addSubview(anchor)
        XCTAssertTrue(coordinator.pan.view === window.rootViewController?.view)
        coordinator.follow(.began, moved: .zero, speed: .zero)
        anchor.removeFromSuperview()
        for _ in 0..<50 where ends.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(ends, [nil], "cancelled, once")
        XCTAssertNil(coordinator.pan.view)
        coordinator.follow(.ended, moved: .zero, speed: .zero)
        XCTAssertEqual(ends.count, 1)
    }

    /// What a coordinator tells, as (moves, ends).
    private final class Heard {
        var moves: [CGPoint] = []
        var ends: [(moved: CGPoint, speed: CGPoint?)] = []
    }

    private func listen(_ heard: Heard, allows: Bool = true) -> PanWatcher.Coordinator {
        PanWatcher.Coordinator(PanWatcher(begins: { _ in allows }, moves: { heard.moves.append($0) },
                                          ends: { heard.ends.append((moved: $0, speed: $1)) }))
    }

    func testTheScreenDoesntJumpWhenADragStarts() {
        let heard = Heard(), finger = listen(heard)
        finger.follow(.began, moved: CGPoint(x: -10, y: 2), speed: .zero)
        finger.follow(.changed, moved: CGPoint(x: -60, y: 2), speed: .zero)
        finger.follow(.ended, moved: CGPoint(x: -200, y: 2), speed: .zero)
        XCTAssertEqual(heard.moves.map(\.x), [0, -50])
        XCTAssertEqual(heard.ends.map { $0.moved.x }, [-200], "all of it counts")
    }

    /// The app was busy (it opened, or made the next tab) while the finger did the whole swipe.
    func testASwipeThatIsHeardLateStillLands() throws {
        let heard = Heard(), finger = listen(heard)
        finger.follow(.began, moved: CGPoint(x: -320, y: 0), speed: .zero)
        XCTAssertEqual(heard.moves.map(\.x), [-310], "the page is where the finger is")
        finger.follow(.ended, moved: CGPoint(x: -321, y: 0), speed: .zero)
        let end = try XCTUnwrap(heard.ends.first)

        router.select(.home)
        XCTAssertTrue(swiping.begin(start(-320)))
        swiping.move(heard.moves[0].x)
        swiping.end(end.moved, speed: end.speed)
        XCTAssertEqual(router.shown, .stories)
    }

    /// So late that it was over before anything was heard of it.
    func testASwipeThatIsHeardOnlyAtItsEnd() {
        let heard = Heard(), finger = listen(heard)
        XCTAssertTrue(finger.gestureRecognizerShouldBegin(finger.pan))
        finger.follow(.ended, moved: CGPoint(x: -320, y: 0), speed: .zero)
        XCTAssertEqual(heard.moves.count, 1, "it starts, so the page can go somewhere")
        XCTAssertEqual(heard.ends.map { $0.moved.x }, [-320])
        finger.follow(.ended, moved: CGPoint(x: -320, y: 0), speed: .zero)
        XCTAssertEqual(heard.ends.count, 1)

        let others = Heard(), notMine = listen(others, allows: false)
        XCTAssertFalse(notMine.gestureRecognizerShouldBegin(notMine.pan))
        notMine.follow(.ended, moved: CGPoint(x: -320, y: 0), speed: .zero)
        XCTAssertTrue(others.moves.isEmpty && others.ends.isEmpty)
    }

    func testWhereAFingerCameDownAndHowFarItWent() {
        var path = FingerPath()
        XCTAssertTrue(path.comesDown(at: CGPoint(x: 350, y: 800)))
        path.goes(to: CGPoint(x: 345, y: 800))
        XCTAssertFalse(path.isDrag, "a tap")
        path.goes(to: CGPoint(x: 40, y: 500))
        XCTAssertTrue(path.isDrag)
        XCTAssertEqual(path.down, CGPoint(x: 350, y: 800), "on the tab bar, wherever it is now")
        path.isOver()
        XCTAssertEqual(path.moved, CGPoint(x: -310, y: -300), "still known when the end is told")
    }

    func testTwoFingersAreNeverADrag() {
        var path = FingerPath()
        XCTAssertTrue(path.comesDown(at: CGPoint(x: 100, y: 300)))
        XCTAssertFalse(path.comesDown(at: CGPoint(x: 300, y: 300)), "the first one is followed")
        path.goes(to: CGPoint(x: 20, y: 300))
        XCTAssertFalse(path.isDrag, "a pinch")
        path.isOver()
        XCTAssertTrue(path.comesDown(at: CGPoint(x: 100, y: 300)))
        path.goes(to: CGPoint(x: 20, y: 300))
        XCTAssertTrue(path.isDrag, "the next one starts afresh")
    }

    /// Heard late, the finger is over the page by now; it came down on the bar.
    func testALateSwipeFromTheBarChangesNothing() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let bar = SwipeZone.Marker(in: swiping)
        bar.frame = CGRect(x: 0, y: 700, width: 400, height: 100)
        window.addSubview(bar)
        XCTAssertFalse(swiping.begin(PanStart(way: CGPoint(x: -300, y: -100), touched: nil, point: CGPoint(x: 350, y: 750), window: window)))
        XCTAssertTrue(swiping.begin(PanStart(way: CGPoint(x: -300, y: -100), touched: nil, point: CGPoint(x: 350, y: 400), window: window)))
    }

    func testTheMessageStaysClearOfTheButtons() {
        XCTAssertEqual(FeedbackPlace.below(110).gap(safeTop: 59, safeBottom: 34), 59)
        XCTAssertEqual(FeedbackPlace.below(0).gap(safeTop: 59, safeBottom: 34), 6)
        XCTAssertEqual(FeedbackPlace.above(84).gap(safeTop: 59, safeBottom: 34), 60)
        XCTAssertEqual(FeedbackPlace.above(84).gap(safeTop: 59, safeBottom: 336), 8, "above the keyboard")
    }
}
