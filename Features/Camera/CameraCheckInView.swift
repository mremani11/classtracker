// Camera check-in: public API for other screens
// ---------------------------------------------
//
//   CheckInButton(occurrenceID: occ.id) { photo in ... }
//       A button plus a one-line caption showing the gate state ("No class right now", ...).
//       Enabled whenever `CheckInGate` is open for that class (the class window, location or not:
//       a photo alone counts the class); tapping opens `CameraCheckInView`
//       full screen. `occurrenceID: nil` means "whichever class is on now". The closure (optional)
//       runs after a photo is saved, with its `PhotoRecord`.
//
//   CameraCheckInView(occurrenceID: occ.id, onSaved: { photo in ... })
//       The camera screen itself, if you present it yourself (sheet/fullScreenCover). It re-checks
//       the gate every few seconds and again at the shutter, shows a "Verified ✓" capsule when location
//       confirms you're there, asks for camera permission at first use, stamps class + date/time,
//       compresses (~200 KB archive + ~60 KB share variant) and saves to `PhotoStore.shared`. After the
//       shot: a one-line caption (≤ 10 words, no links) and "Post to <circle>" (on by default, shown when
//       in a circle), which publishes the ~60 KB share variant through `SyncService.publishPhoto` (via
//       `SocialModel`) on Post.
//
//   CheckInStatus.current(occurrenceID:) -> CheckInGate.Result      live gate (open / refused + reason)
//   PhotoStore.shared.photos(forOccurrence:) / hasPhoto(occurrenceID:)   photos taken in a session
//
// Occurrence ids are `ClassOccurrence.id` (the same key as `VisitRecord.occurrenceID`).

import SwiftUI
import UIKit

struct CameraCheckInView: View {
    let occurrenceID: String?
    var onSaved: ((PhotoRecord) -> Void)? = nil

    init(occurrenceID: String? = nil, onSaved: ((PhotoRecord) -> Void)? = nil) {
        self.occurrenceID = occurrenceID
        self.onSaved = onSaved
    }

    private enum Phase {
        case live
        case processing
        case saved(PhotoRecord, UIImage?)
        case failed(String)
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @State private var phase: Phase = .live
    @State private var requestedFix = Date.distantPast
    /// Share the photo to the circle feed on Done (default on).
    @State private var postToCircle = true
    @State private var caption = CaptionDraft()
    @State private var posting = false
    @State private var postError: String?

