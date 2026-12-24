import XCTest
import ClassDomain
@testable import ClassTracker

/// Which formats the two cameras use together, and how big a photo to ask for.
final class LiveFormatTests: XCTestCase {
    private func f(_ w: Int, _ h: Int, binned: Bool = false, fps: Double = 30, photo: Int = 12_192_768) -> LiveFormat {
        LiveFormat(format: CameraFormat(width: w, height: h, isBinned: binned, maxFrameRate: fps), photoPixels: photo)
    }

    func testSharpMeansNotBinned() {
        let all = [f(1920, 1440, binned: true, fps: 60), f(1920, 1440), f(1280, 960)]
        XCTAssertEqual(LiveFormat.best(in: all, maxWidth: 1920, isSharp: true), 1)
        XCTAssertEqual(LiveFormat.best(in: all, maxWidth: 1920, isSharp: false), 0, "the cheap one, when it has to be")
        XCTAssertNil(LiveFormat.best(in: [all[0], all[2]], maxWidth: 1920, isSharp: true), "not a smaller one instead")
        XCTAssertNil(LiveFormat.best(in: [], maxWidth: 1920, isSharp: false))
    }

    func testAmongEqualsTheBiggestPhotoThenTheCheapest() {
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, photo: 2_764_800), f(1920, 1440, fps: 60)], maxWidth: 1920, isSharp: true), 1)
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, fps: 60), f(1920, 1440)], maxWidth: 1920, isSharp: true), 1)
    }

    private func choose(_ cost: (Int) -> LiveSetup.Cost?) -> Int? {
        let chosen = LiveSetup.choose { setup in cost(LiveSetup.all.firstIndex(of: setup)!) }
        return chosen.flatMap { LiveSetup.all.firstIndex(of: $0) }
    }

    func testTheBestSetupThePhoneCanKeepUp() {
        XCTAssertEqual(choose { _ in .init(hardware: 0.9, pressure: 0.8) }, 0)
        XCTAssertEqual(choose { .init(hardware: $0 < 2 ? 1.2 : 0.9, pressure: 0.5) }, 2, "it wouldn't start")
        XCTAssertEqual(choose { .init(hardware: 0.9, pressure: $0 < 3 ? 1.1 : 1) }, 3, "it would get too hot")
        XCTAssertEqual(choose { $0 < 4 ? nil : .init(hardware: 1, pressure: 1) }, 4, "it has no such format")
    }

    func testHotIsBetterThanNotAtAll() {
        XCTAssertEqual(choose { .init(hardware: $0 < 1 ? 2 : 1, pressure: 1.5) }, 1)
        XCTAssertNil(choose { _ in .init(hardware: 1.1, pressure: 0.2) }, "then one camera at a time")
    }

    func testTheSmallerCameraGivesInFirst() {
        for (better, next) in zip(LiveSetup.all, LiveSetup.all.dropFirst()) {
            XCTAssertGreaterThanOrEqual(better.back.maxWidth, next.back.maxWidth)
            XCTAssertTrue(better.back.isSharp || !next.back.isSharp)
        }
    }

    func testPhotoSize() {
        let sizes = [2_764_800, 12_192_768, 48_771_072]
        XCTAssertEqual(PhotoSize.best(in: sizes, limit: PhotoSize.main), 1)
        XCTAssertEqual(PhotoSize.best(in: sizes, limit: PhotoSize.corner), 0)
        XCTAssertEqual(PhotoSize.best(in: [12_192_768], limit: PhotoSize.corner), 0, "all too big: the smallest")
        XCTAssertNil(PhotoSize.best(in: [], limit: PhotoSize.main))
    }
}
