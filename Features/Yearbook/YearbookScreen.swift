import SwiftUI
import UIKit
import ClassDomain

/// A yearbook, full screen. One that hasn't been made yet belongs to a Crew that isn't on screen: that Crew
/// is picked, and its book is made as soon as everything has loaded (`YearbookCenter`).
struct YearbookScreen: View {
    var entry: YearbookCenter.Entry

    @Environment(\.dismiss) private var dismiss
    @State private var gaveUp = false

    private var center: YearbookCenter { YearbookCenter.shared }

    var body: some View {
        if let book = center.book(entry) {
            YearbookView(book: book) { dismiss() }
        } else {
            waiting
        }
    }

    private var waiting: some View {
        VStack(spacing: 20) {
            if center.isEmpty(entry) {
                Text("No classes were kept for this semester, so there’s no yearbook.")
            } else if gaveUp {
                Text("This yearbook isn’t ready yet. Check your connection and try again later.")
            } else {
                ProgressView().tint(Printed.onRibbon)
                Text("Putting the \(entry.crewName) yearbook together…")
            }
        }
        .font(.figtree(.body))
        .foregroundStyle(Printed.onRibbon)
        .multilineTextAlignment(.center)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Printed.ribbon.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            PlainIconButton(icon: .close, label: "Close", color: Printed.onRibbon) { dismiss() }
                .padding(.trailing, 14)
        }
        .preferredColorScheme(.dark)
        .task {
            if SocialModel.shared.selectedCrewID != entry.crewID { SocialModel.shared.selectCrew(entry.crewID) }
            center.check()
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { gaveUp = true }
        }
    }
}

/// The book itself (`docs/design/screens/13-yearbook-1…4`): cover, awards, my page and every class. Printed, so
/// the same in light and dark. Arrows and swipes turn the page, always with a fade.
struct YearbookView: View {
    enum Page: Hashable { case cover, awards, mine, classes }

    let book: Yearbook
    var onClose: () -> Void

    @State private var page: Page
    @State private var shareImage: Image?
    /// My photos, small, by class.
    @State private var photos: [String: UIImage] = [:]
    @State private var photosLoaded = false

    init(book: Yearbook, startAt page: Page = .cover, onClose: @escaping () -> Void) {
        self.book = book
        self.onClose = onClose
        _page = State(initialValue: page)
    }

