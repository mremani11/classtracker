import XCTest
import UIKit
@testable import ClassTracker

/// The camera screen's logic with a stand-in for the cameras (the simulator has none): both at once, one
/// after the other, flipping, skipping, failing.
@MainActor
final class CameraControllerTests: XCTestCase {
    private final class FakeSource: CameraSource {
        var permission: CameraPermission = .granted
        var onChange: ((CameraSourceState) -> Void)?
        var started: [CameraSide] = []
        var stops = 0
        var flashes: [Bool] = []
        var focused: [CameraSide] = []
        var answer: [CameraSide: UIImage] = [:]
        /// Holds the answer back until `reply()`.
        var waits = false
        /// Doesn't say that it stopped (the phone's cameras say so a moment later).
        var silent = false
        private var pending: (() -> Void)?
        private var state = CameraSourceState()

        init(both: Bool, sides: Set<CameraSide> = [.back, .front]) {
            state.takesBoth = both
            state.sides = sides
        }

        func requestPermission(_ done: @escaping (Bool) -> Void) { done(permission == .granted) }

        func start(_ side: CameraSide) {
            started.append(side)
            state.isRunning = true
            state.previews = state.takesBoth ? [.back: CALayer(), .front: CALayer()] : [side: CALayer()]
            onChange?(state)
        }

        /// It went off by itself.
        func drop(failure: String? = nil) {
            state.isRunning = false
            state.failure = failure
            onChange?(state)
        }

        func stop() {
            stops += 1
            guard !silent else { return }
            state.isRunning = false
            onChange?(state)
        }

        func take(flash: Bool, _ done: @escaping ([CameraSide: UIImage]) -> Void) {
            flashes.append(flash)
            let on: Set<CameraSide> = state.takesBoth ? state.sides : [started.last ?? .back]
            let pictures = answer.filter { on.contains($0.key) }
            if waits { pending = { done(pictures) } } else { done(pictures) }
        }

        func focus(_ side: CameraSide, at point: CGPoint) { focused.append(side) }

        func reply() {
            pending?()
            pending = nil
        }
    }

    private let back = UIImage()
    private let front = UIImage()

    private func make(both: Bool, sides: Set<CameraSide> = [.back, .front]) -> (CameraController, FakeSource) {
        let source = FakeSource(both: both, sides: sides)
        source.answer = [.back: back, .front: front]
        let camera = CameraController(source: source)
        camera.requestAccessAndStart()
        return (camera, source)
    }

    /// What a tap on the shutter gave: "photo" / "photo+selfie" / "selfie next" / "failed" / nil (nothing yet).
    private func shoot(_ camera: CameraController, _ check: ((CapturedPhoto) -> Void)? = nil) -> String? {
        var out: String?
        camera.take { shot in
            switch shot {
            case .taken(let photo):
                out = photo.selfie == nil ? "photo" : "photo+selfie"
                check?(photo)
            case .nowTheSelfie: out = "selfie next"
            case .failed: out = "failed"
            }
        }
        return out
    }

    func testBothAtOnceIsOneTap() {
        let (camera, source) = make(both: true)
        XCTAssertNotNil(camera.mainPreview)
        XCTAssertNotNil(camera.selfiePreview, "the live selfie is in the corner")
        camera.flashOn = true
        XCTAssertEqual(shoot(camera) {
            XCTAssertTrue($0.main === self.back)
            XCTAssertTrue($0.selfie === self.front)
        }, "photo+selfie")
        XCTAssertEqual(source.flashes, [true])
        XCTAssertNil(camera.firstShot)
    }

    func testFlipSwapsBigAndSmall() {
        let (camera, _) = make(both: true)
        camera.flip()
        XCTAssertEqual(camera.mainSide, .front)
        XCTAssertNotNil(camera.selfiePreview)
        XCTAssertEqual(shoot(camera) {
            XCTAssertTrue($0.main === self.front)
            XCTAssertTrue($0.selfie === self.back)
        }, "photo+selfie")
    }

