import SwiftUI
import UIKit
import ClassDomain

/// The weekly yearbook page, full screen (`docs/design/screens/06-week-page.jpg`), with its buttons.
/// The page itself is `WeekPageSheet`, on its own to share it.
struct WeekPageScreen: View {
    let page: WeekPage
    /// The photo of the week if it's loaded already; otherwise the saved one, or it's loaded here.
    var photo: UIImage?
    var onClose: () -> Void
    var onSeeBoard: () -> Void

    @State private var loaded: UIImage?
    @State private var shareImage: Image?
    @State private var yearbook: YearbookCenter.Entry?

    private var shownPhoto: UIImage? { photo ?? loaded }

    var body: some View {
        ScrollView {
            WeekPageSheet(page: page, photo: shownPhoto, closeSpace: 44)
                .padding(.top, 2)
                .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .topTrailing) {
            PlainIconButton(icon: .close, label: "Close", color: Printed.pageInk, action: onClose)
                .padding(.trailing, 14)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .background(Printed.page.ignoresSafeArea())
        .coveredStatusBar(Printed.page)
        .environment(\.colorScheme, .light)
        .task {
            if photo == nil { await loadPhoto() }
            render()
        }
        .onChange(of: photo) { _, _ in render() }
        .fullScreenCover(item: $yearbook) { YearbookScreen(entry: $0) }
    }

    /// The finished yearbook this week is in.
    private var finishedBook: YearbookCenter.Entry? {
        YearbookCenter.shared.entry(crewID: page.crewID, week: DateInterval(start: page.weekStart, end: max(page.weekStart, page.weekEnd)))
    }

    /// "See the yearbook" is drawn here; until the semester is over and there is one, the board takes its place.
    private var buttons: some View {
        HStack(spacing: 10) {
            if let shareImage {
                ShareLink(item: shareImage, preview: SharePreview("Week \(page.weekNumber), \(page.crewName)", image: shareImage)) {
                    Text("Share it")
                }
                .buttonStyle(WidePillStyle(fill: Printed.pageInk, text: Printed.page))
            }
            Button(finishedBook == nil ? "See the board" : "See the yearbook") {
                if let book = finishedBook { yearbook = book } else { onSeeBoard() }
            }
            .buttonStyle(WidePillStyle(fill: .clear, text: Printed.pageInk, outline: Printed.pageInk))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .background(Printed.page)
    }

    private func loadPhoto() async {
        guard let photo = page.photo else { return }
        let fake = SocialModel.shared.isFake
        if let saved = WeekPageStore.shared.photoData(for: page, fake: fake).flatMap(UIImage.init(data:)) {
            loaded = saved
        } else {
            loaded = await SocialModel.shared.image(photo.photoID, in: page.crewID)
        }
    }

    private func render() {
        shareImage = shareableImage(
            VStack(spacing: 18) {
                WeekPageSheet(page: page, photo: shownPhoto)
                Wordmark(height: 16, color: Printed.pageInk)
            }
            .padding(.vertical, 36)
            .frame(width: 402)
            .background(Printed.page)
            .environment(\.colorScheme, .light))
    }
}

/// One week on cream paper: the title, the photo of the week as a polaroid, the winner in an oval frame
/// and up to three awards. The same in light and dark. It takes the width it gets and grows with the
/// text size.
struct WeekPageSheet: View {
    let page: WeekPage
    var photo: UIImage?
    /// Room kept free at the top right, for a close button.
    var closeSpace: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            ZStack(alignment: .topLeading) {
                Polaroid(page: page, photo: photo)
                    .padding(.leading, 6)
                winner
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 246)
                    .padding(.trailing, -12)
            }
            .padding(.top, 20)
            awards.padding(.top, 22)
            if let note = ReelCopy.pageNote(page) {
                Text(note).font(.figtree(.footnote)).padding(.top, 12)
            }
        }
        .padding(.horizontal, 28)
        .foregroundStyle(Printed.pageInk)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Week \(page.weekNumber)")
                .font(.slab(size: 34))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Text(page.crewName)
                .font(.figtree(.callout))
                .multilineTextAlignment(.trailing)
        }
        .padding(.trailing, closeSpace == 0 ? 0 : closeSpace - 8)
    }

    private var winner: some View {
        let winners = Array(page.winners.filter { $0.attended > 0 }.prefix(2))
        return VStack(spacing: -14) {
            HStack(spacing: -30) {
                ForEach(winners, id: \.memberID) { person in
                    MemberAvatar(memberID: person.memberID, name: person.name, size: 132)
                        .frame(width: winners.count > 1 ? 96 : 112, height: winners.count > 1 ? 114 : 132)
                        .clipShape(Ellipse())
                        .overlay(Ellipse().strokeBorder(Printed.pageInk, lineWidth: 4))
                }
            }
            Text(ReelCopy.ribbon(page))
                .font(.figtree(.callout, .bold))
                .foregroundStyle(Printed.onRibbon)
                .multilineTextAlignment(.center)
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .background(Printed.ribbon, in: RoundedRectangle(cornerRadius: 8))
        }
        .rotationEffect(.degrees(3))
        .accessibilityElement(children: .combine)
    }

    private var awards: some View {
        VStack(spacing: 0) {
            ForEach(page.awards) { award in
                VStack(spacing: 0) {
                    Rectangle().fill(Printed.pageRule).frame(height: 2)
                    HStack(spacing: 14) {
                        MemberAvatar(memberID: award.memberID, name: award.name, size: 42)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(award.name).font(.figtree(.body, .bold))
                            Text(ReelCopy.award(award)).font(.figtree(.body))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The photo of the week: white frame, tilted, the caption in handwriting.
private struct Polaroid: View {
    let page: WeekPage
    var photo: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let info = page.photo {
                    Color.clear.overlay { RecapPhoto(image: photo, key: FeedItem.photoID(info.photoID)) }.clipped()
                    if let badge = info.badge {
                        BadgeOnPhoto(kind: badge, position: info.shownBadgePosition, photoSize: photo?.size, size: 84)
                    }
                } else {
                    Printed.pageRule.opacity(0.5)
                    Text("No photos this week")
                        .font(.handwriting(size: 29))
                        .foregroundStyle(Theme.Bet.pen)
                }
            }
            .frame(height: 228)
            caption
                .frame(minHeight: 42, alignment: .leading)
                .padding(.horizontal, 4)
        }
        .padding([.top, .horizontal], 10)
        .padding(.bottom, 10)
        .frame(width: 300)
        .background { Printed.polaroid.shadow(color: Printed.pageInk.opacity(0.22), radius: 9, x: 0, y: 8) }
        .rotationEffect(.degrees(-2.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let info = page.photo else { return "No photos this week" }
        let what = "Photo of the week by \(info.name): \(info.caption ?? info.classLabel ?? "")"
        return info.badge.map { "\(what). With the \(BadgeWords.title($0)) badge" } ?? what
    }

    /// On one line when it fits, else smaller on two.
    @ViewBuilder
    private var caption: some View {
        if let info = page.photo {
            let text = ReelCopy.photoCaption(info)
            ViewThatFits(in: .horizontal) {
                Text(text).font(.handwriting(size: 29)).lineLimit(1)
                Text(text).font(.handwriting(size: 22)).lineLimit(3)
            }
            .foregroundStyle(Theme.Bet.pen)
            .unclippedHandwriting()
            // The winner's picture covers this corner, two of them a bit more.
            .padding(.trailing, page.winners.count > 1 ? 136 : 62)
        }
    }
}
