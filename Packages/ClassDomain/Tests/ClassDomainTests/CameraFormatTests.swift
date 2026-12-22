import XCTest
@testable import ClassDomain

/// Which of a camera's formats to use when both cameras run at once.
final class CameraFormatTests: XCTestCase {
    private func f(_ w: Int, _ h: Int, binned: Bool = false, fps: Double = 30) -> CameraFormat {
        CameraFormat(width: w, height: h, isBinned: binned, maxFrameRate: fps)
    }

    func testPrefersFourByThreeAtTheWantedSize() {
        let all = [f(640, 480), f(1280, 720), f(1920, 1080), f(1920, 1440), f(4032, 3024)]
        XCTAssertEqual(CameraFormat.best(in: all, maxWidth: 1920), 3)
        XCTAssertEqual(CameraFormat.best(in: all, maxWidth: 1280), 0, "4:3 beats a wider 16:9")
    }

    func testCheaperOfTwoEqualSizes() {
        XCTAssertEqual(CameraFormat.best(in: [f(1920, 1440, fps: 60), f(1920, 1440, binned: true, fps: 60)], maxWidth: 1920), 1)
        XCTAssertEqual(CameraFormat.best(in: [f(1920, 1440, fps: 60), f(1920, 1440)], maxWidth: 1920), 1)
    }

    func testTakesWhatThereIs() {
        XCTAssertEqual(CameraFormat.best(in: [f(1280, 720), f(1920, 1080)], maxWidth: 1920), 1, "no 4:3")
        XCTAssertEqual(CameraFormat.best(in: [f(4032, 3024), f(2592, 1944)], maxWidth: 1920), 1, "all too big: the smallest")
        XCTAssertEqual(CameraFormat.best(in: [f(352, 288), f(1280, 720)], maxWidth: 1920), 1, "tiny ones only if nothing else")
        XCTAssertNil(CameraFormat.best(in: [], maxWidth: 1920))
    }

    func testASensorMountedUprightCountsTheSame() {
        XCTAssertEqual(f(1440, 1920), f(1920, 1440))
        XCTAssertEqual(CameraFormat.best(in: [f(1080, 1920), f(960, 1280)], maxWidth: 1280), 1)
    }
}
