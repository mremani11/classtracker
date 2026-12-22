import AVFoundation
import UIKit
import ClassDomain

/// The phone's cameras. Two sessions are prepared: one that runs both cameras (only on phones that
/// can, `AVCaptureMultiCamSession.isMultiCamSupported`) and a plain one that runs one at a time. The
/// plain one is used when the phone can't run both, when setting both up fails or costs more than the
/// hardware has, and when both stop with an error while running.
///
/// Sessions are configured, started and stopped on `queue`, never on the main queue. Everything marked
/// "queue" below is only touched there.
final class CaptureSessionSource: NSObject, CameraSource {
    var onChange: ((CameraSourceState) -> Void)?

    private let queue = DispatchQueue(label: "camera.session")

    // Made once, on the main queue, with their preview layers.
    private let both: AVCaptureMultiCamSession?
    private let bothLayers: [CameraSide: LivePreviewLayer]
    private let single = AVCaptureSession()
    private let singleLayer: LivePreviewLayer
    private var observers: [NSObjectProtocol] = []

    /// Main queue: what keeps each camera that is on upright.
    private var rotations: [CameraSide: CameraRotation] = [:]

    // Queue.
    private enum Mode { case undecided, both, single, unusable }
    private var mode = Mode.undecided
    private var side: CameraSide = .back
    /// Which camera the plain session has now.
    private var singleSide: CameraSide?
    private var wantsRunning = false
    private var outputs: [CameraSide: AVCapturePhotoOutput] = [:]
    /// How far to turn each camera's photo, as iOS last said (`CameraRotation`).
    private var captureAngles: [CameraSide: Double] = [:]
    private var state = CameraSourceState()
    private var batch: ShotBatch?

    override init() {
        let both = AVCaptureMultiCamSession.isMultiCamSupported ? AVCaptureMultiCamSession() : nil
        self.both = both
        var layers: [CameraSide: LivePreviewLayer] = [:]
        if let both {
            for side in CameraSide.allCases {
                let layer = LivePreviewLayer(sessionWithNoConnection: both)
                layer.videoGravity = .resizeAspectFill
                layers[side] = layer
            }
        }
        bothLayers = layers
        singleLayer = LivePreviewLayer(session: single)
        singleLayer.videoGravity = .resizeAspectFill
        super.init()
        observe(single)
        if let both { observe(both) }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: Permission

    var permission: CameraPermission {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async { done(granted) }
        }
    }

    // MARK: On and off

    func start(_ side: CameraSide) {
        queue.async {
            self.side = side
            self.wantsRunning = true
            if self.mode == .unusable {   // another try, maybe with the other camera
                self.mode = .single
                self.state.failure = nil
            }
            self.run()
        }
    }

    func stop() {
        queue.async {
            self.wantsRunning = false
            if let session = self.session, session.isRunning { session.stopRunning() }
            self.state.isRunning = false
            self.publish()
        }
    }

    /// Queue.
    private var session: AVCaptureSession? {
        switch mode {
        case .both: return both
        case .single: return single
        case .undecided, .unusable: return nil
        }
    }

    /// Queue. Sets up what is needed and turns it on.
    private func run() {
        guard wantsRunning else { return }
        if mode == .undecided {
            state.sides = Set(CameraSide.allCases.filter { Self.device($0) != nil })
            if configureBoth() { mode = .both } else { mode = .single }
        }
        if mode == .single, singleSide != side, !configureSingle(side) {
            mode = .unusable
            state.failure = "This camera can't be used."
            state.previews = [:]
            TrackingLog.write("camera.configure_failed", ["side": "\(side)"])
        }
        if let session {
            if !session.isRunning { session.startRunning() }
            state.isRunning = session.isRunning && !session.isInterrupted
            if state.isRunning { state.paused = nil }
        }
        publish()
    }

    /// Queue. Ready for photos: each camera that is on has its angle.
    private var knowsAngles: Bool { CameraAngle.areKnown(captureAngles, for: outputs.keys) }

    /// Queue. Not running, as far as the screen is concerned, until a photo would come out upright.
    private func publish() {
        var state = self.state
        state.isRunning = state.isRunning && knowsAngles
        DispatchQueue.main.async { self.onChange?(state) }
    }

    // MARK: Both cameras

    /// Widest formats to try, back and front, from good to cheap. The photo is kept at most 1600 pixels
    /// long and the selfie 400, so nothing is lost with the first pair.
    private static let sizes: [(back: Int, front: Int)] = [(1920, 1280), (1920, 640), (1280, 640), (640, 640)]

