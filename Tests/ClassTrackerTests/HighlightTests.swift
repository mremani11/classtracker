import XCTest
import SwiftUI
@testable import ClassTracker

/// The highlights that glide from one choice to the next.
@MainActor
final class HighlightTests: XCTestCase {
    func testAHighlightBetweenTwoNames() {
        let spots = ["a": CGRect(x: 0, y: 0, width: 40, height: 44), "b": CGRect(x: 100, y: 0, width: 80, height: 44)]
        let still = Picked(id: "a")
        XCTAssertEqual(still.frame(spots), spots["a"])
        XCTAssertEqual([still.share("a"), still.share("b")], [1, 0])
        let half = Picked(id: "a", next: "b", part: 0.5)
        XCTAssertEqual(half.frame(spots), CGRect(x: 50, y: 0, width: 60, height: 44))
        XCTAssertEqual([half.share("a"), half.share("b"), half.share("c")], [0.5, 0.5, 0])
        // Arrived is the same as picked: nothing jumps when it settles.
        let there = Picked(id: "a", next: "b", part: 1)
        XCTAssertEqual(there.frame(spots), Picked(id: "b").frame(spots))
        XCTAssertEqual([there.share("a"), there.share("b")], [0, 1])
        XCTAssertNil(Picked(id: nil).frame(spots), "nothing picked yet")
        XCTAssertNil(Picked(id: "gone").frame(spots))
    }

    func testTheIconsLightUpAsTheHighlightPasses() {
        XCTAssertEqual((0..<4).map { FloatingTabBar.share(of: $0, at: 1) }, [0, 1, 0, 0])
        XCTAssertEqual((0..<4).map { FloatingTabBar.share(of: $0, at: 1.25) }, [0, 0.75, 0.25, 0])
    }
}
