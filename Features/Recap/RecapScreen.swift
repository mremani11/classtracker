import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// The weekly recap, full screen (`docs/design/screens/06-*.jpg`): the reel (the best photo of each day,
/// Monday to Friday), then the winner and who the bet is on, then the weekly page.
///
/// Tap the right two thirds for the next photo, the left third to go back; nothing moves by itself.
/// Nobody is told why a photo was picked. Confetti only for the winner; with Reduce Motion they fade in.
///
/// Until the winner card is on screen it follows the Crew's newest data, so it names the same winner as
/// the Board and the saved page. After that it stands still: a winner doesn't change before your eyes.
///
/// Monthly and season recaps aren't drawn yet, so nothing links here with one; it would show the winner.
struct RecapScreen: View {
    /// Keeps following the Crew on screen (not for a story made by hand).
    private let isLive: Bool
    var onClose: () -> Void
    /// "See the Crew" on the weekly page: close and show the Crew page.
    var onSeeBoard: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var story: RecapStory
    @State private var step: Int
    @State private var showsPage = false
    /// The winner has been shown: nothing changes any more.
    @State private var isFrozen = false
    @State private var photos: [String: UIImage] = [:]
    @State private var selfies: [String: UIImage] = [:]
    @State private var winnerImage: Image?

    private var social: SocialModel { SocialModel.shared }

    @MainActor
    init(recap: Recap, onClose: @escaping () -> Void, onSeeBoard: @escaping () -> Void) {
        let social = SocialModel.shared
        self.init(story: RecapStory(recap: recap, snapshot: social.snapshot, me: social.me?.id, calendar: social.calendar),
                  isLive: recap.period == .week, onClose: onClose, onSeeBoard: onSeeBoard)
    }

    /// `startAt`: a photo's index, `story.clips.count` for the winner.
    init(story: RecapStory, startAt: Int = 0, showsPage: Bool = false, isLive: Bool = false, onClose: @escaping () -> Void,
         onSeeBoard: @escaping () -> Void) {
        self.isLive = isLive
        self.onClose = onClose
        self.onSeeBoard = onSeeBoard
        _story = State(initialValue: story)
        _step = State(initialValue: startAt)
        _showsPage = State(initialValue: showsPage && story.page != nil)
    }

    private var isWinner: Bool { step >= story.clips.count }

    var body: some View {
        ZStack {
            if showsPage, let page = story.page {
                WeekPageScreen(page: page, photo: page.photo.flatMap { photos[$0.photoID] }, onClose: onClose, onSeeBoard: onSeeBoard)
                    .transition(.opacity)
            } else {
                reel.transition(.opacity)
            }
        }
        .preferredColorScheme(showsPage ? .light : .dark)
        .onAppear {
            follow()
            if isWinner { isFrozen = true }
        }
        .onChange(of: social.revision) { _, _ in follow() }
        .onChange(of: story) { _, _ in renderWinner() }
        .task(id: photoIDs) { await loadPhotos() }
    }

    /// Takes over what changed in the Crew since, as long as the winner hasn't been shown.
    private func follow() {
        guard isLive, !isFrozen, let snapshot = social.snapshot, snapshot.loaded == .all, snapshot.group.id == story.crewID,
              let recap = social.recap(.week, containing: story.recap.interval.start), recap.hasActivity else { return }
        let newest = RecapStory(recap: recap, snapshot: snapshot, me: social.me?.id, calendar: social.calendar)
        let (next, place) = story.following(newest, step: step)
        if next != story { story = next }
        if place != step { step = place }
    }

    private var reel: some View {
        ZStack {
            Printed.dark(.background)
            if isWinner {
                WinnerView(story: story, photo: winnerPhoto)
                    .transition(.opacity)
            } else {
                let clip = story.clips[step]
                ReelClipView(clip: clip, story: story, photo: photoID(clip).flatMap { photos[$0] },
                             selfie: photoID(clip).flatMap { selfies[$0] })
                    .id(clip.id)
                    .transition(.opacity)
            }
            if isWinner, ReelCopy.someoneShowedUp(story.recap) {
                ConfettiLayer().allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .overlay { tapZones }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) {
            if isWinner { winnerButtons }
        }
        .background(Printed.dark(.background).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onChange(of: isWinner) { _, winner in
            guard winner else { return }
            isFrozen = true
            Haptics.success()
        }
    }

    // MARK: Moving

    private func go(_ by: Int) {
        let next = min(max(0, step + by), story.clips.count)
        guard next != step else { return }
        withAnimation(.easeInOut(duration: reduceMotion || next == story.clips.count ? 0.35 : 0.15)) { step = next }
    }

    private var tapZones: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Button { go(-1) } label: { Color.clear.contentShape(Rectangle()) }
                    .frame(width: geo.size.width * 0.33)
                    .accessibilityLabel("Back")
                    .accessibilityHidden(step == 0)
                if isWinner {
                    // The winner can scroll with very large text.
                    Color.clear.allowsHitTesting(false)
                } else {
                    Button { go(1) } label: { Color.clear.contentShape(Rectangle()) }
                        .accessibilityLabel("Next")
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 96)
            .padding(.bottom, isWinner ? (typeSize.isAccessibilitySize ? 190 : 90) : 0)
        }
    }

