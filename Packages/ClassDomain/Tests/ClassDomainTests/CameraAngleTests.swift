import XCTest
@testable import ClassDomain

/// Which angle a camera's connection gets: always the phone's own answer, never a fixed one.
final class CameraAngleTests: XCTestCase {
    private let any: (Double) -> Bool = { [0, 90, 180, 270].contains($0) }

    func testAnUprightFrontSensorIsNotTurned() {
        // iPhone 17: 0 in portrait. A connection that starts at 90 must be put back.
        XCTAssertEqual(CameraAngle.change(to: 0, from: 90, isSupported: any), 0)
        XCTAssertEqual(CameraAngle.change(to: 90, from: 0, isSupported: any), 90, "earlier iPhones")
        XCTAssertNil(CameraAngle.change(to: 90, from: 90, isSupported: any), "nothing to do")
    }

    func testAnAngleTheConnectionCantDoIsLeftOut() {
        // Setting it would throw an exception.
        XCTAssertNil(CameraAngle.change(to: 45, from: 90, isSupported: any))
        XCTAssertNil(CameraAngle.change(to: 180, from: 90, isSupported: { $0 != 180 }))
        XCTAssertNil(CameraAngle.change(to: nil, from: 90, isSupported: any), "not known yet")
    }

    func testTheCameraIsReadyOnceEveryAngleIsKnown() {
        XCTAssertTrue(CameraAngle.areKnown(["back": 90], for: ["back"]))
        XCTAssertTrue(CameraAngle.areKnown(["back": 90, "front": 0], for: ["back", "front"]))
        XCTAssertFalse(CameraAngle.areKnown([:], for: ["front"]), "just switched")
        XCTAssertFalse(CameraAngle.areKnown(["back": 90], for: ["front"]), "the other camera's says nothing")
        XCTAssertFalse(CameraAngle.areKnown(["back": 90], for: ["back", "front"]), "both take a picture")
    }

    func testAPreviewThatIsNotOnScreenHasNoAngle() {
        // The system answers 0 then, which would lay the picture on its side.
        XCTAssertNil(CameraAngle.preview(reported: 0, isOnScreen: false))
        XCTAssertEqual(CameraAngle.preview(reported: 0, isOnScreen: true), 0)
        XCTAssertEqual(CameraAngle.preview(reported: 90, isOnScreen: true), 90)
    }
}