    /// Without a class of mine that counted there's nothing to put on my two pages.
    private var pages: [Page] { book.mine == nil ? [.cover, .awards] : [.cover, .awards, .mine, .classes] }
    private var index: Int { pages.firstIndex(of: page) ?? 0 }
    private var paper: Color { page == .cover ? Printed.ribbon : Printed.page }
    private var ink: Color { page == .cover ? Printed.onRibbon : Printed.pageInk }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                content(width: geo.size.width)
                    .id(page)
                    .transition(.opacity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .simultaneousGesture(swipe)
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .background(paper.ignoresSafeArea())
        .coveredStatusBar(paper)
        .overlay(alignment: .topTrailing) {
            PlainIconButton(icon: .close, label: "Close the yearbook", color: ink, action: onClose)
                .padding(.top, page == .cover ? 8 : 0)
                .padding(.trailing, page == .cover ? 28 : 10)
        }
        .preferredColorScheme(page == .cover ? .dark : .light)
        .accessibilityAction(.escape, onClose)
        .task { await loadPhotos() }
        .task(id: ShareKey(page: page, photosLoaded: photosLoaded, book: book)) { await render() }
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        if page == .cover {
            YearbookCover(book: book)
        } else {
            ScrollView {
                sheet(width: width)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// A page without its buttons, also for sharing.
    @ViewBuilder
    private func sheet(width: CGFloat) -> some View {
        switch page {
        case .cover: EmptyView()
        case .awards: YearbookAwardsPage(book: book, width: width)
        case .mine:
            if let mine = book.mine, let me = book.me { YearbookMyPage(mine: mine, me: me, width: width) }
        case .classes:
            if let mine = book.mine, let me = book.me {
                YearbookClassesPage(mine: mine, name: me.name, photos: photos, width: width)
            }
        }
    }

    // MARK: Turning pages

    private func turn(_ by: Int) {
        let next = index + by
        guard pages.indices.contains(next) else { return }
        withAnimation(.easeInOut(duration: 0.25)) { page = pages[next] }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { drag in
            let across = drag.translation.width
            guard abs(across) > 60, abs(across) > 2 * abs(drag.translation.height) else { return }
            turn(across < 0 ? 1 : -1)
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            arrow(.chevronLeft, "Previous page", by: -1)
            Spacer(minLength: 0)
            middleButton
            Spacer(minLength: 0)
            arrow(.chevronRight, "Next page", by: 1)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .background(paper)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    @ViewBuilder
    private var middleButton: some View {
        if page == .cover {
            Button("Open it") { turn(1) }
                .buttonStyle(BookPillStyle(fill: ink, text: paper))
        } else if let shareImage {
            ShareLink(item: shareImage, preview: SharePreview("\(book.crewName), \(YearbookCopy.title(book))", image: shareImage)) {
                Text("Share this page")
            }
            .buttonStyle(BookPillStyle(fill: ink, text: paper))
        } else {
            Button("Share this page") {}
                .buttonStyle(BookPillStyle(fill: ink, text: paper))
                .disabled(true)
        }
    }

    private func arrow(_ icon: SVGIcon, _ label: String, by: Int) -> some View {
        let isOn = pages.indices.contains(index + by)
        return Button { turn(by) } label: {
            icon.stroked(size: 26, lineWidth: 2.2)
                .foregroundStyle(ink)
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .opacity(isOn ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    // MARK: Photos and sharing

    /// Small copies, a few at a time: a semester can have hundreds of photos.
    private func loadPhotos() async {
        let squares = (book.mine?.classes ?? []).filter { $0.went && $0.photoID != nil }
        var batch: [String: UIImage] = [:]
        for square in squares {
            if Task.isCancelled { return }
            if let id = square.photoID, let image = await YearbookPhotos.small(id, label: square.label) { batch[square.id] = image }
            if batch.count == 16 {
                photos.merge(batch) { _, new in new }
                batch = [:]
            }
        }
        photos.merge(batch) { _, new in new }
        photosLoaded = true
    }

    private struct ShareKey: Equatable {
        var page: Page
        var photosLoaded: Bool
        var book: Yearbook
    }

    /// The picture "Share this page" sends. Made on the phone, sent only where I share it.
    private func render() async {
        shareImage = nil
        // Every class only with its photos. The page is on screen first: drawing it takes a moment.
        guard page != .cover, page != .classes || photosLoaded else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        shareImage = shareableImage(
            VStack(spacing: 28) {
                sheet(width: 402)
                Wordmark(height: 16, color: Printed.pageInk)
            }
            .padding(.vertical, 40)
            .frame(width: 402)
            .background(Printed.page)
            .environment(\.colorScheme, .light))
    }
}

/// My photos as small as the page shows them.
@MainActor
enum YearbookPhotos {
    static func small(_ photoID: String, label: String) async -> UIImage? {
        let store = PhotoStore.shared
        if let record = store.record(id: photoID) ?? store.record(sharedPhotoID: photoID) {
            return await PhotoFiles.image(at: store.fileURL(for: record, variant: .share), maxPixels: 180)
        }
        return SocialModel.shared.isFake ? StandInArt.classroom(label, crop: .square) : nil
    }
}

/// The yearbook's button: as wide as its words, 50 pt high.
private struct BookPillStyle: ButtonStyle {
    var fill: Color
    var text: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .multilineTextAlignment(.center)
            .foregroundStyle(text)
            .padding(.horizontal, 26)
            .padding(.vertical, 8)
            .frame(minHeight: 50)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
