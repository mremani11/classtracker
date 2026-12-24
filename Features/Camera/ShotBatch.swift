import AVFoundation
import UIKit

/// The pictures of one tap on the shutter: one per camera that is on. Not thread-safe: the source only
/// touches it on its session queue.
///
/// It keeps the capture delegates alive (the photo output doesn't) and their closures may point back at
/// it, so when it finishes, on any path, it lets go of everything: pictures, delegates and `done`.
final class ShotBatch {
    private(set) var waitingFor: Set<CameraSide>
    private var images: [CameraSide: UIImage] = [:]
    private var delegates: [AnyObject] = []
    private var done: (([CameraSide: UIImage]) -> Void)?

    /// `done` runs once, with the pictures that came in.
    init(waitingFor: Set<CameraSide>, done: @escaping ([CameraSide: UIImage]) -> Void) {
        self.waitingFor = waitingFor
        self.done = done
    }

    var isFinished: Bool { done == nil }

    func keep(_ delegate: AnyObject) {
        if !isFinished { delegates.append(delegate) }
    }

    /// One camera answered; nil: it failed. The last one finishes the batch.
    func arrived(_ image: UIImage?, from side: CameraSide) {
        guard !isFinished else { return }
        images[side] = image
        waitingFor.remove(side)
        if waitingFor.isEmpty { finish() }
    }

    /// With whatever has arrived. Only the first call does something.
    func finish() {
        guard let done else { return }
        self.done = nil
        let images = self.images
        self.images = [:]
        delegates = []
        done(images)
    }
}

/// One camera's picture. `didFinishCaptureFor` always comes last, also after an error.
final class ShotDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let done: (UIImage?) -> Void
    private var image: UIImage?

    init(done: @escaping (UIImage?) -> Void) { self.done = done }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        // Brought down to the size it's kept at right here: two full photos take a lot of memory.
        if error == nil { image = photo.fileDataRepresentation().flatMap(PhotoProcessing.keepable) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let error { TrackingLog.write("camera.capture_failed", ["err": "\(error)"]) }
        done(image)
    }
}
