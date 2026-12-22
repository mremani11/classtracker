import AVFoundation
import UIKit
import ClassDomain

/// A camera's live picture that knows when it is on screen: only then can iOS tell how to turn it.
final class LivePreviewLayer: AVCaptureVideoPreviewLayer {
    /// Called by the view that shows it (`CameraPreview.HostView`) each time it is put on screen.
    var onShown: (() -> Void)?

    var isOnScreen: Bool {
        var next = superlayer
        while let layer = next {
            if layer.delegate is UIWindow { return true }
            next = layer.superlayer
        }
        return false
    }
}

/// Keeps one camera upright with the angles iOS gives for exactly that camera
/// (`AVCaptureDevice.RotationCoordinator`): how a sensor is built in differs per iPhone, so nothing is
/// assumed here. Set up as Apple describes in "Supporting device rotation in your camera app":
/// - The live picture's angle is set here. iOS works it out from where the layer is on the screen, so
///   a new coordinator is made each time the layer is shown.
/// - The photo's angle can differ (it follows how the phone is held); it goes to `onCaptureAngle`.
///
/// Main queue only; iOS reports changes there too.
final class CameraRotation {
    private let side: CameraSide
    private let device: AVCaptureDevice
    private let layer: LivePreviewLayer
    private let onCaptureAngle: (Double) -> Void
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var observations: [NSKeyValueObservation] = []

    init(side: CameraSide, device: AVCaptureDevice, layer: LivePreviewLayer, onCaptureAngle: @escaping (Double) -> Void) {
        self.side = side
        self.device = device
        self.layer = layer
        self.onCaptureAngle = onCaptureAngle
        layer.onShown = { [weak self] in self?.follow() }
        follow()
    }

    /// Before another camera gets the same layer.
    func stop() {
        observations.forEach { $0.invalidate() }
        observations = []
        coordinator = nil
        layer.onShown = nil
    }

    private func follow() {
        observations.forEach { $0.invalidate() }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        self.coordinator = coordinator
        // Both are read once first: observing only reports later changes.
        turnPreview(Double(coordinator.videoRotationAngleForHorizonLevelPreview))
        onCaptureAngle(Double(coordinator.videoRotationAngleForHorizonLevelCapture))
        observations = [
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coordinator, _ in
                self?.turnPreview(Double(coordinator.videoRotationAngleForHorizonLevelPreview))
            },
            coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
                self?.onCaptureAngle(Double(coordinator.videoRotationAngleForHorizonLevelCapture))
            }
        ]
    }

    private func turnPreview(_ reported: Double) {
        guard let connection = layer.connection,
              let wanted = CameraAngle.preview(reported: reported, isOnScreen: layer.isOnScreen) else { return }
        let before = Double(connection.videoRotationAngle)
        connection.turn(to: wanted)
        TrackingLog.write("camera.preview_angle", ["side": side.logName, "system": wanted, "before": before,
                                                   "now": Double(connection.videoRotationAngle)])
    }
}

extension AVCaptureConnection {
    /// Turns what flows through it, if it can and has to (`CameraAngle.change`).
    func turn(to wanted: Double?) {
        let angle = CameraAngle.change(to: wanted, from: Double(videoRotationAngle),
                                       isSupported: { isVideoRotationAngleSupported(CGFloat($0)) })
        if let angle { videoRotationAngle = CGFloat(angle) }
    }
}

extension CameraSide {
    var logName: String { self == .back ? "back" : "front" }
}
