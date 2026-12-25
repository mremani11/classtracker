import XCTest
import SwiftUI
import UIKit
@testable import ClassTracker

/// A tab that's taken out of the window and put back.
@MainActor
final class KeptPageTests: XCTestCase {
    @MainActor @Observable
    fileprivate final class Stage {
        var isOnScreen = true
        var textSize = DynamicTypeSize.large
    }

    /// What the page saw.
    @MainActor
    private final class Seen {
        var look: ColorScheme?
        var textSize: DynamicTypeSize?
        var drawn = 0
        var appeared = 0
        var opened = 0
    }

    private struct Page: View {
        var seen: Seen
        @Environment(\.colorScheme) private var look
        @Environment(\.dynamicTypeSize) private var textSize

        var body: some View {
            seen.drawn += 1
            seen.look = look
            seen.textSize = textSize
            return Text("Page")
                .onAppear { seen.appeared += 1 }
                .onOpening { seen.opened += 1 }
        }
    }

    private struct Tabs: View {
        var stage: Stage
        var seen: Seen

        var body: some View {
            // In a stack, as every tab is.
            KeptPage(isOnScreen: stage.isOnScreen) { NavigationStack { Page(seen: seen) } }.dynamicTypeSize(stage.textSize)
        }
    }

    private func moment() async throws { try await Task.sleep(for: .milliseconds(200)) }

    private func show(_ stage: Stage, _ seen: Seen) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: Tabs(stage: stage, seen: seen))
        window.isHidden = false
        return window
    }

    /// Before the first swipe to it: made, but not appeared.
    func testAWaitingPageIsBuiltAheadAndStartsNothing() async throws {
        let stage = Stage(), seen = Seen()
        stage.isOnScreen = false
        let window = show(stage, seen)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await moment()
        XCTAssertGreaterThan(seen.drawn, 0, "it's built")
        XCTAssertEqual(seen.appeared, 0, "nothing in it starts")
        XCTAssertEqual(seen.opened, 0)
        stage.isOnScreen = true
        try await moment()
        XCTAssertGreaterThan(seen.appeared, 0)
    }

    func testAWaitingPageComesBackAsItShouldLookNow() async throws {
        let stage = Stage(), seen = Seen()
        let window = show(stage, seen)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await moment()
        XCTAssertEqual(seen.look, .dark)
        XCTAssertEqual(seen.textSize, .large)
        XCTAssertEqual(seen.opened, 1)

        stage.isOnScreen = false
        try await moment()
        window.overrideUserInterfaceStyle = .light
        stage.textSize = .accessibility3
        try await moment()
        stage.isOnScreen = true
        try await moment()
        XCTAssertEqual(seen.look, .light)
        XCTAssertEqual(seen.textSize, .accessibility3)
        XCTAssertGreaterThan(seen.appeared, 1, "coming back is appearing")
        XCTAssertEqual(seen.opened, 1, "but not opening: a Crew's page doesn't select its Crew again")
    }
}
