import XCTest
import SwiftUI
import UIKit
@testable import ClassTracker

/// The clock on the app's own window, as iOS resolved it: white over the photo on Home and the Board, also
/// in light mode, dark on Me.
@MainActor
final class ClockStyleTests: XCTestCase {
    private var scene: UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }

    private func clockIsWhite() -> Bool { scene?.statusBarManager?.statusBarStyle == .lightContent }

    private func until(_ condition: () -> Bool, _ message: String, line: UInt = #line) async throws {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    func testTheClockFollowsWhatIsBehindIt() async throws {
        let window = try XCTUnwrap(scene?.windows.first { $0.rootViewController is ClockHostingController<AppRoot> }, "the app's own window")
        DataFlags.useFakeData = true
        AppDataModel.shared.reload()
        // Or a new badge opens over the tabs after a moment (stage 8).
        let badges = AppDataModel.shared.stats?.badges.map(\.id) ?? []
        UserDefaults.standard.set(badges, forKey: BadgeCenter.key(fake: true))
        UserDefaults.standard.set(true, forKey: SetupView.doneKey)
        window.overrideUserInterfaceStyle = .light
        window.makeKeyAndVisible()
        defer {
            window.overrideUserInterfaceStyle = .unspecified
            TabRouter.shared.select(.home)
            for key in [SetupView.doneKey, DataFlags.useFakeDataKey, BadgeCenter.key(fake: true)] { UserDefaults.standard.removeObject(forKey: key) }
        }
        TabRouter.shared.select(.home)
        try await until(clockIsWhite, "white on Home's photo in light mode")
        TabRouter.shared.select(.me)
        try await until({ !self.clockIsWhite() }, "dark on Me")
        TabRouter.shared.select(.board)
        try await until(clockIsWhite, "white on the Board")
        // Scrolled down, the page is cream behind the clock.
        try await Task.sleep(for: .milliseconds(300))
        let page = try XCTUnwrap(Self.page(at: CGPoint(x: window.bounds.midX, y: window.bounds.midY), in: window))
        let start = page.contentOffset
        page.setContentOffset(CGPoint(x: 0, y: start.y + 300), animated: false)
        try await until({ !self.clockIsWhite() }, "dark once the photo is scrolled away")
        page.setContentOffset(start, animated: false)
        try await until(clockIsWhite, "white again")
    }

    func testThePhaseReachesTheScreens() async throws {
        let window = try XCTUnwrap(scene?.windows.first { $0.rootViewController is ClockHostingController<AppRoot> })
        let root = try XCTUnwrap(window.rootViewController as? ClockHostingController<AppRoot>)
        try await until({ root.rootView.phase.value == .active }, "active while the app is in front")
    }

    /// The page that's really on screen; the other tabs' pages may still be in the window.
    private static func page(at point: CGPoint, in window: UIWindow) -> UIScrollView? {
        var view = window.hitTest(point, with: nil)
        while let v = view, !(v is UIScrollView) { view = v.superview }
        return view as? UIScrollView
    }
}
