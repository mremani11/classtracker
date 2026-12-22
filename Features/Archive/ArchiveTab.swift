import SwiftUI

/// Photos tab: camera check-in (only while the gate is open), the "My profile" strip (pinned photos
/// only, no likes or counts) and the private archive grid (every photo, newest first, kept forever).
struct ArchiveTab: View {
    @ObservedObject private var store = PhotoStore.shared
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @State private var showCamera = false
    @State private var selected: PhotoRecord?
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 2)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let occ = gate.occurrence {
                        checkInCard(occ)
                    }
                    profileSection
                    archiveSection
                }
                .padding(.vertical)
            }
            .background(Theme.background)
            .navigationTitle("Photos")
            .fullScreenCover(item: $selected) { photo in
                PhotoDetailView(photoID: photo.id)
            }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: refreshGate) {
            CameraCheckInView(occurrenceID: gate.occurrence?.id)
        }
        .onAppear(perform: refreshGate)
        .onReceive(tick) { _ in refreshGate() }
    }

    private func refreshGate() { gate = CheckInStatus.current() }

    private func checkInCard(_ occ: ClassOccurrence) -> some View {
        Button { showCamera = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "camera.fill").font(.figtree(.title2))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check in with a photo").font(.figtree(.headline))
                    Text("You're in \(occ.meeting.className)").font(.figtree(.subheadline)).opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(Theme.onAccent)
            .padding()
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .padding(.horizontal)
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("My profile").font(.bricolage(.title2)).tracking(AppFont.titleTracking(.title2)).padding(.horizontal)
            let pinned = store.pinnedPhotos
            if pinned.isEmpty {
                Text("Pin photos from your archive to show them on your profile.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pinned) { photo in
                            Button { selected = photo } label: {
                                PhotoThumbnail(photo: photo)
                                    .frame(width: 150, height: 200)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private var archiveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Archive").font(.bricolage(.title2)).tracking(AppFont.titleTracking(.title2)).padding(.horizontal)
            let photos = store.photos
            if photos.isEmpty {
                Text("Photos you take in class land here and stay forever. Only you see the archive.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.horizontal)
            } else {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(photos) { photo in
                        Button { selected = photo } label: {
                            PhotoThumbnail(photo: photo)
                                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                                .clipped()
                                .overlay(alignment: .topTrailing) {
                                    if photo.pinned {
                                        Image(systemName: "pin.fill")
                                            .font(.figtree(.caption))
                                            .foregroundStyle(.white)
                                            .padding(5)
                                            .background(.black.opacity(0.45), in: Circle())
                                            .padding(4)
                                    }
                                }
                        }
                        .accessibilityLabel("\(photo.className), \(photo.takenAt.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
            }
        }
    }
}

/// Grid cell: the small (share) variant, filled and cropped.
struct PhotoThumbnail: View {
    let photo: PhotoRecord

    var body: some View {
        Theme.card
            .overlay {
                if let image = PhotoStore.shared.thumbnail(for: photo) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(Theme.inkFaint)
                }
            }
            .clipped()
    }
}

/// Full screen: the photo with its class and time, pin/unpin and this week's remaining new pins.
struct PhotoDetailView: View {
    let photoID: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = PhotoStore.shared
    @State private var image: UIImage?
    @State private var refusal: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let photo = store.record(id: photoID) {
                VStack(spacing: 16) {
                    Spacer(minLength: 0)
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .overlay(alignment: .topTrailing) {
                                if let selfie = store.selfieData(for: photo).flatMap(UIImage.init(data:)) {
                                    SelfieInset(selfie).padding(12).accessibilityLabel("Your selfie")
                                }
                            }
                    } else {
                        ProgressView().tint(.white)
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 4) {
                        Text(photo.className).font(.bricolage(.title3)).tracking(AppFont.titleTracking(.title3))
                        Text(photo.takenAt.formatted(date: .complete, time: .shortened))
                            .font(.figtree(.subheadline))
                            .opacity(0.8)
                    }
                    .foregroundStyle(.white)
                    pinControls(photo)
                }
                .padding(.bottom, 24)
                .task(id: photoID) { image = store.image(for: photo) }
            }
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.figtree(.title3))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.white.opacity(0.15), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close")
        }
        .alert("No pins left this week", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(refusal ?? "")
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func pinControls(_ photo: PhotoRecord) -> some View {
        let remaining = store.remainingPins()
        VStack(spacing: 6) {
            if photo.pinned {
                Button {
                    store.unpin(photo.id)
                    Task { await SocialModel.shared.syncPins() }
                } label: {
                    Label("Unpin from profile", systemImage: "pin.slash")
                }
                .buttonStyle(.bordered)
                .tint(.white)
            } else {
                Button { pin(photo) } label: {
                    Label("Pin to profile", systemImage: "pin")
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
            Text(remaining == 1 ? "1 new pin left this week" : "\(remaining) new pins left this week")
                .font(.figtree(.footnote))
                .foregroundStyle(.white.opacity(0.7))
            if photo.pinned {
                Text("Unpinning doesn't give this week's pin back.")
                    .font(.figtree(.caption))
                    .foregroundStyle(.white.opacity(0.5))
            }
            Text(postedNote(photo))
                .font(.figtree(.caption))
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    /// Whether the Crew on screen got this photo (pins are per Crew).
    private func postedNote(_ photo: PhotoRecord) -> String {
        let social = SocialModel.shared
        let crew = social.circleName ?? "this Crew"
        let posted = social.selectedCrewID.flatMap {
            CrewPhotoSharing.sharedID(of: photo, in: $0, legacyGroupID: SyncProvider.shared.legacyGroupID)
        } != nil
        return posted ? "Posted to \(crew): pinned, it shows on your profile there."
                      : "Not posted to \(crew): your profile there can't show it."
    }

    private func pin(_ photo: PhotoRecord) {
        if case .limitReached(let next) = store.pin(photo.id) {
            refusal = "You've used this week's \(PinPolicy.weeklyLimit) pins. New pins open \(next.formatted(date: .abbreviated, time: .shortened))."
        } else {
            Task { await SocialModel.shared.syncPins() }
        }
    }
}
