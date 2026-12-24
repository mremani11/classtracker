// Camera check-in: public API for other screens
// ---------------------------------------------
//
//   CheckInButton(occurrenceID: occ.id) { photo in ... }
//       A button plus a one-line caption showing the gate state ("No class right now", ...).
//       Enabled whenever `CheckInGate` is open for that class (the class window, location or not:
//       a photo alone counts the class); tapping opens `CameraCheckInView`
//       full screen. The closure (optional)
//       runs after a photo is saved, with its `PhotoRecord`.
//
//   CameraCheckInView(occurrenceID: occ.id, onSaved: { photo in ... })
//       The camera screen itself, if you present it yourself (fullScreenCover). It re-checks the gate
//       every few seconds and again at the shutter, and asks for camera permission at first use. One tap
//       takes the photo and a selfie (`CameraController`: both at once, or one after the other). Both
//       are compressed and saved to `PhotoStore.shared` at once (`ClassPhotoSave`; one after the other:
//       the photo at the first tap, the selfie added later), so the class counts from then on. Then
//       `PhotoPostView`: caption, which Crews, "Post photo" (through `SocialModel`).
//       "Back" there takes another photo; the first stays in the private archive. A photo that wasn't
//       posted can still be, from Me (`PostLater`); closing the camera says so.
//
//   CheckInStatus.current(occurrenceID:) -> CheckInGate.Result      live gate (open / refused + reason);
//                                                                   no id: the class still to snap
//   PhotoStore.shared.photos(forOccurrence:) / hasPhoto(occurrenceID:)   photos taken in a session
//   SelfieInset (Features/Theme), PhotoSelfie (Features/Social)     showing a photo's selfie
//
// Occurrence ids are `ClassOccurrence.id` (the same key as `VisitRecord.occurrenceID`).

import SwiftUI
import UIKit

struct CameraCheckInView: View {
    let occurrenceID: String
    var onSaved: ((PhotoRecord) -> Void)? = nil

    init(occurrenceID: String, onSaved: ((PhotoRecord) -> Void)? = nil) {
        self.occurrenceID = occurrenceID
        self.onSaved = onSaved
    }

    private enum Phase {
        case live
        case saving(CapturedPhoto)
        case post(ClassPhotoSave.Saved)
        case failed(Problem)
    }

    private enum Problem: Equatable {
        case noPicture
        case save(ClassPhotoSave.Failure)
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @State private var phase: Phase = .live
    @State private var requestedFix = Date.distantPast
    /// The class and the moment of the big photo (the selfie may come a little later).
    @State private var shot: (occurrence: ClassOccurrence, takenAt: Date)?
    /// The photo being saved. It keeps the pictures when that fails.
    @State private var save: ClassPhotoSave?
    /// A Crew got a photo while this was open.
    @State private var hasPosted = false
    /// Where I just tapped to focus.
    @State private var focused: FocusSpot?

    private struct FocusSpot {
        let id = UUID()
        var point: CGPoint
    }

