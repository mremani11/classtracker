import UIKit

// Where the camera screen's pictures come from. The screen only talks to `CameraController`, and the
// controller only to a `CameraSource`: the phone's cameras (`CaptureSessionSource`) or, in tests, a
// stand-in, because the simulator has no camera. **`CameraSources.make` is the one place that
// decides**, so a test build swaps the source there and nowhere else.

enum CameraSources {
    static var make: () -> any CameraSource = { CaptureSessionSource() }
}

enum CameraSide: CaseIterable, Hashable {
    case back, front

    var other: CameraSide { self == .back ? .front : .back }
}

enum CameraPermission { case notDetermined, granted, denied }

/// What a source can do right now.
struct CameraSourceState {
    var isRunning = false
    /// Both cameras run and take their picture at the same moment. Otherwise one at a time.
    var takesBoth = false
    /// The cameras there are.
    var sides: Set<CameraSide> = []
    /// The live picture of each camera that is on.
    var previews: [CameraSide: CALayer] = [:]
    var hasFlash = false
    /// The camera can't be used at all; what to show.
    var failure: String?
    /// iOS took the camera away for now (another app, too hot); what to show. It comes back by itself.
    var paused: String?
}

/// Call everything on the main queue; the closures come back on the main queue too.
protocol CameraSource: AnyObject {
    var permission: CameraPermission { get }
    /// The system's question, once.
    func requestPermission(_ done: @escaping (Bool) -> Void)
    var onChange: ((CameraSourceState) -> Void)? { get set }
    /// Turns the camera(s) on; call it again to change `side`: which one, when only one can be on.
    func start(_ side: CameraSide)
    func stop()
    /// One picture from every camera that is on, upright, the front one mirrored like its preview. A
    /// camera that failed is missing. `flash` is for the back camera.
    func take(flash: Bool, _ done: @escaping ([CameraSide: UIImage]) -> Void)
    /// Focus on, and get the brightness right for, this point of that camera's live picture (in its layer).
    func focus(_ side: CameraSide, at point: CGPoint)
}

extension CameraSource {
    /// A stand-in has nothing to focus.
    func focus(_ side: CameraSide, at point: CGPoint) {}
}