    // MARK: Top

    private var header: some View {
        VStack(spacing: 0) {
            if !story.clips.isEmpty { segments }
            HStack {
                Text(story.crewName)
                    .titleFont(size: 20, relativeTo: .title3)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 8)
                PlainIconButton(icon: .close, label: "Close", color: .white, action: onClose)
            }
            .padding(.leading, 20)
            .padding(.trailing, 10)
        }
        .padding(.top, 2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// One part per photo and one for the winner. They only show where you are: nothing counts down.
    private var segments: some View {
        HStack(alignment: .top, spacing: 5) {
            ForEach(0...story.clips.count, id: \.self) { i in
                VStack(spacing: 7) {
                    Capsule().fill(.white.opacity(i <= step ? 1 : 0.35)).frame(height: 4)
                    Text(i == story.clips.count ? "Winner" : story.clips[i].day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.figtree(.caption, i == step ? .bold : .medium))
                        .foregroundStyle(.white.opacity(i == step ? 1 : 0.75))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isWinner ? "Winner" : "\(story.clips[step].day.formatted(.dateTime.weekday(.wide))), \(step + 1) of \(story.clips.count)")
    }

    // MARK: Bottom

    private var winnerButtons: some View {
        // Side by side, or under each other with very large text.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if let winnerImage {
                ShareLink(item: winnerImage, preview: SharePreview(ReelCopy.winner(story), image: winnerImage)) {
                    Text("Share recap")
                }
                .buttonStyle(WidePillStyle.main)
            }
            if story.page != nil {
                Button("This week’s page") {
                    withAnimation(.easeInOut(duration: 0.35)) { showsPage = true }
                }
                .buttonStyle(WidePillStyle(fill: Printed.dark(.bar), text: Printed.dark(.ink)))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .padding(.bottom, 6)
        .background {
            // Long text scrolls away under the buttons.
            LinearGradient(stops: [.init(color: Printed.dark(.background).opacity(0), location: 0),
                                   .init(color: Printed.dark(.background), location: 0.25)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    // MARK: Photos

    private func photoID(_ clip: WeekReel.Clip) -> String? { Self.photoID(clip.item) }

    private static func photoID(_ item: FeedItem) -> String? {
        if case .photo(let id, _, _) = item.kind { return id }
        return nil
    }

    /// The winner's own photo of the week, if they have one in the reel.
    private var winnerPhoto: UIImage? {
        let clip = story.clips.first { story.recap.crowned.contains($0.item.memberID) }
        return clip.flatMap(photoID).flatMap { photos[$0] }
    }

    private var photoIDs: [String] {
        story.clips.compactMap(photoID) + [story.page?.photo?.photoID].compactMap { $0 }
    }

    private func loadPhotos() async {
        renderWinner()
        for id in photoIDs where photos[id] == nil {
            photos[id] = await social.image(id, in: story.crewID)
            if let selfie = await social.selfie(id, in: story.crewID) { selfies[id] = selfie }
        }
        renderWinner()
    }

    /// The picture "Share recap" sends: the winner card. Made on the phone, sent only where you share it.
    private func renderWinner() {
        let card = ZStack {
            WinnerView(story: story, photo: winnerPhoto, isStill: true)
            VStack {
                Text(story.crewName).titleFont(size: 20, relativeTo: .title3)
                Spacer()
                Wordmark(height: 18, color: Theme.accent)
            }
            .padding(.vertical, 40)
        }
        .foregroundStyle(.white)
        .frame(width: 402, height: 715)
        .background(Printed.dark(.background))
        .environment(\.colorScheme, .dark)
        winnerImage = shareableImage(card)
    }
}

/// A view as a picture to share, at 3x and the normal text size.
@MainActor
func shareableImage(_ view: some View) -> Image? {
    let renderer = ImageRenderer(content: view.tendanceTheme().dynamicTypeSize(.large))
    renderer.scale = 3
    return renderer.uiImage.map { Image(uiImage: $0) }
}

// MARK: - One photo

/// A day of the reel (`docs/design/screens/06-reel.jpg`): the photo, the selfie, who and what.
struct ReelClipView: View {
    var clip: WeekReel.Clip
    var story: RecapStory
    var photo: UIImage?
    var selfie: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RecapPhoto(image: photo, key: clip.id)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                if let selfie {
                    Image(uiImage: selfie)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 100)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white, lineWidth: 2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.trailing, 16)
                        .padding(.top, geo.size.height * 156 / 874)
                        .accessibilityHidden(true)
                }
                PhotoShade()
                if let badge = clip.item.badge {
                    BadgeOnPhoto(kind: badge, position: clip.item.shownBadgePosition, photoSize: photo?.size,
                                 clearOf: selfie == nil ? nil : selfieFrame(in: geo.size), top: geo.size.height * 150 / 874)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        MemberAvatar(memberID: clip.item.memberID, name: story.names[clip.item.memberID] ?? "", size: 34)
                        Text(ReelCopy.subtitle(clip, in: story))
                            .font(.figtree(.subheadline))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    Text(ReelCopy.title(clip, in: story))
                        .titleFont(size: 36, relativeTo: .largeTitle)
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.5)
                }
                .padding(.horizontal, 20)
                .padding(.top, 150)
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private extension ReelClipView {
    /// Where the selfie above is drawn.
    func selfieFrame(in size: CGSize) -> CGRect {
        CGRect(x: size.width - 16 - 76, y: size.height * 156 / 874, width: 76, height: 100)
    }
}

/// A photo filling its frame. Without one (fake data, or not loaded yet) a calm colour of its own.
struct RecapPhoto: View {
    var image: UIImage?
    /// Picks the stand-in's colour.
    var key: String

    /// The mockups' muted "class photo" colours.
    private static let standIns: [UInt32] = [0x3D6B8A, 0x94592F, 0x5E7E48, 0xB0633F, 0x80567A, 0x4B5190]

    var body: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
        } else {
            Printed.hex(StableHash.pick(Self.standIns, for: key)).accessibilityHidden(true)
        }
    }
}

/// The mockups' dark gradient over a full screen photo: 60 % black at the top, clear in the middle,
/// 82 % at the bottom, under the white text.
struct PhotoShade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.28),
                               .init(color: .clear, location: 0.48), .init(color: .black.opacity(0.82), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - The winner

/// The winner in a gold ring and who the bet is on (`docs/design/screens/06-reel-winner.jpg`).
struct WinnerView: View {
    var story: RecapStory
    /// The winner's photo of the week, blurred behind them. Nil: the mockup's blue.
    var photo: UIImage?
    /// No entrance: for the shared picture.
    var isStill = false

    /// How far down the clock and the Crew's name come, on the 874 pt mockup.
    private static let header: CGFloat = 146

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                backdrop(geo.size)
                if isStill {
                    content.frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView {
                        content
                            .frame(maxWidth: .infinity)
                            .padding(.top, geo.size.height * (238 - Self.header) / 874)
                            .padding(.bottom, typeSize.isAccessibilitySize ? 260 : 130)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // Very large text scrolls: not through the clock, the Crew's name and the ✕.
                    .padding(.top, geo.size.height * Self.header / 874)
                }
            }
        }
        .onAppear {
            guard !isStill else { return }
            withAnimation(reduceMotion ? .easeIn(duration: 0.6) : .spring(response: 0.6, dampingFraction: 0.6)) { shown = true }
        }
    }

    private func backdrop(_ size: CGSize) -> some View {
        let height = size.height * 520 / 874
        return ZStack(alignment: .top) {
            Printed.dark(.background)
            Group {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill().blur(radius: 24, opaque: true)
                } else {
                    Printed.winnerSky
                }
            }
            .frame(width: size.width, height: height)
            .clipped()
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0),
                                   .init(color: Printed.dark(.background).opacity(0.15), location: 0.22),
                                   .init(color: Printed.dark(.background), location: 0.595)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private var content: some View {
        VStack(spacing: 0) {
            if ReelCopy.someoneShowedUp(story.recap) {
                pictures
                    .scaleEffect(isStill || shown || reduceMotion ? 1 : 0.5)
                    .padding(.bottom, 22)
            }
            Text(ReelCopy.winner(story))
                .titleFont(size: 42, relativeTo: .largeTitle)
                .foregroundStyle(Printed.dark(.ink))
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Text(ReelCopy.winnerLine(story))
                .font(.figtree(.body))
                .foregroundStyle(Printed.dark(.inkSoft))
                .padding(.top, 10)
            if !story.recap.isFinal {
                Text("It isn’t over yet.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Printed.dark(.inkMute))
                    .padding(.top, 6)
            }
            if let hook = ReelCopy.onTheHook(story) {
                onTheHook(hook).padding(.top, 30)
            }
            if let away = ReelCopy.away(story) {
                Text(away)
                    .font(.figtree(.footnote))
                    .foregroundStyle(Printed.dark(.inkMute))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .opacity(isStill || shown ? 1 : 0)
    }

    /// One big picture, or up to three overlapping when they share the week.
    private var pictures: some View {
        let ids = Array(story.recap.crowned.prefix(3))
        let size: CGFloat = ids.count == 1 ? 148 : (ids.count == 2 ? 128 : 108)
        return HStack(spacing: -size * 0.18) {
            ForEach(ids, id: \.self) { id in
                MemberAvatar(memberID: id, name: story.names[id] ?? "", size: size)
                    .overlay(Circle().strokeBorder(Theme.gold, lineWidth: 4))
            }
        }
        .accessibilityHidden(true)
    }

    private func onTheHook(_ hook: (headline: String, detail: String?)) -> some View {
        var losers = Array((story.recap.stake?.onTheHook ?? []).prefix(3))
        // Everyone tied: it's on all of them, nobody to point at.
        if let stake = story.recap.stake, ReelCopy.everyoneWithClassesTied(stake) { losers = [] }
        return HStack(spacing: 12) {
            if !losers.isEmpty {
                HStack(spacing: -16) {
                    ForEach(losers, id: \.self) { id in
                        MemberAvatar(memberID: id, name: story.names[id] ?? "", size: 44)
                            .overlay(Circle().strokeBorder(Printed.dark(.bar), lineWidth: losers.count > 1 ? 2 : 0))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(hook.headline)
                    .font(.figtree(.callout, .semibold))
                    .foregroundStyle(Printed.dark(.ink))
                if let detail = hook.detail {
                    Text(detail)
                        .font(.figtree(.footnote))
                        .foregroundStyle(Printed.dark(.inkSoft))
                        .lineLimit(3)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .padding(.vertical, 10)
        .padding(.leading, losers.isEmpty ? 20 : 10)
        .padding(.trailing, 20)
        .background(Printed.dark(.bar), in: RoundedRectangle(cornerRadius: 32))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Confetti

/// Falling confetti for a few seconds. Under Reduce Motion it draws nothing (things fade in instead).
struct ConfettiLayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var isOver = false

    private static let colors: [Color] = [Theme.accent, Theme.gold, BadgeTone.earlyBird.fill,
                                          BadgeTone.gettingBetter.fill, .white]
    private static let count = 90
    private static let duration: TimeInterval = 4.5

    var body: some View {
        if !reduceMotion && !isOver {
            TimelineView(.animation) { context in
                Canvas { gc, size in
                    let t = context.date.timeIntervalSince(start)
                    guard t < Self.duration + 1 else { return }
                    for i in 0..<Self.count {
                        let delay = Self.random(i, 1) * 1.2
                        let local = t - delay
                        guard local > 0 else { continue }
                        let speed = 160 + Self.random(i, 2) * 220
                        let y = -20 + local * speed
                        guard y < size.height + 20 else { continue }
                        let x = Self.random(i, 3) * size.width + sin(local * 2.5 + Double(i)) * 18
                        let angle = local * (2 + Self.random(i, 4) * 4)
                        let rect = CGRect(x: -4, y: -6, width: 8, height: 12)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                            .applying(CGAffineTransform(rotationAngle: angle))
                            .applying(CGAffineTransform(translationX: x, y: y))
                        let fade = max(0, min(1, (Self.duration + 1 - t)))
                        gc.fill(path, with: .color(Self.colors[i % Self.colors.count].opacity(fade)))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                try? await Task.sleep(for: .seconds(Self.duration + 1))
                isOver = true
            }
        }
    }

    /// Deterministic pseudo-random in [0, 1).
    private static func random(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i * 7919 + k * 104_729)) * 43_758.5453
        return v - v.rounded(.down)
    }
}
