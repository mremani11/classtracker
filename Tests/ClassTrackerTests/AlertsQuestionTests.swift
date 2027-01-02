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
    private var timesPutAside = 0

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
        BadgeCenter.shared.shelf = BadgeCenter.liveShelf
    }

    /// Like UIKit when something else is just coming up: the first screen it's asked to show never comes.
    private final class RefusesOnce: UIHostingController<AnyView> {
        var refused = 0

        override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
            guard refused > 0 else {
                refused += 1
                return
            }
            super.present(viewControllerToPresent, animated: flag, completion: completion)
        }
    }

    private var page: AnyView {
        AnyView(Color.clear.asksAboutAlerts(question).tendanceTheme().environment(\.scenePhase, .active))
    }

    private func show(_ root: UIViewController) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
    }

    private var isOnScreen: Bool { question.turn.state == .up && window?.rootViewController?.presentedViewController != nil }

    /// As long as it takes: how fast the simulator is proves nothing.
    private func until(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<1500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what, line: line)
    }

    func testOneThatNeverAppearedComesLater() async throws {
        await question.photoSent()
        let root = RefusesOnce(rootView: page)
        try show(root)
        try await until("it's asked for, in vain") { root.refused == 1 }
        try await until("it comes after all") { self.isOnScreen }
    }

    /// The camera is asked for just as the question comes, before the screen has redrawn.
    func testOnePutAsideBeforeTheScreenRedrawsStillComes() async throws {
        await question.photoSent()
        putAsideOnceUp()
        try show(UIHostingController(rootView: page))
        try await until("it's put aside") { self.timesPutAside == 1 }
        try await until("it comes back") { self.isOnScreen }
        XCTAssertEqual(timesPutAside, 1)
    }

    /// In the same turn of the run loop, so after the look that brings it up and before anything is drawn. A `Task`
    /// comes too late.
    private func putAsideOnceUp() {
        let question: AlertsQuestion = self.question
        withObservationTracking {
            _ = question.turn
        } onChange: {
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    if question.turn.state == .up {
                        question.standAside()
                        self.timesPutAside += 1
                    } else {   // a look while something was open
                        self.putAsideOnceUp()
                    }
                }
            }
        }
    }
}
