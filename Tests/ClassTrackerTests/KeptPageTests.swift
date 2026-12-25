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
        var appeared = 0
        var opened = 0
    }

    private struct Page: View {
        var seen: Seen
        @Environment(\.colorScheme) private var look
        @Environment(\.dynamicTypeSize) private var textSize

        var body: some View {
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
            KeptPage(isOnScreen: stage.isOnScreen) { Page(seen: seen) }.dynamicTypeSize(stage.textSize)
        }
    }

    private func moment() async throws { try await Task.sleep(for: .milliseconds(200)) }

    func testAWaitingPageComesBackAsItShouldLookNow() async throws {
        let stage = Stage(), seen = Seen()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: Tabs(stage: stage, seen: seen))
        window.isHidden = false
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