    /// Queue. False when this phone can't, after which the plain session is used.
    private func configureBoth() -> Bool {
        guard let both, let back = Self.device(.back), let front = Self.device(.front) else { return false }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: Array(Set([back.deviceType, front.deviceType])),
                                                     mediaType: .video, position: .unspecified)
        guard found.supportedMultiCamDeviceSets.contains(where: { $0.contains(back) && $0.contains(front) }),
              Self.use(maxWidth: Self.sizes[0].back, on: back), Self.use(maxWidth: Self.sizes[0].front, on: front) else {
            TrackingLog.write("camera.both", ["ok": false, "why": "unsupported"])
            return false
        }
        both.beginConfiguration()
        let connected = connect(back, .back, to: both) && connect(front, .front, to: both)
        both.commitConfiguration()
        guard connected else {
            dropBoth()
            TrackingLog.write("camera.both", ["ok": false, "why": "connections"])
            return false
        }
        // Over 1.0 the session won't start at all: go down in size until it fits.
        for size in Self.sizes.dropFirst() where both.hardwareCost > 1 {
            _ = Self.use(maxWidth: size.back, on: back)
            _ = Self.use(maxWidth: size.front, on: front)
        }
        let cost = both.hardwareCost
        // Over 1.0 the pressure cost means: works, but not for long.
        TrackingLog.write("camera.both", ["ok": cost <= 1, "hardwareCost": Double(cost),
                                          "systemPressureCost": Double(both.systemPressureCost),
                                          "back": Self.sizeName(back), "front": Self.sizeName(front)])
        guard cost <= 1 else {
            dropBoth()
            return false
        }
        state.takesBoth = true
        state.previews = bothLayers
        state.hasFlash = outputs[.back]?.supportedFlashModes.contains(.on) ?? false
        outputs.values.forEach(Self.useSensorOrientation)
        followRotation([.back: back, .front: front], layers: bothLayers)
        return true
    }

    /// Queue. One camera, its photo output and its preview, wired by hand: with two cameras the session
    /// can't guess what belongs together.
    private func connect(_ device: AVCaptureDevice, _ side: CameraSide, to session: AVCaptureMultiCamSession) -> Bool {
        guard let layer = bothLayers[side], let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInputWithNoConnections(input)
        // The cost counts the format's fastest rate unless it is capped here.
        input.videoMinFrameDurationOverride = Self.frameDuration
        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType,
                                     sourceDevicePosition: device.position).first else { return false }

        let output = AVCapturePhotoOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutputWithNoConnections(output)
        let toOutput = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(toOutput) else { return false }
        session.addConnection(toOutput)
        Self.mirror(toOutput, side)
        outputs[side] = output

        let toLayer = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        guard session.canAddConnection(toLayer) else { return false }
        session.addConnection(toLayer)
        Self.mirror(toLayer, side)
        return true
    }

    /// Queue. Takes the two-camera session apart, so its cameras are free for the plain one.
    private func dropBoth() {
        guard let both else { return }
        if both.isRunning { both.stopRunning() }
        both.beginConfiguration()
        for connection in both.connections { both.removeConnection(connection) }
        for output in both.outputs { both.removeOutput(output) }
        for input in both.inputs { both.removeInput(input) }
        both.commitConfiguration()
        outputs = [:]
        followRotation([:], layers: [:])
        state.takesBoth = false
        state.previews = [:]
        state.hasFlash = false
    }

    private static let frameRate = 30.0
    private static let frameDuration = CMTime(value: 1, timescale: 30)

    /// Picks the best format at most this wide that both-at-once allows (`CameraFormat.best`), at 30
    /// frames a second.
    private static func use(maxWidth: Int, on device: AVCaptureDevice) -> Bool {
        let usable = device.formats.filter { format in
            guard format.isMultiCamSupported else { return false }
            let type = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            guard type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                    || type == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return false }
            return format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= frameRate && $0.maxFrameRate >= frameRate }
        }
        let sizes = usable.map { format -> CameraFormat in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CameraFormat(width: Int(size.width), height: Int(size.height), isBinned: format.isVideoBinned,
                                maxFrameRate: format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? frameRate)
        }
        guard let index = CameraFormat.best(in: sizes, maxWidth: maxWidth) else { return false }
        do {
            try device.lockForConfiguration()
        } catch {
            return false
        }
        defer { device.unlockForConfiguration() }
        if device.activeFormat != usable[index] { device.activeFormat = usable[index] }
        device.activeVideoMinFrameDuration = frameDuration
        return true
    }

    // MARK: One camera

    /// Queue. Puts one camera in the plain session (instead of the other).
    private func configureSingle(_ side: CameraSide) -> Bool {
        singleSide = nil
        single.beginConfiguration()
        for input in single.inputs { single.removeInput(input) }
        if single.canSetSessionPreset(.photo) { single.sessionPreset = .photo }
        guard let device = Self.device(side), let input = try? AVCaptureDeviceInput(device: device),
              single.canAddInput(input) else {
            single.commitConfiguration()
            return false
        }
        single.addInput(input)
        let output = single.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first ?? AVCapturePhotoOutput()
        if !single.outputs.contains(output) {
            guard single.canAddOutput(output) else {
                single.commitConfiguration()
                return false
            }
            single.addOutput(output)
        }
        single.commitConfiguration()
        if let connection = output.connection(with: .video) { Self.mirror(connection, side) }
        if let connection = singleLayer.connection { Self.mirror(connection, side) }
        Self.useSensorOrientation(output)
        followRotation([side: device], layers: [side: singleLayer])
        TrackingLog.write("camera.single", ["side": side.logName, "size": Self.sizeName(device)])
        singleSide = side
        outputs = [side: output]
        state.takesBoth = false
        state.previews = [side: singleLayer]
        state.hasFlash = side == .back && output.supportedFlashModes.contains(.on)
        return true
    }

    // MARK: Devices

    private static func device(_ side: CameraSide) -> AVCaptureDevice? {
        switch side {
        case .back:
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        case .front:
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .front)
        }
    }

    private static func sizeName(_ device: AVCaptureDevice) -> String {
        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return "\(device.deviceType.rawValue) \(size.width)x\(size.height)"
    }

    /// Queue. Lets iOS say how to turn these cameras (and no others) from now on. This gets to the main
    /// queue before the state that puts their live pictures on screen.
    private func followRotation(_ devices: [CameraSide: AVCaptureDevice], layers: [CameraSide: LivePreviewLayer]) {
        captureAngles = [:]
        DispatchQueue.main.async {
            // The old ones first: the plain session's cameras share a layer.
            self.rotations.values.forEach { $0.stop() }
            self.rotations = [:]
            for (side, device) in devices {
                guard let layer = layers[side] else { continue }
                self.rotations[side] = CameraRotation(side: side, device: device, layer: layer) { [weak self] angle in
                    guard let self else { return }
                    self.queue.async {
                        let knew = self.knowsAngles
                        self.captureAngles[side] = angle
                        if !knew, self.knowsAngles { self.publish() }   // ready now
                    }
                }
            }
        }
    }

    /// Queue. The front sensor of the iPhone 17 and Air is built in upright. By default iOS then turns
    /// photos back to how older iPhones deliver them, for apps with a fixed angle. The angles used here
    /// are for the sensor as it is, so that has to be off (Apple, "Build a great camera experience for
    /// iPhone Duo": "after adopting the rotation coordinator, disable ... compensation").
    private static func useSensorOrientation(_ output: AVCapturePhotoOutput) {
        guard #available(iOS 26.0, *), output.isCameraSensorOrientationCompensationSupported,
              output.isCameraSensorOrientationCompensationEnabled else { return }
        output.isCameraSensorOrientationCompensationEnabled = false
    }

    /// The front camera is mirrored, in the photo as in the preview: what you saw is what you get.
    private static func mirror(_ connection: AVCaptureConnection, _ side: CameraSide) {
        guard connection.isVideoMirroringSupported else { return }
        if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
        let mirrored = side == .front
        if connection.isVideoMirrored != mirrored { connection.isVideoMirrored = mirrored }
    }

    // MARK: Taking pictures

    /// Longest wait for a picture. Then what has arrived is used, so the screen never hangs.
    private static let patience: TimeInterval = 8

    func take(flash: Bool, _ done: @escaping ([CameraSide: UIImage]) -> Void) {
        take(flash: flash, waited: false, done)
    }

    private func take(flash: Bool, waited: Bool, _ done: @escaping ([CameraSide: UIImage]) -> Void) {
        queue.async {
            guard waited || self.knowsAngles else {
                // A tap that was already on its way when the camera was switched. `followRotation` has just
                // put finding the angle on the main queue, and that puts it on this one: go behind both.
                DispatchQueue.main.async { self.take(flash: flash, waited: true, done) }
                return
            }
            guard let session = self.session, session.isRunning, self.batch == nil else {
                DispatchQueue.main.async { done([:]) }
                return
            }
            // An output without a live connection throws an exception instead of failing.
            let ready = self.outputs.filter { $0.value.connection(with: .video)?.isActive == true }
            guard !ready.isEmpty else {
                TrackingLog.write("camera.capture_failed", ["err": "no active connection"])
                DispatchQueue.main.async { done([:]) }
                return
            }
            let batch = ShotBatch(waitingFor: Set(ready.keys)) { images in
                DispatchQueue.main.async { done(images) }
            }
            self.batch = batch
            for side in CameraSide.allCases {
                guard let output = ready[side] else { continue }
                self.turn(output, side)
                let settings = AVCapturePhotoSettings()
                if output.supportedFlashModes.contains(.on), output.supportedFlashModes.contains(.off) {
                    settings.flashMode = flash && side == .back ? .on : .off
                }
                let delegate = ShotDelegate { [weak self, weak batch] image in
                    guard let self, let batch else { return }
                    self.queue.async { self.arrived(image, side, in: batch) }
                }
                batch.keep(delegate)   // the output doesn't
                output.capturePhoto(with: settings, delegate: delegate)
            }
            self.queue.asyncAfter(deadline: .now() + Self.patience) { [weak self, weak batch] in
                guard let self, let batch, !batch.isFinished else { return }
                TrackingLog.write("camera.capture_failed", ["err": "timed out"])
                batch.finish()
                self.forget(batch)
            }
        }
    }

    /// Queue. Turns the photo that is about to be taken.
    private func turn(_ output: AVCapturePhotoOutput, _ side: CameraSide) {
        guard let connection = output.connection(with: .video) else { return }
        Self.useSensorOrientation(output)
        connection.turn(to: captureAngles[side])
        TrackingLog.write("camera.shot", ["mode": mode == .both ? "both" : "single", "side": side.logName,
                                          "systemAngle": captureAngles[side] ?? -1,   // -1: iOS hasn't said
                                          "angle": Double(connection.videoRotationAngle),
                                          "mirrored": connection.isVideoMirrored])
    }

    /// Queue.
    private func arrived(_ image: UIImage?, _ side: CameraSide, in batch: ShotBatch) {
        if let image {
            // Upright and held upright: taller than wide.
            TrackingLog.write("camera.picture", ["side": side.logName, "width": Double(image.size.width),
                                                 "height": Double(image.size.height),
                                                 "orientation": image.imageOrientation.rawValue])
        }
        batch.arrived(image, from: side)
        forget(batch)
    }

    /// Queue. Ready for the next tap once the batch is finished.
    private func forget(_ batch: ShotBatch) {
        if batch.isFinished, self.batch === batch { self.batch = nil }
    }

    // MARK: Interruptions

    private func observe(_ session: AVCaptureSession) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session,
                                            queue: nil) { [weak self, weak session] note in
            let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            guard let self, let session else { return }
            self.queue.async { self.interrupted(session, raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))) }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session,
                                            queue: nil) { [weak self, weak session] _ in
            guard let self, let session else { return }
            self.queue.async {
                guard session === self.session else { return }
                self.state.paused = nil
                self.run()
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session,
                                            queue: nil) { [weak self, weak session] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            guard let self, let session else { return }
            self.queue.async { self.failed(session, error) }
        })
    }

    /// Queue.
    private func interrupted(_ session: AVCaptureSession, _ reason: AVCaptureSession.InterruptionReason?) {
        guard session === self.session else { return }
        TrackingLog.write("camera.interrupted", ["reason": reason?.rawValue ?? -1])
        state.isRunning = false
        switch reason {
        case .videoDeviceNotAvailableDueToSystemPressure:
            state.paused = "Your phone is too hot for the camera. Give it a moment to cool down."
        case .videoDeviceInUseByAnotherClient:
            state.paused = "Something else is using the camera. It comes back when that's done."
        case .videoDeviceNotAvailableInBackground:
            state.paused = nil
        default:
            state.paused = "The camera is paused for a moment."
        }
        publish()
    }

    /// Queue. The session stopped with an error. After a reset by iOS it is simply started again; two
    /// cameras that can't go on are replaced by one at a time.
    private func failed(_ session: AVCaptureSession, _ error: AVError?) {
        guard session === self.session else { return }
        TrackingLog.write("camera.runtime_error", ["err": error?.code.rawValue ?? 0, "both": mode == .both])
        state.isRunning = false
        if mode == .both, error?.code != .mediaServicesWereReset {
            dropBoth()
            mode = .single
            singleSide = nil
            run()
        } else if error?.code == .mediaServicesWereReset {
            run()
        } else {
            publish()
        }
    }
}
