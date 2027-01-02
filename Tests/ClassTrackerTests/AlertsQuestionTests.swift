import XCTest
import SwiftUI
import UIKit
import ClassDomain
@testable import ClassTracker

/// The question about alerts on a real screen, when something goes wrong as it comes up. When it comes at all:
/// `AlertsTurnTests` and `JoinFlowModelTests`.
@MainActor
final class AlertsQuestionTests: XCTestCase {
    private let suite = "ct-alerts-\(UUID().uuidString)"
    private var question: AlertsQuestion!
    private var window: UIWindow?

    override func setUp() async throws {
        BadgeCenter.shared.shelf = { [] }   // none comes up behind it
        PhotoRouter.shared.cameraRequest = nil
        TabRouter.shared.stories = nil
        await ScreenCloser.closeAll()
        question = AlertsQuestion(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), canAsk: { true })
    }

    override func tearDown() async throws {
        question.standAside()
        await ScreenCloser.closeAll()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        question = nil
        UserDefaults().removePersistentDomain(forName: suite)
        BadgeCenter.shared.cameBack()   // an answer counted as this opening's full screen
        BadgeCenter.shared.shelf = BadgeCenter.liveShelf
    }

    /// The app's outermost screen. It counts what it's asked to show, and can refuse like UIKit does while something
    /// else is coming up: it returns, and nothing happens.
    private final class Root: UIHostingController<AnyView> {
        var refuses = 0
        private(set) var asked = 0

        override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
            asked += 1
            guard refuses == 0 else {
                refuses -= 1
                return
            }
            super.present(viewControllerToPresent, animated: flag, completion: completion)
        }
    }

    private var page: AnyView {
        AnyView(Color.clear.asksAboutAlerts(question).tendanceTheme().environment(\.scenePhase, .active))
    }

    private func show(refusing times: Int = 0) throws -> Root {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), root = Root(rootView: page)
        root.refuses = times
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
        return root
    }

    private var open: UIViewController? { window?.rootViewController?.presentedViewController }
    private var isOnScreen: Bool { question.turn.state == .up && question.turn.isSeen && open?.viewIfLoaded?.window != nil }
    private var isAsked: Bool { UserDefaults(suiteName: suite)?.bool(forKey: AlertsQuestion.askedKey) ?? false }

    private var whatIs: String {
        let root = window?.rootViewController as? Root
        return "state \(question.turn.state), seen \(question.turn.isSeen), asked to show \(root?.asked ?? -1) times, "
            + "open \(open.map { String(describing: type(of: $0)) } ?? "nothing"), screen \(ScreenTurn.current)"
    }

    /// As long as it takes: how fast the simulator is proves nothing.
    private func until(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<1500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "\(what): \(whatIs)", line: line)
    }

    /// Asked to show it and refused, more than once.
    func testOneThatNeverAppearedComesLater() async throws {
        await question.photoSent()
        let root = try show(refusing: 2)
        try await until("it's asked for, in vain") { root.asked == 2 }
        XCTAssertFalse(question.turn.isSeen)
        try await until("it comes after all") { self.isOnScreen }
        XCTAssertEqual(root.asked, 3)
    }

    /// The real thing: another screen opens in the same moment, before the question is drawn.
    func testAnotherScreenInTheSameMomentGoesFirst() async throws {
        await question.photoSent()
        let other = UIViewController()
        onceUp { self.window?.rootViewController?.present(other, animated: false) }
        let root = try show()
        try await until("the other one opens") { root.presentedViewController === other && other.viewIfLoaded?.window != nil }
        try await Task.sleep(for: .seconds(1.5))   // it looks a few times
        XCTAssertTrue(root.presentedViewController === other, whatIs)
        XCTAssertFalse(question.turn.isSeen)
        other.dismiss(animated: false)
        try await until("it comes after") { self.isOnScreen && self.open !== other }
    }

    /// The camera is asked for just as the question comes, before the screen has redrawn.
    func testOnePutAsideBeforeTheScreenRedrawsStillComes() async throws {
        await question.photoSent()
        var timesPutAside = 0
        onceUp {
            self.question.standAside()
            timesPutAside += 1
        }
        _ = try show()
        try await until("it's put aside") { timesPutAside == 1 }
        try await until("it comes back") { self.isOnScreen }
        XCTAssertEqual(timesPutAside, 1)
    }

    /// iOS threw the window away while I hadn't answered, and in the new one something else is open first.
    func testOneThatWentWithItsWindowComesInTheNext() async throws {
        await question.photoSent()
        _ = try show()
        try await until("it comes") { self.isOnScreen }
        window?.isHidden = true
        window?.rootViewController = nil
        let root = try show(), other = UIViewController()
        root.present(other, animated: false)
        try await until("it waits again") { self.question.turn.state == .waiting }
        XCTAssertFalse(isAsked, "not an answer")
        XCTAssertTrue(root.presentedViewController === other, whatIs)
        other.dismiss(animated: false)
        try await until("it comes") { self.isOnScreen && self.open !== other }
    }

    /// While I read it, it's one and the same sheet, also when the pages under it are made again. My answer
    /// closes it and is remembered.
    func testItStaysUntilItIsAnswered() async throws {
        await question.photoSent()
        let root = try show()
        try await until("it comes") { self.isOnScreen }
        let sheet = open
        root.rootView = AnyView(page.id("again"))
        try await Task.sleep(for: .seconds(2))   // it would look a few times
        XCTAssertTrue(isOnScreen && open === sheet, whatIs)
        XCTAssertEqual(root.asked, 1)
        XCTAssertFalse(isAsked)
        question.answered()
        try await until("it closes") { self.open == nil }
        XCTAssertEqual(question.turn.state, .idle)
        XCTAssertTrue(isAsked)
    }

    /// Swiped away is "Not now". Closed by the camera isn't, and it comes again.
    func testSwipedAwayIsAnAnswerAndMakingWayIsNot() async throws {
        await question.photoSent()
        _ = try show()
        try await until("it comes") { self.isOnScreen }
        let first = open
        question.standAside()
        try await until("it makes way") { self.open !== first }
        XCTAssertFalse(isAsked)
        try await until("it comes again") { self.isOnScreen && self.open !== first }
        await ScreenCloser.closeAll()   // nobody put it aside, as with a swipe
        try await until("that's an answer") { self.question.turn.state == .idle }
        XCTAssertTrue(isAsked)
    }

    /// Does this as soon as the question is up: in the same turn of the run loop, so after the look that brings it up
    /// and before anything is drawn. A `Task` comes too late.
    private func onceUp(_ act: @escaping @MainActor () -> Void) {
        let question: AlertsQuestion = self.question
        withObservationTracking {
            _ = question.turn
        } onChange: {
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    if question.turn.state == .up { act() } else { self.onceUp(act) }
                }
            }
        }
    }
}
