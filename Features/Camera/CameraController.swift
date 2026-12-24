import SwiftUI
import UIKit

/// The big photo and the small one in its corner.
struct CapturedPhoto {
    var main: UIImage
    /// Nil when that camera failed, is missing, or the selfie was skipped: the photo counts without it.
    var selfie: UIImage?
}

/// The camera screen's state: which camera is the big picture, and whether the selfie is still to come.
/// Use it on the main queue. Pictures come from a `CameraSource`; no photo picker or library import
/// exists anywhere.
///
/// - **Both at once** where the phone can: one tap takes both.
/// - **One after the other** otherwise: the first tap takes the big photo, then the other camera
///   opens in the corner and the next tap takes the selfie. No countdown, and it can be skipped.
final class CameraController: ObservableObject {
    enum Shot {
        case taken(CapturedPhoto)
        /// The big photo is in; tap again for the selfie.
        case nowTheSelfie
        case failed
    }

    @Published private(set) var permission: CameraPermission
    @Published private(set) var state = CameraSourceState()
    /// The camera of the big picture.
    @Published private(set) var mainSide: CameraSide = .back
    /// One after the other: the big photo, while the selfie is still to come.
    @Published private(set) var firstShot: UIImage?
    @Published private(set) var isTaking = false
    @Published var flashOn = false

    private let source: any CameraSource
    /// Turned on and not off again (`state.isRunning` follows a moment later).
    private var isStarted = false

    init(source: any CameraSource = CameraSources.make()) {
        self.source = source
        permission = source.permission
        source.onChange = { [weak self] state in self?.state = state }
    }

    var isRunning: Bool { state.isRunning }
    var failure: String? { state.failure }

    /// The live big picture (nil once `firstShot` is taken).
    var mainPreview: CALayer? { firstShot == nil ? state.previews[mainSide] : nil }
    /// The live small picture: always with two cameras on, else only while it's the selfie's turn.
    var selfiePreview: CALayer? { state.takesBoth || firstShot != nil ? state.previews[mainSide.other] : nil }

    /// A picture is being taken, or the photo is in and the selfie is still to come. The end of the camera
    /// window must not stop the camera then: the photo was started in time.
    var isBusy: Bool { isTaking || firstShot != nil }
    var canTake: Bool { state.isRunning && !isTaking }
    var canFlip: Bool { firstShot == nil && !isTaking && state.sides.count > 1 }

    /// Asks at first use (the system prompt shows NSCameraUsageDescription), then starts.
    func requestAccessAndStart() {
        permission = source.permission
        switch permission {
        case .granted:
            start()
        case .notDetermined:
            source.requestPermission { [weak self] granted in
                guard let self else { return }
                self.permission = granted ? .granted : .denied
                TrackingLog.write("camera.permission", ["granted": granted])
                if granted { self.start() }
            }
        case .denied:
            break
        }
    }

    private func start() {
        isStarted = true
        source.start(liveSide)
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        state.isRunning = false   // at once, so it can be started again right away
        source.stop()
    }

    /// Call it every few seconds while the camera is on screen: turns it on again after it went off by
    /// itself. Also between the photo and the selfie, when it may not be stopped (`isBusy`).
    func keepRunning() {
        guard isStarted, !state.isRunning, !isTaking, state.failure == nil else { return }
        source.start(liveSide)
    }

    /// Back to an empty camera (a new photo, or a second try).
    func reset() {
        firstShot = nil
        isTaking = false
    }

    /// Swaps the big and the small picture.
    func flip() {
        guard canFlip else { return }
        mainSide = mainSide.other
        source.start(mainSide)
    }

    /// A tap on the big live picture. False when there is none to focus.
    func focus(at point: CGPoint) -> Bool {
        guard canTake, mainPreview != nil else { return false }
        source.focus(mainSide, at: point)
        return true
    }

    func take(_ done: @escaping (Shot) -> Void) {
        guard canTake else { return }
        isTaking = true
        source.take(flash: flashOn) { [weak self] pictures in
            // `isTaking` is off when the screen was reset meanwhile: this answer is from before.
            guard let self, self.isTaking else { return }
            self.isTaking = false
            let small = pictures[self.mainSide.other]
            if let first = self.firstShot {
                done(.taken(CapturedPhoto(main: first, selfie: small)))
            } else if let main = pictures[self.mainSide] {
                if self.state.takesBoth || self.state.sides.count < 2 {
                    done(.taken(CapturedPhoto(main: main, selfie: small)))
                } else {
                    self.firstShot = main
                    self.source.start(self.mainSide.other)
                    done(.nowTheSelfie)
                }
            } else {
                done(.failed)
            }
        }
    }

    /// One after the other: keeps the photo without a selfie.
    func skipSelfie() -> CapturedPhoto? {
        guard let firstShot, !isTaking else { return nil }
        return CapturedPhoto(main: firstShot, selfie: nil)
    }

    /// The camera to turn on when only one can be.
    private var liveSide: CameraSide { firstShot == nil ? mainSide : mainSide.other }
}