    func testATapFocusesTheBigPicture() {
        let (camera, source) = make(both: true)
        XCTAssertTrue(camera.focus(at: .zero))
        camera.flip()
        XCTAssertTrue(camera.focus(at: .zero))
        XCTAssertEqual(source.focused, [.back, .front])
        let (single, other) = make(both: false)
        XCTAssertEqual(shoot(single), "selfie next")
        XCTAssertFalse(single.focus(at: .zero), "the big picture is a photo now")
        XCTAssertEqual(other.focused, [])
    }

    func testOneAfterTheOther() {
        let (camera, source) = make(both: false)
        XCTAssertNotNil(camera.mainPreview)
        XCTAssertNil(camera.selfiePreview, "nothing to show in the corner yet")
        XCTAssertEqual(shoot(camera), "selfie next")
        XCTAssertTrue(camera.firstShot === back)
        XCTAssertEqual(source.started, [.back, .front], "the front camera opens by itself")
        XCTAssertNil(camera.mainPreview)
        XCTAssertNotNil(camera.selfiePreview)
        XCTAssertFalse(camera.canFlip)
        XCTAssertEqual(shoot(camera) {
            XCTAssertTrue($0.main === self.back)
            XCTAssertTrue($0.selfie === self.front)
        }, "photo+selfie")

        camera.reset()
        camera.requestAccessAndStart()
        XCTAssertNil(camera.firstShot)
        XCTAssertEqual(source.started.last, .back, "a second try starts over")
    }

    func testOneAfterTheOtherStartingWithTheFront() {
        let (camera, source) = make(both: false)
        camera.flip()
        XCTAssertEqual(source.started, [.back, .front])
        XCTAssertEqual(shoot(camera), "selfie next")
        XCTAssertTrue(camera.firstShot === front)
        XCTAssertEqual(source.started.last, .back)
    }

    func testTheSelfieCanBeSkippedAndIsNeverRequired() {
        let (camera, source) = make(both: false)
        XCTAssertNil(camera.skipSelfie(), "nothing taken yet")
        XCTAssertEqual(shoot(camera), "selfie next")
        let photo = camera.skipSelfie()
        XCTAssertTrue(photo?.main === back)
        XCTAssertNil(photo?.selfie)
        source.answer = [.back: back]
        XCTAssertEqual(shoot(camera), "photo", "the front camera failed: the photo counts without it")

        let (dual, broken) = make(both: true)
        broken.answer = [.back: back]
        XCTAssertEqual(shoot(dual), "photo")
        broken.answer = [.front: front]
        XCTAssertEqual(shoot(dual), "failed", "a selfie alone is not a class photo")
    }

    func testAPhoneWithOneCamera() {
        let (camera, _) = make(both: false, sides: [.back])
        XCTAssertFalse(camera.canFlip)
        XCTAssertEqual(shoot(camera), "photo")
    }

    func testOneTapAtATimeAndLateAnswersAreDropped() {
        let (camera, source) = make(both: true)
        source.waits = true
        XCTAssertNil(shoot(camera))
        XCTAssertFalse(camera.canTake)
        XCTAssertFalse(camera.canFlip)
        XCTAssertNil(shoot(camera))
        XCTAssertEqual(source.flashes.count, 1, "the second tap did nothing")
        camera.reset()
        source.reply()
        XCTAssertNil(camera.firstShot)
        XCTAssertTrue(camera.canTake)
    }

    /// The camera window can end during a shot; the camera isn't stopped then (`CameraCheckInView`).
    func testBusyFromTheTapUntilThePicturesAreIn() {
        let (camera, source) = make(both: true)
        source.waits = true
        XCTAssertFalse(camera.isBusy)
        XCTAssertNil(shoot(camera))
        XCTAssertTrue(camera.isBusy, "the pictures are still coming")
        source.reply()
        XCTAssertFalse(camera.isBusy)

        let (single, _) = make(both: false)
        XCTAssertEqual(shoot(single), "selfie next")
        XCTAssertTrue(single.isBusy, "the selfie is still to come")
        single.reset()
        XCTAssertFalse(single.isBusy)
    }

