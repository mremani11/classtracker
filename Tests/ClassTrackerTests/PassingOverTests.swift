import XCTest
import SwiftUI
@testable import ClassTracker

/// What glides and what changes in place: the highlights, and the Board from one Crew to another.
@MainActor
final class PassingOverTests: XCTestCase {
    private func crew(_ id: String) -> CrewLook {
        CrewLook(id: id, name: id, snapshot: nil, sessions: [], board: [], standing: nil, photos: [], unseen: 0)
    }

    // MARK: Highlights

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

    // MARK: From Crew to Crew

    func testWhoHasIt() throws {
        let alone = CrewPair(from: crew("a"))
        XCTAssertEqual(alone.having { _ in true }?.side, .both)
        XCTAssertNil(alone.having { _ in false })
        let pair = CrewPair(from: crew("a"), to: crew("b"))
        XCTAssertEqual(pair.having { _ in true }?.side, .both)
        let old = try XCTUnwrap(pair.having { $0.id == "a" }), new = try XCTUnwrap(pair.having { $0.id == "b" })
        XCTAssertEqual(old.side, .leaving)
        XCTAssertEqual(old.pair.from.id, "a")
        XCTAssertEqual(new.side, .coming)
        XCTAssertEqual(new.pair.from.id, "b", "the same view once it's the only one")
        XCTAssertNil(new.pair.to)
        XCTAssertNil(pair.having { _ in false })
    }

    func testOneGoesAsTheOtherComes() {
        XCTAssertEqual([CrewSide.leaving, .coming, .both].map { $0.share(0.25) }, [0.75, 0.25, 1])
        XCTAssertEqual([CrewSide.leaving, .coming].map { $0.share(1.1) }, [0, 1], "a spring goes a little too far")
        for style in [PassingStyle.words, .picture, .plain] {
            // At both ends it looks as if there was only one Crew.
            XCTAssertEqual(style.opacity(1, side: .coming), 1)
            XCTAssertEqual(style.opacity(0, side: .coming), 0)
            XCTAssertEqual(style.lift(1, side: .coming), 0)
            XCTAssertEqual(style.lift(1, side: .leaving), 0)
        }
        for part in stride(from: CGFloat(0), through: 1, by: 0.1) {
            let both = min(PassingStyle.words.opacity(1 - part, side: .leaving), PassingStyle.words.opacity(part, side: .coming))
            XCTAssertEqual(both, 0, accuracy: 0.001, "never two texts through each other")
        }
        XCTAssertEqual(PassingStyle.picture.opacity(0.2, side: .leaving), 1, "the new face appears on the old one")
        XCTAssertLessThan(PassingStyle.words.lift(0.5, side: .leaving), 0)
        XCTAssertGreaterThan(PassingStyle.words.lift(0.5, side: .coming), 0)
    }

    func testRoomForBoth() {
        let small = CGSize(width: 100, height: 20), big = CGSize(width: 200, height: 60)
        XCTAssertEqual(BlendLayout.blend([(size: small, share: 1)]), small)
        XCTAssertEqual(BlendLayout.blend([(size: small, share: 0.75), (size: big, share: 0.25)]), CGSize(width: 125, height: 30))
        XCTAssertEqual(BlendLayout.blend([(size: small, share: 0), (size: big, share: 1)]), big)
        XCTAssertEqual(BlendLayout.blend([(size: big, share: 0.5)]), CGSize(width: 200, height: 30), "a sixth row that goes: lower, not narrower")
        XCTAssertEqual(BlendLayout.blend([(size: big, share: 0)]).height, 0)
        XCTAssertEqual(BlendLayout.blend([]), .zero)
    }
}
