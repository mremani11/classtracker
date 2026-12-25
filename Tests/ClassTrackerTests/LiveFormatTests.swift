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
        XCTAssertEqual(LiveFormat.best(in: [all[2], all[0]], maxWidth: 1920, isSharp: true), 1, "not a smaller one instead")
        XCTAssertNil(LiveFormat.best(in: [], maxWidth: 1920, isSharp: false))
    }

    func testABigPhotoBeatsASharpLivePicture() {
        let small = 2_764_800
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, photo: small), f(1920, 1440, binned: true)], maxWidth: 1920, isSharp: true), 1)
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, binned: true, photo: small), f(1920, 1440)], maxWidth: 1920, isSharp: false), 1)
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, photo: 11_000_000), f(1920, 1440, binned: true)], maxWidth: 1920, isSharp: true), 0,
                       "about as big: the sharp one")
    }

    func testAmongEqualsTheBiggestPhotoThenTheCheapest() {
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, photo: 11_000_000), f(1920, 1440, fps: 60)], maxWidth: 1920, isSharp: true), 1)
        XCTAssertEqual(LiveFormat.best(in: [f(1920, 1440, fps: 60), f(1920, 1440)], maxWidth: 1920, isSharp: true), 1)
    }

    private func choose(_ cost: (Int) -> LiveSetup.Cost?) -> Int? {
        let chosen = LiveSetup.choose { setup in cost(LiveSetup.all.firstIndex(of: setup)!) }
        return chosen.flatMap { LiveSetup.all.firstIndex(of: $0) }
    }

    func testTheBestSetupThePhoneCanKeepUp() {
        XCTAssertEqual(choose { _ in .init(hardware: 0.9, pressure: 0.8) }, 0)
        XCTAssertEqual(choose { .init(hardware: $0 < 2 ? 1.2 : 0.9, pressure: 0.5) }, 2, "the first two wouldn't start")
        XCTAssertEqual(choose { .init(hardware: 0.9, pressure: $0 < 3 ? 1.1 : 1) }, 3, "the first three get too hot")
        XCTAssertEqual(choose { $0 < 3 ? nil : .init(hardware: 1, pressure: 1) }, 3, "no such formats")
    }

    /// Before this there was one setup to begin with, 1920 and 1280, and only the hardware could lower it.
    func testHeatAloneNeverGivesLessThanBefore() {
        for cool in 4..<LiveSetup.all.count {
            XCTAssertEqual(choose { .init(hardware: 0.9, pressure: $0 < cool ? 1.5 : 0.5) }, 0, "only setup \(cool) stays cool")
        }
        XCTAssertEqual(choose { .init(hardware: $0 < 3 ? 1.1 : 1, pressure: $0 < 5 ? 1.5 : 0.5) }, 3)
        // All good ones too hot: the one that asks the least, never a lesser one.
        let falling: [Float] = [1.9, 1.7, 1.3, 1.1, 0.9, 0.8, 0.5, 0.3], uneven: [Float] = [1.9, 1.2, 1.4, 1.2, 0.9, 0.8, 0.5, 0.3]
        XCTAssertEqual(choose { .init(hardware: 0.9, pressure: falling[$0]) }, 3)
        XCTAssertEqual(choose { .init(hardware: 0.9, pressure: uneven[$0]) }, 1, "the better one of two equals")
        XCTAssertEqual(choose { .init(hardware: $0 == 3 ? 1.1 : 0.9, pressure: falling[$0]) }, 2, "the coolest doesn't start")
        XCTAssertEqual(LiveSetup.all.map(\.isGoodEnough), [true, true, true, true, false, false, false, false])
    }

    func testOnlyAPhoneThatCantStartTheGoodOnesGetsLess() {
        XCTAssertEqual(choose { .init(hardware: $0 < 4 ? 1.1 : 1, pressure: 1.5) }, 4, "the best that starts, hot or not")
        XCTAssertEqual(choose { .init(hardware: $0 < 7 ? 1.1 : 1, pressure: 0.5) }, 7)
        XCTAssertNil(choose { _ in .init(hardware: 1.1, pressure: 0.2) }, "then one camera at a time")
    }

    func testPhotoSize() {
        let sizes = [2_764_800, 12_192_768, 48_771_072]
        XCTAssertEqual(PhotoSize.best(in: sizes, limit: PhotoSize.main), 1)
        XCTAssertEqual(PhotoSize.best(in: sizes, limit: PhotoSize.corner), 0)
        XCTAssertEqual(PhotoSize.best(in: [12_192_768], limit: PhotoSize.corner), 0, "all too big: the smallest")
        XCTAssertNil(PhotoSize.best(in: [], limit: PhotoSize.main))
    }
}