    private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        content
            // Nothing is drawn behind the clock in the design, and the photo runs to the top edge.
            .statusBarHidden(true)
            .onAppear {
                refreshGate()
                TrackingLog.write("camera.open", ["occurrence": occurrenceID,
                                                  "gate": gate.refusal?.rawValue ?? "open",
                                                  "location": gate.location?.rawValue ?? "-"])
            }
            .onDisappear {
                camera.stop()
                if !hasPosted { PostLater.cameraClosed(occurrenceID: occurrenceID) }
            }
            .onReceive(tick) { _ in
                guard case .live = phase else { return }
                // Not during a shot: the class may end in between. The camera itself must stay on.
                if camera.isBusy { camera.keepRunning() } else { refreshGate() }
            }
            .onChange(of: camera.failure) { _, failure in
                // The other camera didn't open for the selfie: keep the photo without one.
                if failure != nil, let photo = camera.skipSelfie() { finish(photo) }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .saving(let photo):
            cameraScreen(className: shot?.occurrence.meeting.className ?? "", note: .saving) {
                Image(uiImage: photo.main).resizable().scaledToFill()
            } selfie: {
                if let selfie = photo.selfie { SelfieInset(selfie) }
            } hint: {
                EmptyView()
            } controls: {
                ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 82)
            }
            .accessibilityElement(children: .combine)
        case .post(let saved):
            PhotoPostView(record: saved.record, photo: saved.photo, selfie: saved.selfie, retake: retake,
                          onPosted: { hasPosted = true }, close: { dismiss() })
                .id(saved.record.id)
        case .failed(let problem):
            failedScreen(problem)
        case .live:
            if let refusal = gate.refusal {
                CameraMessage(title: refusal.message, detail: refusal.detail, close: { dismiss() }) {
                    Button("Close") { dismiss() }.buttonStyle(PrimaryButtonStyle())
                }
            } else if camera.permission == .denied {
                CameraMessage(title: "Camera access is off",
                              detail: "Class photos only come from the camera in the app. Turn on Camera for Tendance in the iPhone’s Settings.",
                              close: { dismiss() }) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: url).buttonStyle(PrimaryButtonStyle())
                    }
                }
            } else if let failure = camera.failure {
                CameraMessage(title: "Camera unavailable", detail: failure, close: { dismiss() }) {
                    Button("Close") { dismiss() }.buttonStyle(PrimaryButtonStyle())
                }
            } else {
                liveScreen
            }
        }
    }

    @ViewBuilder
    private func failedScreen(_ problem: Problem) -> some View {
        switch problem {
        case .noPicture:
            CameraMessage(title: "Couldn't take the photo", detail: "The camera didn't return a photo.",
                          close: { dismiss() }) {
                Button("Try again", action: retake).buttonStyle(PrimaryButtonStyle())
            }
        case .save(.tooBig):
            CameraMessage(title: "Couldn't save the photo", detail: "It couldn't be made small enough to keep. Take a new one.",
                          close: { dismiss() }) {
                Button("Take a new photo", action: retake).buttonStyle(PrimaryButtonStyle())
            }
        case .save(.photo):
            CameraMessage(title: "Couldn't save the photo",
                          detail: "There may be no space left on this iPhone. Make some room and try again: your photo is kept as long as this screen is open.",
                          close: { dismiss() }) {
                Button("Try again", action: trySavingAgain).buttonStyle(PrimaryButtonStyle())
            }
        case .save(.selfie):
            CameraMessage(title: "Couldn't save the selfie",
                          detail: "Your photo is saved and counts. There may be no space left on this iPhone for the selfie.",
                          close: { dismiss() }) {
                VStack(spacing: 8) {
                    Button("Try again", action: trySavingAgain).buttonStyle(PrimaryButtonStyle())
                    Button {
                        save?.complete(selfie: nil)
                        trySavingAgain()
                    } label: {
                        Text("Go on without the selfie")
                            .font(.figtree(.body, .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    // MARK: Taking it (docs/design/screens/05-camera.jpg)

    private var liveScreen: some View {
        cameraScreen(className: (shot?.occurrence ?? gate.occurrence)?.meeting.className ?? "",
                     note: camera.firstShot == nil ? .counts : .selfieNext) {
            ZStack {
                if let first = camera.firstShot {
                    Image(uiImage: first).resizable().scaledToFill()
                } else {
                    CameraPreview(layer: camera.mainPreview)
                        .contentShape(Rectangle())
                        .onTapGesture { point in
                            if camera.focus(at: point) { focused = FocusSpot(point: point) }
                        }
                    if let focused { FocusRing().position(focused.point).id(focused.id) }
                }
                if let paused = camera.state.paused {
                    Color.black.opacity(0.6)
                    Text(paused).font(.figtree(.body)).multilineTextAlignment(.center).padding(.horizontal, 48)
                }
            }
            .onChange(of: camera.mainSide) { _, _ in focused = nil }
            .task(id: focused?.id) {
                guard focused != nil, (try? await Task.sleep(for: .seconds(1.2))) != nil else { return }
                focused = nil
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(camera.state.paused ?? (camera.firstShot == nil ? "Camera view" : "Your photo"))
        } selfie: {
            if let preview = camera.selfiePreview {
                SelfieInset { CameraPreview(layer: preview) }
                    .accessibilityElement()
                    .accessibilityLabel(camera.mainSide == .back ? "Selfie view" : "Small view of the room")
            }
        } hint: {
            locationHint
        } controls: {
            HStack(spacing: 0) {
                if camera.firstShot == nil { flashButton } else { skipButton }
                Spacer(minLength: 0)
                shutter
                Spacer(minLength: 0)
                flipButton
            }
        }
    }

    /// Location's opinion only matters to people who turned it on (Settings → Location), and only for a
    /// class with a place (`gate.location` is nil for the others).
    @ViewBuilder
    private var locationHint: some View {
        if LocationSetting.isOn, let location = gate.location, !location.isConfirmed, camera.firstShot == nil {
            Label(location.message, systemImage: location == .staleLocation ? "location.circle" : "location.slash")
                .font(.figtree(.footnote))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
        }
    }

    private var shutter: some View {
        Button(action: shoot) {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4)
                Circle().fill(.white).padding(9)
            }
            .frame(width: 82, height: 82)
            .opacity(camera.canTake ? 1 : 0.4)
            .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .disabled(!camera.canTake)
        .accessibilityLabel(camera.firstShot == nil ? "Take photo" : "Take selfie")
        .accessibilityIdentifier("camera.shutter")
    }

    private var flashButton: some View {
        roundButton(camera.flashOn ? "bolt.fill" : "bolt", isOn: camera.flashOn) { camera.flashOn.toggle() }
            .opacity(camera.state.hasFlash ? 1 : 0.4)
            .disabled(!camera.state.hasFlash || camera.isTaking)
            .accessibilityLabel(camera.flashOn ? "Flash on" : "Flash off")
    }

    private var flipButton: some View {
        roundButton("arrow.triangle.2.circlepath", isOn: false) { camera.flip() }
            .opacity(camera.canFlip ? 1 : 0.4)
            .disabled(!camera.canFlip)
            .accessibilityLabel("Flip camera")
    }

    private func roundButton(_ icon: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isOn ? Theme.background : Theme.ink)
                .frame(width: 52, height: 52)
                .background(isOn ? Theme.ink : Theme.bar, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
    }

    /// Only with one camera at a time: the photo is in, the selfie isn't.
    private var skipButton: some View {
        Button {
            if let photo = camera.skipSelfie() { finish(photo) }
        } label: {
            Text("Skip")
                .font(.figtree(.subheadline, .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 52, height: 52)
                .background(Theme.bar, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .disabled(camera.isTaking)
        .accessibilityLabel("Skip the selfie")
    }

    /// The photo area with the buttons under it. Dark in light mode too: only the step after the shot
    /// follows the phone's setting (docs/design/README.md, Colour).
    private func cameraScreen<Photo: View, Selfie: View, Hint: View, Controls: View>(
        className: String, note: CameraNote,
        @ViewBuilder photo: () -> Photo, @ViewBuilder selfie: () -> Selfie,
        @ViewBuilder hint: () -> Hint, @ViewBuilder controls: () -> Controls
    ) -> some View {
        let photoView = photo(), selfieView = selfie(), hintView = hint(), controlsView = controls()
        return GeometryReader { geo in
            VStack(spacing: 0) {
                CameraFrame(className: className, note: note, topInset: max(48, geo.safeAreaInsets.top),
                            leading: .close { dismiss() }) {
                    photoView
                } selfie: {
                    selfieView
                } bottom: {
                    hintView
                }
                .frame(maxHeight: .infinity)
                controlsView
                    .padding(.horizontal, 44)
                    .padding(.vertical, 44)
            }
            .ignoresSafeArea()
        }
        .background(Theme.background.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    // MARK: Actions

    private func refreshGate() {
        let wasOpen = gate.isOpen
        gate = CheckInStatus.current(occurrenceID: occurrenceID)
        if LocationSetting.isOn, gate.location == .staleLocation, Date().timeIntervalSince(requestedFix) > 15 {
            // Inside, but the last reading is old: ask for one (arrives through the engine), so
            // location can confirm you're there.
            requestedFix = Date()
            TrackingEngine.shared.requestOneLocation()
        }
        if gate.isOpen, !wasOpen || !camera.isRunning, camera.permission != .denied, camera.failure == nil {
            camera.requestAccessAndStart()
        } else if !gate.isOpen, camera.isRunning {
            camera.stop()
        }
    }

    private func shoot() {
        if camera.firstShot == nil {
            // Re-check at the shutter: the class may have ended.
            refreshGate()
            guard let occ = gate.occurrence else { return }
            shot = (occ, Date())
        }
        Haptics.tap()
        camera.take { result in
            switch result {
            case .taken(let photo):
                finish(photo)
            case .nowTheSelfie:
                // Saved now, so the class counts even if I stop here.
                if let photo = camera.firstShot { run(makeSave(photo, waitsForSelfie: true)) }
                UIAccessibility.post(notification: .announcement, argument: "Photo taken. Now your selfie.")
            case .failed:
                camera.stop()
                phase = .failed(.noPicture)
            }
        }
    }

    /// Back to an empty camera. What was saved stays saved.
    private func retake() {
        camera.stop()   // it may still be on for the selfie, with the other camera
        camera.reset()
        shot = nil
        save = nil
        phase = .live
        refreshGate()
        // It couldn't open the other camera last time: another try.
        if gate.isOpen, camera.failure != nil { camera.requestAccessAndStart() }
    }

    /// Every picture there will be is in: saves what isn't saved yet, then on to the caption.
    private func finish(_ photo: CapturedPhoto) {
        camera.stop()
        phase = .saving(photo)
        let save = self.save ?? makeSave(photo.main, waitsForSelfie: false)
        save?.complete(selfie: photo.selfie)
        run(save)
    }

    private func trySavingAgain() {
        guard let save else { return }
        phase = .saving(CapturedPhoto(main: save.main, selfie: nil))
        run(save)
    }

    private func makeSave(_ photo: UIImage, waitsForSelfie: Bool) -> ClassPhotoSave? {
        guard let shot else { return nil }
        let location = gate.location?.rawValue ?? "-", onSaved = self.onSaved
        let save = ClassPhotoSave(main: photo, waitsForSelfie: waitsForSelfie, occurrence: shot.occurrence,
                                  takenAt: shot.takenAt) { record in
            TrackingLog.write("camera.saved", ["occurrence": record.occurrenceID, "location": location,
                                               "selfieBytes": record.selfieBytes ?? 0, "selfieToCome": waitsForSelfie])
            onSaved?(record)
            // The photo counts this class as attended once it's over (SessionAdapter).
            AppDataModel.shared.reload()
        }
        self.save = save
        return save
    }

    /// Saves in the background; closing the camera doesn't stop it.
    private func run(_ save: ClassPhotoSave?) {
        guard let save else { return }
        let isFirstShotOnly = save.waitsForSelfie
        Task { @MainActor in
            do {
                let saved = try await save.save()
                // A later save (with the selfie), or another photo, has taken over the screen.
                guard self.save === save, save.waitsForSelfie == isFirstShotOnly else { return }
                phase = isFirstShotOnly ? .live : .post(saved)
            } catch {
                // With the selfie being taken right now, the save that follows tries this one again.
                guard self.save === save, save.waitsForSelfie == isFirstShotOnly,
                      !(isFirstShotOnly && camera.isTaking) else { return }
                phase = .failed(.save(error as? ClassPhotoSave.Failure ?? .photo))
            }
        }
    }
}

/// Shows for a moment where the camera focuses.
private struct FocusRing: View {
    var body: some View {
        Circle()
            .strokeBorder(.white, lineWidth: 2)
            .frame(width: 72, height: 72)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Small embeddable entry point: button + gate caption. See the header of this file.
struct CheckInButton: View {
    var occurrenceID: String
    var onSaved: ((PhotoRecord) -> Void)? = nil

    init(occurrenceID: String, onSaved: ((PhotoRecord) -> Void)? = nil) {
        self.occurrenceID = occurrenceID
        self.onSaved = onSaved
    }

    @ObservedObject private var store = PhotoStore.shared
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @State private var showCamera = false
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { showCamera = true } label: {
                Label("Check in with a photo", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!gate.isOpen)
            Text(caption)
                .font(.figtree(.footnote))
                .foregroundStyle(Theme.inkMute)
        }
        .onAppear { gate = CheckInStatus.current(occurrenceID: occurrenceID) }
        .onReceive(tick) { _ in gate = CheckInStatus.current(occurrenceID: occurrenceID) }
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            gate = CheckInStatus.current(occurrenceID: occurrenceID)
        }) {
            CameraCheckInView(occurrenceID: occurrenceID, onSaved: onSaved)
        }
    }

    private var caption: String {
        switch gate {
        case .open(let occ, _):
            if store.hasPhoto(occurrenceID: occ.id) {
                return "Photo saved for \(occ.meeting.className). It counts the class. You can take another."
            }
            return "\(occ.meeting.className) is on. A photo counts it and gets the Verified ✓ seal."
        case .refused(let refusal):
            return refusal.message
        }
    }
}
