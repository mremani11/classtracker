import SwiftUI
import ClassDomain
import ClassSync

/// A member's profile: their pinned photos (up to 3 new a week, pins never expire), grouped by
/// the week they were pinned. No likes, no counts.
struct ProfileView: View {
    let memberID: String

    @State private var viewing: PinnedPhoto?

    private var social: SocialModel { SocialModel.shared }
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        let member = social.member(memberID)
        let name = member?.displayName ?? "Someone"
        let isMe = memberID == social.me?.id
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    MemberAvatar(memberID: memberID, name: name, size: 96)
                        .shadow(color: CirclePalette.color(for: memberID).opacity(0.4), radius: 12, y: 6)
                    Text(isMe ? "\(name) (you)" : name).font(.title.bold())
                    if let circle = social.circleName {
                        Text(circle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if member?.optedOutOfMissedPosts == true {
                        OptedOutBadge()
                    }
                }
                .padding(.top, 8)

                let weeks = ProfilePins.weeks(member?.pinnedPhotos ?? [], at: .now, calendar: .current)
                if weeks.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "pin.slash").font(.largeTitle).foregroundStyle(.secondary)
                        Text(isMe ? "Pin photos from your archive (Photos tab) to show them here." : "\(name) hasn't pinned anything yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 30)
                } else {
                    ForEach(weeks) { week in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(weekTitle(week.start)).font(.headline)
                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(week.pins) { pin in
                                    Button { viewing = pin } label: {
                                        Color.clear
                                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                                            .overlay { SharedPhotoView(photoID: pin.photoID, label: pin.classLabel) }
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(pin.classLabel), \(pin.takenAt.formatted(date: .abbreviated, time: .shortened))")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if isMe && !social.isFake {
                    Text("Only photos you posted to your circle can show here. Pin them in the Photos tab.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $viewing) { pin in
            PinnedPhotoViewer(pin: pin)
        }
    }

    private func weekTitle(_ start: Date) -> String {
        let thisWeek = Scoring.weekInterval(containing: .now, calendar: .current).start
        if start == thisWeek { return "This week" }
        return "Week of \(start.formatted(.dateTime.day().month(.abbreviated)))"
    }
}

/// Full screen: the photo, its class and time. Nothing else (no likes, no counts).
private struct PinnedPhotoViewer: View {
    let pin: PinnedPhoto
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Spacer(minLength: 0)
                Color.clear
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay { SharedPhotoView(photoID: pin.photoID, label: pin.classLabel) }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 8)
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Text(pin.classLabel).font(.title3.bold())
                    Text(pin.takenAt.formatted(date: .complete, time: .shortened)).font(.subheadline).opacity(0.8)
                }
                .foregroundStyle(.white)
                .padding(.bottom, 24)
            }
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.white.opacity(0.15), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close")
        }
        .preferredColorScheme(.dark)
    }
}