    func testTheSelfieCameraComesBackByItself() {
        let (camera, source) = make(both: false)
        XCTAssertEqual(shoot(camera), "selfie next")
        camera.keepRunning()
        XCTAssertEqual(source.started, [.back, .front], "it is on")
        source.drop()
        XCTAssertFalse(camera.canTake)
        camera.keepRunning()
        XCTAssertEqual(source.started, [.back, .front, .front], "the front one again, not the back")
        XCTAssertTrue(camera.canTake)
        XCTAssertNotNil(camera.firstShot)
        XCTAssertEqual(source.stops, 0)

        source.drop(failure: "broken")
        camera.keepRunning()
        XCTAssertEqual(source.started.count, 3, "it can't be used")
        source.drop()
        camera.stop()
        camera.keepRunning()
        XCTAssertEqual(source.started.count, 3, "I turned it off")
    }

    /// The photo couldn't be saved while the selfie camera was on: "Take a new photo".
    func testStartingOverFromTheSelfieTurnsTheBackCameraOn() {
        let (camera, source) = make(both: false)
        XCTAssertEqual(shoot(camera), "selfie next")
        source.silent = true
        camera.stop()
        camera.reset()
        XCTAssertEqual(source.stops, 1)
        XCTAssertFalse(camera.isRunning, "known at once, so the screen starts it again")
        camera.requestAccessAndStart()
        XCTAssertEqual(source.started, [.back, .front, .back])
        XCTAssertNotNil(camera.mainPreview)
    }

    func testPermissionDeniedNeverStarts() {
        let source = FakeSource(both: true)
        source.permission = .denied
        let camera = CameraController(source: source)
        camera.requestAccessAndStart()
        XCTAssertEqual(camera.permission, .denied)
        XCTAssertEqual(source.started, [])
        XCTAssertFalse(camera.canTake)
    }

    func testTheRealCameraOnASimulatorSaysSoInsteadOfCrashing() async throws {
        // It waits for the answers themselves: a busy simulator has taken over 20 seconds for the first. The
        // limit only ends a camera that never answers at all.
        let limit: TimeInterval = 300
        let source = CaptureSessionSource()
        var last: CameraSourceState?
        let failed = expectation(description: "says that there's no camera")
        failed.assertForOverFulfill = false
        source.onChange = {
            last = $0
            if $0.failure != nil { failed.fulfill() }
        }
        source.start(.back)
        await fulfillment(of: [failed], timeout: limit)
        XCTAssertNotNil(last?.failure)
        XCTAssertEqual(last?.isRunning, false)
        var pictures: [CameraSide: UIImage]?
        let answered = expectation(description: "answers without a picture")
        source.take(flash: true) {
            pictures = $0
            answered.fulfill()
        }
        await fulfillment(of: [answered], timeout: limit)
        XCTAssertEqual(pictures?.count, 0)
        source.stop()
    }

    // MARK: Which photo is the class's after a retake

    private func record(_ id: String, posted: Bool) -> PhotoRecord {
        PhotoRecord(id: id, occurrenceID: "o", classID: "c", className: "Bio", takenAt: .distantPast, archiveBytes: 1,
                    shareBytes: 1, sharedPhotoID: posted ? "p\(id)" : nil)
    }

    func testAPostedRetakeBecomesTheClassPhoto() {
        XCTAssertFalse(ClassPhotoChoice.needsChoosing("1", among: [record("1", posted: true)]))
        XCTAssertTrue(ClassPhotoChoice.needsChoosing("2", among: [record("1", posted: false), record("2", posted: true)]))
        XCTAssertFalse(ClassPhotoChoice.needsChoosing("2", among: [record("1", posted: true), record("2", posted: true)]),
                       "the first one is already with a Crew")
        XCTAssertFalse(ClassPhotoChoice.needsChoosing("x", among: [record("1", posted: false)]))
    }
}
