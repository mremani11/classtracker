import XCTest
import UIKit
@testable import ClassTracker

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
    }

    private func start(_ x: CGFloat, on view: UIView? = nil) -> PanStart {
        PanStart(way: CGPoint(x: x, y: 0), touched: view, point: .zero, window: nil)
    }

    private func swipe(_ x: CGFloat) {
        XCTAssertTrue(swiping.begin(start(x)))
        swiping.move(0)
        swiping.move(x)
        swiping.end(x, speed: 0, reduceMotion: false)
    }

    private func expectAtRest(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(swiping.tabShift, 0, file: file, line: line)
        XCTAssertEqual(swiping.crewShift, 0, file: file, line: line)
    }

    func testCancelledGoesBack() {
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(0)
        swiping.move(-300)
        XCTAssertEqual(swiping.crewShift, -0.75, accuracy: 0.001)
        swiping.end(-300, speed: nil, reduceMotion: false)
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
        XCTAssertEqual(swiping.crewShift, -0.25, accuracy: 0.001)
        swiping.end(-300, speed: 0, reduceMotion: false)
        expectAtRest()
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
        swiping.end(-300, speed: 0, reduceMotion: false)
        expectAtRest()
        XCTAssertEqual(swiping.boardCrewID, "a")
        XCTAssertEqual(router.tab, .me)
    }

    func testTheAppGoesAway() {
        router.select(.home)
        XCTAssertTrue(swiping.begin(start(-10)))
        swiping.move(-200)
        XCTAssertTrue(swiping.isMovingTabs)
        swiping.reset()
        expectAtRest()
        XCTAssertFalse(swiping.isMovingTabs)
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

    func testWhichTabsAreInTheWindow() {
        func inWindow() -> [TabRouter.Tab] { TabRouter.Tab.pages.filter(swiping.isInWindow) }
        router.select(.home)
        XCTAssertEqual(inWindow(), [.home])
        XCTAssertTrue(swiping.begin(start(-10)))
        XCTAssertEqual(inWindow(), [.home], "nothing moves yet")
        swiping.move(0)
        XCTAssertEqual(inWindow(), [.home, .board])
        // It lands. (The pages settle a moment later; without a screen that can be at once.)
        router.select(.board)
        XCTAssertTrue(swiping.isMovingTabs)
        XCTAssertEqual(inWindow(), [.home, .board], "not Me, on the other side of the Board")
        swiping.reset()
        XCTAssertEqual(inWindow(), [.board])

        // From the Board, only the tab that comes in.
        swiping.pickCrew("a")
        XCTAssertTrue(swiping.begin(start(10)))
        swiping.move(0)
        XCTAssertEqual(inWindow(), [.home, .board])
        swiping.reset()
        router.select(.home)
        XCTAssertTrue(swiping.begin(start(10)))
        swiping.move(0)
        XCTAssertEqual(inWindow(), [.home], "nothing before the first one")
        swiping.reset()
    }

    func testTheTabBehindStories() throws {
        func inWindow() -> [TabRouter.Tab] { TabRouter.Tab.pages.filter(swiping.isInWindow) }
        router.select(.home)
        router.openStories()
        let first = try XCTUnwrap(router.stories?.id)
        XCTAssertEqual(inWindow(), [.home], "while they slide in")
        swiping.storiesFill(first)
        XCTAssertEqual(inWindow(), [])
        XCTAssertTrue(swiping.isCovered)
        swiping.storiesMove()
        XCTAssertEqual(inWindow(), [.home], "dragged down")
        swiping.storiesFill(first)
        router.stories = nil
        XCTAssertEqual(inWindow(), [.home])
        // Closed at once: they say so after they're gone.
        swiping.storiesFill(first)
        XCTAssertEqual(inWindow(), [.home])
        router.openStories()
        XCTAssertEqual(inWindow(), [.home], "the next ones slide in over Home, not over nothing")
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
        swiping.end(-100, speed: 0, reduceMotion: false)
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

    func testTheMessageStaysClearOfTheButtons() {
        XCTAssertEqual(FeedbackPlace.below(110).gap(safeTop: 59, safeBottom: 34), 59)
        XCTAssertEqual(FeedbackPlace.below(0).gap(safeTop: 59, safeBottom: 34), 6)
        XCTAssertEqual(FeedbackPlace.above(84).gap(safeTop: 59, safeBottom: 34), 60)
        XCTAssertEqual(FeedbackPlace.above(84).gap(safeTop: 59, safeBottom: 336), 8, "above the keyboard")
    }
}
