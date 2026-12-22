import SwiftUI
import UIKit
import ClassDomain

/// My photos of a class or a day, from the calendar.
struct PhotoViewerRequest: Identifiable {
    /// One photo and the class it's from.
    struct Page: Identifiable, Equatable {
        var item: CalendarClass
        var photoID: String

        var id: String { "\(item.id)|\(photoID)" }
    }

    let id = UUID()
    /// Every photo of these classes, in order, whatever became of the class.
    var pages: [Page]

    init(classes: [CalendarClass]) {
        pages = classes.flatMap { item in item.photoIDs.map { Page(item: item, photoID: $0) } }
    }
}

/// One of my photos full screen, with its day, caption and class. Several photos: swipe. Only I open
/// this; the photos stay on this phone for good.
struct PhotoViewer: View {
    var request: PhotoViewerRequest

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if request.pages.count == 1 {
                PhotoPage(page: request.pages[0])
            } else {
                TabView {
                    ForEach(request.pages) { PhotoPage(page: $0) }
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
    var page: PhotoViewerRequest.Page

    @State private var image: UIImage?
    @State private var selfie: UIImage?
    @State private var commenting: StoryPhoto?
    /// Where the selfie is on the page.
    @State private var selfieFrame: CGRect?

    private static let space = "photo page"

    private var item: CalendarClass { page.item }
    private var record: PhotoRecord? {
        PhotoStore.shared.record(id: page.photoID) ?? PhotoStore.shared.record(sharedPhotoID: page.photoID)
    }

    var body: some View {
        let story = findStory()
        ZStack(alignment: .topLeading) {
            Color.clear
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        MyPhotoView(photoID: page.photoID, label: item.label, crop: .story)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                .overlay {
                    // Known while the photo is in this week's stories.
                    if let post = story?.item, let kind = post.badge {
                        GeometryReader { geo in
                            // The photo reaches past the page's edges, the selfie doesn't.
                            let origin = geo.frame(in: .named(Self.space)).origin
                            BadgeOnPhoto(kind: kind, position: post.shownBadgePosition, photoSize: image?.size,
                                         clearOf: selfie == nil ? nil : selfieFrame?.offsetBy(dx: -origin.x, dy: -origin.y),
                                         top: 44 - origin.y)   // the day and the ✕
                        }
                        .allowsHitTesting(false)
                    }
                }
                .ignoresSafeArea()
            if let selfie {
                SelfieInset(selfie)
                    .background {
                        GeometryReader { geo in
                            Color.clear.onChange(of: geo.frame(in: .named(Self.space)), initial: true) { _, now in selfieFrame = now }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 56)
                    .padding(.trailing, 16)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .titleFont(size: 22, relativeTo: .title2)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.leading, 20)
                    .padding(.trailing, 70)
                    .background { PhotoScrim(edge: .top, fade: 56, atEdge: 0.62).padding(.bottom, -56).ignoresSafeArea() }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 8) {
                    Text(story?.caption.map(CrewCopy.quoted) ?? item.label)
                        .titleFont(size: 32, relativeTo: .title)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(story?.caption == nil ? CrewCopy.time(record?.takenAt ?? item.start) : item.label), \(proof)")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(PhotoText.soft)
                    if let story { commentsButton(story) }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { PhotoScrim(edge: .bottom, fade: 130).padding(.top, -130).ignoresSafeArea() }
            }
            .foregroundStyle(.white)
        }
        .coordinateSpace(.named(Self.space))
        .task(id: page.photoID) {
            guard let record else { return }
            let store = PhotoStore.shared
            image = await PhotoFiles.image(at: store.fileURL(for: record, variant: .archive))
            if record.selfieBytes != nil { selfie = await PhotoFiles.image(at: store.selfieURL(for: record)) }
        }
        .fullScreenCover(item: $commenting) { CommentsScreen(photo: $0) }
    }

    /// A photo of a class that didn't count proves nothing.
    private var proof: String {
        guard item.mark == .off else { return "verified ✓" }
        return item.isCancelled ? "the class was cancelled" : "not on this week"
    }

    private func commentsButton(_ story: StoryPhoto) -> some View {
        // Every Crew's, as far as they're here; without all of them no number.
        let crews = story.copies.compactMap { story.shown(in: $0.crewID) }
        let known = crews.allSatisfy { CrewScreens.conversationsLoaded($0.crewID) }
        let count = known ? crews.reduce(0) { $0 + (CrewScreens.entry($1)?.messageCount ?? 0) } : 0
        return Button { commenting = story } label: {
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

    /// The same photo in this week's stories, for its caption and comments. Older captions went with
    /// the feed. A photo is known by who took it and when, also when a class has several.
    private func findStory() -> StoryPhoto? {
        guard let me = CrewScreens.myID else { return nil }
        let mine = CrewScreens.photos(CrewScreens.crews(now: .now)).filter { $0.memberID == me }
        if let record { return mine.first { $0.id == StoryPhoto.id(memberID: me, takenAt: record.takenAt) } }
        return mine.first { $0.photoID == page.photoID }
    }
}
