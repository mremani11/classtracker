import AVFoundation
import SwiftUI
import UIKit

/// AVFoundation capture for the check-in camera. The capture session runs on its own serial queue;
/// published state changes on the main queue. No photo picker or library import exists anywhere.
final class CameraController: NSObject, ObservableObject {
    enum Permission { case notDetermined, granted, denied }

    @Published private(set) var permission: Permission
    @Published private(set) var isRunning = false
    @Published private(set) var failure: String?

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "camera.session")
    private var configured = false
    private var position: AVCaptureDevice.Position = .back
    private var completion: ((UIImage?) -> Void)?

    override init() {
        permission = Self.systemPermission()
        super.init()
    }

    static func systemPermission() -> Permission {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    /// Asks at first use (the system prompt shows NSCameraUsageDescription), then starts the session.
    func requestAccessAndStart() {
        #if DEBUG
        // End-to-end test mode: no capture session, no permission prompt (Debug/UITestHooks.swift).
        if UITestHooks.isActive {
            permission = .granted
            isRunning = true
            return
        }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permission = .granted
            start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    self.permission = granted ? .granted : .denied
                    TrackingLog.write("camera.permission", ["granted": granted])
                    if granted { self.start() }
                }
            }
        default:
            permission = .denied
        }
    }

    func start() {
        queue.async {
            if !self.configured { self.configure() }
            if self.configured, !self.session.isRunning { self.session.startRunning() }
            let running = self.session.isRunning
            DispatchQueue.main.async { self.isRunning = running }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    func flip() {
        queue.async {
            let next: AVCaptureDevice.Position = self.position == .back ? .front : .back
            guard let input = Self.input(for: next) else { return }
            self.session.beginConfiguration()
            for old in self.session.inputs { self.session.removeInput(old) }
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.position = next
            }
            self.session.commitConfiguration()
        }
    }

    /// Takes one photo; `done` runs on the main queue with the image (orientation applied by UIImage).
    func capture(_ done: @escaping (UIImage?) -> Void) {
        #if DEBUG
        if UITestHooks.isActive {
            DispatchQueue.main.async { done(UITestHooks.generatedPhoto()) }
            return
        }
        #endif
        queue.async {
            guard self.session.isRunning else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            if let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90   // the app is portrait-only
            }
            self.completion = done
            self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    // On `queue`.
    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard let input = Self.input(for: position), session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.failure = "This camera can't be used." }
            TrackingLog.write("camera.configure_failed")
            return
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        configured = true
    }

    private static func input(for position: AVCaptureDevice.Position) -> AVCaptureDeviceInput? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else { return nil }
        return try? AVCaptureDeviceInput(device: device)
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = error == nil ? photo.fileDataRepresentation().flatMap(UIImage.init(data:)) : nil
        if let error { TrackingLog.write("camera.capture_failed", ["err": "\(error)"]) }
        queue.async {
            let done = self.completion
            self.completion = nil
            DispatchQueue.main.async { done?(image) }
        }
    }
}

/// Live preview layer.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