    private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.figtree(.title3))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.black.opacity(0.4), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close")
        }
        .onAppear {
            refreshGate()
            TrackingLog.write("camera.open", ["occurrence": occurrenceID ?? "current",
                                              "gate": gate.refusal?.rawValue ?? "open",
                                              "location": gate.location?.rawValue ?? "-"])
        }
        .onDisappear { camera.stop() }
        .onReceive(tick) { _ in
            if case .live = phase { refreshGate() }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .processing:
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("Saving…").foregroundStyle(.white)
            }
        case .saved(let record, let image):
            savedView(record, image)
        case .failed(let message):
            messageView(icon: "exclamationmark.triangle", title: "Couldn't save the photo", detail: message)
        case .live:
            if let refusal = gate.refusal {
                messageView(icon: "lock.fill", title: refusal.message, detail: refusal.detail)
            } else if camera.permission == .denied {
                deniedView
            } else if let failure = camera.failure {
                messageView(icon: "camera", title: "Camera unavailable", detail: failure)
            } else {
                liveView
            }
        }
    }

    private var liveView: some View {
        VStack(spacing: 0) {
            Text(gate.occurrence?.meeting.className ?? "")
                .font(.figtree(.headline))
                .foregroundStyle(.white)
                .padding(.top, 20)
                .frame(maxWidth: .infinity)
            CameraPreview(session: camera.session)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(alignment: .bottomLeading) {
                    if gate.location?.isConfirmed == true {
                        VerifiedSeal().environment(\.colorScheme, .dark).padding(12)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 12)
            if let location = gate.location, !location.isConfirmed {
                Label(location.message, systemImage: location == .staleLocation ? "location.circle" : "location.slash")
                    .font(.figtree(.footnote))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
            }
            Spacer()
            HStack {
                Spacer().frame(width: 56)
                Spacer()
                Button(action: shoot) {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .background(Circle().fill(.white.opacity(camera.isRunning ? 0.9 : 0.3)).padding(8))
                        .frame(width: 76, height: 76)
                }
                .disabled(!camera.isRunning)
                .accessibilityLabel("Take photo")
                Spacer()
                Button { camera.flip() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.figtree(.title2))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                }
                .accessibilityLabel("Switch camera")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
    }

    private var deniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill").font(.system(size: 44)).foregroundStyle(.white)
            Text("Camera access is off").font(.bricolage(.title3)).tracking(AppFont.titleTracking(.title3)).foregroundStyle(.white)
            Text("Check-in photos come only from the in-app camera. Turn on Camera for Tendance in Settings.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url)
                    .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
        }
        .padding(32)
    }

    private func messageView(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.white)
            Text(title).font(.bricolage(.title3)).tracking(AppFont.titleTracking(.title3)).foregroundStyle(.white).multilineTextAlignment(.center)
            Text(detail).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
            Button("Close") { dismiss() }
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .padding(32)
    }

    private func savedView(_ record: PhotoRecord, _ image: UIImage?) -> some View {
        VStack(spacing: 16) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 8)
                    .padding(.top, 60)
            }
            Label("Saved to your archive", systemImage: "checkmark.circle.fill")
                .font(.figtree(.headline))
                .foregroundStyle(.white)
            let social = SocialModel.shared
            if social.inGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Post to \(social.circleName ?? "your circle")", isOn: $postToCircle)
                        .tint(Theme.accent)
                    if postToCircle {
                        captionField
                    }
                    Text(postToCircle ? "Visible to your circle until Sunday · kept in your archive"
                                      : "Only you will see it, in your archive.")
                        .font(.figtree(.footnote))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
            }
            if let postError {
                Text(postError).font(.figtree(.footnote)).foregroundStyle(Theme.accent).padding(.horizontal, 24)
            }
            Button {
                finish(record)
            } label: {
                if posting { ProgressView() } else { Text(social.inGroup && postToCircle ? "Post" : "Done") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 24)
            .disabled(posting || (postToCircle && social.inGroup && !caption.isValid))
            Spacer()
        }
    }

    /// One line, ≤ 10 words (emoji free), no links: the same counter and rules as comments.
    private var captionField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("Add a caption (optional)", text: $caption.text)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onChange(of: caption.text) { _, new in
                        // One line: a pasted newline becomes a space.
                        if new.contains(where: \.isNewline) {
                            caption.text = new.replacingOccurrences(of: "\n", with: " ")
                        }
                        postError = nil
                    }
                Text(caption.counterText)
                    .font(.figtree(.caption, .bold))
                    .monospacedDigit()
                    .foregroundStyle(captionCounterColor)
                    .accessibilityLabel("\(caption.wordCount) of \(caption.limit) words")
            }
            if let message = caption.inlineMessage {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private var captionCounterColor: Color {
        switch caption.counterLevel {
        case .normal: return .white.opacity(0.7)
        case .warning, .limit: return Theme.accent
        }
    }

    // MARK: Actions

    /// Done: post the share variant when asked (and in a circle), then close. A failed post keeps
    /// the screen open with the reason; the photo is in the archive either way.
    private func finish(_ record: PhotoRecord) {
        guard postToCircle, SocialModel.shared.inGroup else {
            dismiss()
            return
        }
        posting = true
        postError = nil
        Task {
            let message = await SocialModel.shared.publishPhoto(record, caption: caption.caption)
            posting = false
            if let message {
                postError = "Not posted: \(message)"
                postToCircle = false
            } else {
                dismiss()
            }
        }
    }

    private func refreshGate() {
        let wasOpen = gate.isOpen
        gate = CheckInStatus.current(occurrenceID: occurrenceID)
        if gate.location == .staleLocation, Date().timeIntervalSince(requestedFix) > 15 {
            // Inside, but the last reading is old: ask for one (arrives through the engine), so the
            // photo can still earn the Verified seal.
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
        // Re-check at the shutter: the class may have ended or you may have walked out.
        refreshGate()
        guard let occ = gate.occurrence else { return }
        phase = .processing
        let takenAt = Date()
        camera.capture { image in
            guard let image else {
                phase = .failed("The camera didn't return a photo. Try again.")
                return
            }
            camera.stop()
            let className = occ.meeting.className
            Task { @MainActor in
                let processed = await Task.detached(priority: .userInitiated) {
                    PhotoProcessing.process(image, className: className, takenAt: takenAt)
                }.value
                guard let processed else {
                    phase = .failed("The photo couldn't be compressed.")
                    return
                }
                do {
                    let record = try PhotoStore.shared.add(processed, occurrence: occ, takenAt: takenAt)
                    phase = .saved(record, UIImage(data: processed.archive))
                    TrackingLog.write("camera.saved", ["occurrence": occ.id,
                                                       "location": gate.location?.rawValue ?? "-"])
                    onSaved?(record)
                    // The photo counts this class as attended once it's over (SessionAdapter).
                    AppDataModel.shared.reload()
                } catch {
                    phase = .failed("Storage error: \(error.localizedDescription)")
                }
            }
        }
    }
}

/// Small embeddable entry point: button + gate caption. See the header of this file.
struct CheckInButton: View {
    var occurrenceID: String? = nil
    var onSaved: ((PhotoRecord) -> Void)? = nil

    init(occurrenceID: String? = nil, onSaved: ((PhotoRecord) -> Void)? = nil) {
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
        case .open(let occ, let location):
            if store.hasPhoto(occurrenceID: occ.id) {
                return "Photo saved for \(occ.meeting.className). It counts the class. You can take another."
            }
            return location.isConfirmed
                ? "You're in \(occ.meeting.className). Camera ready: your photo gets the Verified ✓ seal."
                : "\(occ.meeting.className) is on. A photo counts it, even without location."
        case .refused(let refusal):
            return refusal.message
        }
    }
}
