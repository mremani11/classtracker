import XCTest
import AVFoundation
import UIKit
@testable import ClassTracker

/// What can be tested of the real camera without one: a shot lets go of its pictures, and the live
/// picture knows when it is on screen.
@MainActor
final class ShotBatchTests: XCTestCase {
    private weak var batch: ShotBatch?
    private weak var delegate: ShotDelegate?
    private weak var picture: UIImage?
    private var answers: [[CameraSide: Bool]] = []

    /// A batch with delegates that point straight back at it (the worst case), of which only `self` weakly
    /// knows afterwards.
    private func shoot(_ use: (ShotBatch) -> Void) {
        autoreleasepool {
            let batch = ShotBatch(waitingFor: [.back, .front]) { [weak self] images in
                self?.answers.append(images.mapValues { _ in true })
            }
            for side in CameraSide.allCases {
                let delegate = ShotDelegate { batch.arrived($0, from: side) }
                batch.keep(delegate)
                self.delegate = delegate
            }
            self.batch = batch
            use(batch)
        }
    }

    private func newPicture() -> UIImage {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }
        picture = image
        return image
    }

    private func assertReleased(_ line: UInt = #line) {
        XCTAssertNil(batch, "the batch", line: line)
        XCTAssertNil(delegate, "a delegate", line: line)
        XCTAssertNil(picture, "a picture", line: line)
    }

    func testReleasedWhenEveryPictureIsIn() {
        shoot {
            $0.arrived(newPicture(), from: .back)
            XCTAssertFalse($0.isFinished)
            $0.arrived(newPicture(), from: .front)
            XCTAssertTrue($0.isFinished)
        }
        XCTAssertEqual(answers, [[.back: true, .front: true]])
        assertReleased()
    }

    func testReleasedWhenACameraFails() {
        shoot {
            $0.arrived(nil, from: .front)
            $0.arrived(newPicture(), from: .back)
        }
        XCTAssertEqual(answers, [[.back: true]])
        assertReleased()
    }

    func testReleasedAfterWaitingTooLong() {
        shoot {
            $0.arrived(newPicture(), from: .back)
            $0.finish()
            // Too late: not used, not kept, and nobody is told twice.
            $0.arrived(newPicture(), from: .front)
            $0.finish()
            $0.keep(NSObject())
        }
        XCTAssertEqual(answers, [[.back: true]])
        assertReleased()

        answers = []
        shoot { $0.finish() }
        XCTAssertEqual(answers, [[:]])
        assertReleased()
    }

    func testTheLivePictureKnowsWhenItIsOnScreen() {
        let layer = LivePreviewLayer(session: AVCaptureSession())
        var shown = 0
        layer.onShown = {
            XCTAssertTrue(layer.isOnScreen, "iOS can only tell the angle then")
            shown += 1
        }
        defer { layer.onShown = nil }
        let big = CameraPreview.HostView(), small = CameraPreview.HostView()
        big.show(layer)
        XCTAssertFalse(layer.isOnScreen)
        XCTAssertEqual(shown, 0)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.addSubview(big)
        XCTAssertEqual(shown, 1)
        big.show(layer)
        XCTAssertEqual(shown, 1, "nothing changed")

        window.addSubview(small)
        small.show(layer)   // flip: the other view takes it
        XCTAssertEqual(shown, 2)
        big.show(nil)
        XCTAssertTrue(layer.isOnScreen)
        small.removeFromSuperview()
        XCTAssertFalse(layer.isOnScreen)
    }
}
