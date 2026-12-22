import SwiftUI
import UIKit
import ClassDomain

/// My photos of a class or a day, from the calendar.
struct PhotoViewerRequest: Identifiable {
    let id = UUID()
    var classes: [CalendarClass]
}

/// One of my photos full screen, with its day, caption and class. Several photos: swipe. Only I open
/// this; the photos stay on this phone for good.
struct PhotoViewer: View {
    var request: PhotoViewerRequest

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if request.classes.count == 1 {
                PhotoPage(item: request.classes[0])
            } else {
                TabView {
                    ForEach(request.classes) { PhotoPage(item: $0) }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .ignoresSafeArea()
            }
            Button { dismiss() } label: {
                SVGIcon.close.stroked(size: 20, lineWidth: 2.4)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .padding(.trailing, 10)
        }
        .preferredColorScheme(.dark)
    }
}

private struct PhotoPage: View {
    var item: CalendarClass

    @State private var image: UIImage?
    @State private var selfie: UIImage?
    @State private var commenting: StoryPhoto?

    var body: some View {
        let story = findStory()
        ZStack(alignment: .topLeading) {
            Color.clear
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else if let id = item.photoID {
                        MyPhotoView(photoID: id, label: item.label, crop: .story)
                    }
                }
                .clipped()
                .ignoresSafeArea()
                .accessibilityHidden(true)
            LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.28),
                                   .init(color: .clear, location: 0.48), .init(color: .black.opacity(0.82), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            if let selfie {
                Image(uiImage: selfie)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 82, height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white, lineWidth: 2))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 56)
                    .padding(.trailing, 16)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(item.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .titleFont(size: 22, relativeTo: .title2)
                    .frame(minHeight: 44)
                    .padding(.trailing, 50)
                Spacer(minLength: 0)
                Text(story?.caption.map(CrewCopy.quoted) ?? item.label)
                    .titleFont(size: 32, relativeTo: .title)
                    .fixedSize(horizontal: false, vertical: true)
                Text(story?.caption == nil ? "\(CrewCopy.time(item.start)), verified ✓" : "\(item.label), verified ✓")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(.white.opacity(0.88))
                if let story {
                    let count = CrewScreens.entry(story)?.messageCount ?? 0
                    Button { commenting = story } label: {
                        Text(count == 0 ? "Comments" : "\(count) \(count == 1 ? "comment" : "comments")")
                            .font(.figtree(size: 16, .bold, relativeTo: .callout))
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .background(.white.opacity(0.2), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .task(id: item.photoID) {
            guard let id = item.photoID else { return }
            let store = PhotoStore.shared
            if let record = store.record(id: id) ?? store.record(sharedPhotoID: id) {
                image = store.image(for: record)
                selfie = store.selfieData(for: record).flatMap(UIImage.init(data:))
            }
        }
        .fullScreenCover(item: $commenting) { CommentsScreen(photo: $0) }
    }

    /// The same photo in this week's stories, for its caption and comments. Older captions went with
    /// the feed.
    private func findStory() -> StoryPhoto? {
        guard let me = CrewScreens.myID else { return nil }
        return CrewScreens.photos(CrewScreens.crews(now: .now)).first { $0.memberID == me && $0.sessionID == item.id }
    }
}
