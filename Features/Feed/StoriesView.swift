import SwiftUI
import ClassDomain
import ClassSync

/// Stories (`docs/design/calm/story-dark.jpg`): the photo, who took it, what they wrote, and a row to react and
/// comment. A song is a small note until it's tapped. One friend after another, unseen first. Tap the right
/// side for next, the left for back; nothing moves on its own. It covers the whole screen and looks the
/// same in light and dark. A photo I looked at (`StoryLook`) is marked as seen on this phone. Only a tap changes the photo,
/// a sideways swipe does nothing, and dragging it down closes it (`Swiping`).
struct StoriesView: View {
    let request: TabRouter.StoriesRequest
    /// It has come to rest on the screen. Until then (on its way up) nothing counts as
    /// watched and nothing is asked for but the picture.
    var isUp: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whose photos; nil: all my Crews. Changes when I go on to another Crew at the end.
    @State private var crewID: String?
    /// The photos of the Stories before these, since they opened (`StoryPhoto.id`).
    @State private var watched: Set<String> = []
    /// Fixed when it opens, so photos becoming seen don't reorder anyone.
    @State private var run: StoryRun
    @State private var commenting: StoryPhoto?
    @State private var hasSelfie = false
    /// My photo, while it asks whether to delete it.
    @State private var deleting: SocialModel.PhotoToDelete?
    /// Photos in several Crews: the Crew picked under Comments, by photo. The bar here goes with it.
    @State private var pickedCrews: [String: String] = [:]
    @State private var conversations = ConversationHolder()
    /// Where the name and class on the photo end; the selfie and the tapping start below.
    @State private var headerBottom: CGFloat = 0
    /// The last tap on the photo, and what was on before it.
    @State private var lastTap: (at: Date, before: StoryRun)?
    /// The song on the photo.
    @State private var clip = ClipControl()
    /// The note was tapped: the songs' names, their sound button and Apple Music show until Stories closes.
    @State private var showsSong = false
    @Environment(\.dynamicTypeSize) private var textSize

    init(request: TabRouter.StoriesRequest, isUp: Bool = true) {
        self.request = request
        self.isUp = isUp
        _crewID = State(initialValue: request.crewID)
        _run = State(initialValue: Self.makeRun(crewID: request.crewID, start: request.start))
    }

    private static func makeRun(crewID: String?, start: StoryRun.Start?) -> StoryRun {
        let now = Date()
        let all = CrewScreens.crews(now: now)
        let crews = Self.watched(crewID, among: all)
        return StoryRun(people: Stories.people(CrewScreens.photos(crews, among: all), seen: SeenPhotosStore.shared.seen, me: CrewScreens.myID),
                        start: start)
    }

    private static func watched(_ crewID: String?, among all: [CrewLook]) -> [CrewLook] {
        crewID.map { id in all.filter { $0.id == id } } ?? all
    }

    private var social: SocialModel { SocialModel.shared }
    private var swiping: Swiping { Swiping.shared }

    private func close() { swiping.closeStories() }

    /// The photo with the conversation of the Crew named on it.
    private func shown(_ photo: StoryPhoto) -> StoryPhoto {
        // Gone from the Crew picked under Comments: the one it opened in, which is then the one named.
        pickedCrews[photo.id].flatMap { CrewScreens.current(photo, in: $0) } ?? CrewScreens.current(photo, in: photo.crewID) ?? photo
    }

    var body: some View {
        let photo = run.current.map(shown)
        let waiting = Self.watched(crewID, among: CrewScreens.crews(now: .now)).filter { $0.snapshot == nil }.count
        ZStack {
            Color(uiColor: UIColor(hex: ThemeToken.background.hex.dark)).ignoresSafeArea()
            if let photo {
                playing(photo)
            } else {
                StoriesDone(crewID: crewID, watched: watched, isEmpty: run.people.isEmpty, isLoading: run.people.isEmpty && waiting > 0, close: close,
                            back: run.people.isEmpty ? nil : { go { $0.back() } }, watch: watch,
                            playRecap: playRecap)
            }
        }
        .foregroundStyle(.white)
        .accessibilityAction(.escape, close)
        .showsFeedback(.below(max(120, headerBottom)), isOn: isUp)   // under the bin and the ✕
        .environment(\.colorScheme, .dark)
        // A Crew's reactions and comments stay from its first photo until Stories closes.
        .onChange(of: isUp ? photo?.crewID : nil, initial: true) { _, id in conversations.hold(id) }
        .onDisappear {
            // Comments open over this without closing it.
            if TabRouter.shared.stories?.id != request.id {
                conversations.releaseAll()
                clip.end()
            }
        }
        .task(id: songTurn) { await playSong() }
        .onChange(of: commenting != nil || deleting != nil) { _, isCovered in clip.hold(.covered, isCovered) }
        .stopsSong(clip)
        // Opened before a Crew had loaded: its photos come in now.
        .onChange(of: waiting) { _, _ in
            if run.people.isEmpty { run = Self.makeRun(crewID: crewID, start: request.start) }
        }
        // Deleted, by me or by a friend, also while it's on screen: on to the next one. Without any photo: the first
        // that comes in.
        .onChange(of: CrewScreens.postIDs) { _, posts in
            run.follow(posts) { Self.makeRun(crewID: crewID, start: request.start) }
        }
        // Heard late, the photo can have taken the finger of a swipe for a tap: only the swipe counts.
        .onChange(of: swiping.dragEndedAt) { _, _ in
            if let tap = lastTap, Date.now.timeIntervalSince(tap.at) < 0.15 { run = tap.before }
            lastTap = nil
        }
        .deletePhotoQuestion($deleting, delete: delete)
        // Again from the start when it was dragged half way out and came back.
        .task(id: looking) {
            guard let id = looking else { return }
            // Not while the camera or another app covers it: then the time starts again.
            repeat { try? await Task.sleep(for: .seconds(StoryLook.enough)) }
                while !Task.isCancelled && (UIApplication.shared.applicationState != .active || ScreenCloser.isAnythingOpen)
            if !Task.isCancelled { looked(at: id, .onScreen(StoryLook.enough)) }
        }
        .onChange(of: commenting?.id) { _, id in
            if let id { looked(at: id, .acted) }
        }
        .fullScreenCover(item: $commenting) { photo in
            CommentsScreen(photo: run.photo(photo.id) ?? photo, in: photo.crewID, pick: { pickedCrews[photo.id] = $0 })
                .preferredColorScheme(.dark)   // as dark as Stories, on a light phone too
        }
    }

    /// The photo that is on the screen at rest. Nil: none, or a finger is moving Stories.
    private var looking: String? {
        isUp && TabRouter.shared.stories?.id == request.id && !swiping.isMovingTabs && !swiping.areStoriesOver
            ? run.current?.id : nil
    }

    private func looked(at id: String, _ look: StoryLook) {
        if look.counts { SeenPhotosStore.shared.mark(id) }
    }

    /// On to the next photo. The one I leave was looked at, once it's sure this was a tap and not a swipe.
    private func next() {
        let photo = run.current?.id
        tapped { $0.next() }
        guard let photo, let tap = lastTap, run.current?.id != photo else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            if lastTap?.at == tap.at || run.current?.id != photo { looked(at: photo, .acted) }
        }
    }

    /// A tap on the photo.
    private func tapped(_ move: (inout StoryRun) -> Void) {
        guard Date.now.timeIntervalSince(swiping.dragEndedAt) > 0.15, !swiping.isMovingTabs, !swiping.areStoriesOver else { return }
        lastTap = (at: .now, before: run)
        go(move)
    }

    /// Opened by the shell, like the one on Home: "See the Crew" then closes it and leaves Stories in one step.
    private func playRecap(_ recap: Recap) {
        if let id = social.selectedCrewID { RecapCenter.shared.open(RecapTurn.Card(crewID: id, recap: recap), fromStories: true) }
    }

    private func watch(_ next: Stories.NextCrew) {
        watched.formUnion(run.photoIDs)
        crewID = next.crewID
        run = Self.makeRun(crewID: next.crewID, start: next.start)
    }

    private func go(_ move: (inout StoryRun) -> Void) {
        var next = run
        move(&next)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : nil) { run = next }
    }

    private func delete(_ photo: SocialModel.PhotoToDelete) {
        Task {
            let message = await social.deletePhoto(photo.copies)
            Feedback.shared.result(of: message, done: "Photo deleted")
        }
    }

    // MARK: Its song

    private struct SongTurn: Equatable {
        /// False: these Stories aren't up (yet), or they are leaving.
        var isUp: Bool
        var photo: String?
    }

    private var songTurn: SongTurn {
        SongTurn(isUp: isUp && TabRouter.shared.stories?.id == request.id, photo: run.current?.id)
    }

    private func playSong() async {
        let turn = songTurn
        await clip.inStories(isUp: turn.isUp, photo: turn.photo, song: run.current?.item.song) {
            !swiping.isMovingTabs && !swiping.areStoriesOver
        }
    }

    // MARK: One photo

    /// `photo`: with the conversation shown. The picture itself always comes from the Crew it opened in, so
    /// it isn't downloaded again for another one.
    private func playing(_ photo: StoryPhoto) -> some View {
        let picture = run.current ?? photo
        let selfie = SelfieSpot(height: 107, top: max(146, headerBottom + 8))
        return ZStack(alignment: .top) {
            SharedPhotoView(photoID: picture.photoID, label: CrewScreens.label(photo), crewID: picture.crewID, crop: .story,
                            badge: SharedPhotoView.Sticker(photo.item, size: 128, selfie: hasSelfie ? selfie : nil, top: headerBottom, bottom: 104),
                            sharpUpTo: SharedPhotoView.fullScreen)
                .id(photo.id)
                .transition(.opacity)
            tapZones
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    StoryProgress(run: run)
                        .padding(.top, 52)
                    header(photo)
                        .padding(.top, 8)
                    if showsSong, let song = picture.item.song {
                        SongRow(song: song, button: clip.button(for: Clip(song), .stories, on: picture.id), tapSound: { clip.tap() })
                            .padding(.top, textSize.isAccessibilitySize ? 10 : 2)
                            .id(picture.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
                .onHeight { headerBottom = $0 }
                .photoScrim(.top, fade: 72, atEdge: 0.62)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 14) {
                    if let caption = photo.caption { words(caption) }
                    bar(photo)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 34)
                .photoScrim(.bottom, fade: 160)
            }
            PhotoSelfie(photoID: picture.photoID, crewID: picture.crewID, height: selfie.height, onLoad: { hasSelfie = $0 })
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, selfie.top)
                .padding(.trailing, selfie.trailing)
                .allowsHitTesting(false)
        }
        .clipped()
        .ignoresSafeArea()
    }

    private var tapZones: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Button { tapped { $0.back() } } label: { Color.clear.contentShape(Rectangle()) }
                    .frame(width: geo.size.width * 0.33)
                    .accessibilityLabel("Previous photo")
                    .accessibilityIdentifier("stories.back")
                Button { next() } label: { Color.clear.contentShape(Rectangle()) }
                    .accessibilityLabel("Next photo")
                    .accessibilityIdentifier("stories.next")
            }
        }
        .buttonStyle(.plain)
        .padding(.top, max(146, headerBottom))
    }

    private func header(_ photo: StoryPhoto) -> some View {
        HStack(spacing: 10) {
            MemberAvatar(memberID: photo.memberID, name: CrewScreens.name(photo.memberID), size: 38)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            VStack(alignment: .leading, spacing: 0) {
                Text(CrewScreens.name(photo.memberID)).titleFont(size: 17, relativeTo: .headline)
                Text(from(photo))
                    .font(.figtree(.caption))
                    .foregroundStyle(PhotoText.soft)
                    .lineLimit(textSize.isAccessibilitySize ? 4 : 2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let song = photo.item.song {
                Button { showsSong.toggle() } label: {
                    Image(systemName: "music.note")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Song: \(song.spoken)")
                .accessibilityHint(showsSong ? "Hides its sound button" : "Shows its sound button and Apple Music")
                .accessibilityIdentifier("song.note")
            }
            if photo.memberID == CrewScreens.myID, let mine = social.photoToDelete(story: photo) {
                Button { deleting = mine } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Delete photo")
                .accessibilityIdentifier("stories.delete")
            }
            Button(action: close) {
                SVGIcon.close.stroked(size: 20, lineWidth: 2.2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("stories.close")
        }
    }

    /// "BIO, 4 min ago", with the Crew when I have several.
    private func from(_ photo: StoryPhoto) -> String {
        let taken = "\(CrewScreens.label(photo)), \(CrewCopy.ago(photo.createdAt, now: .now, style: .medium))"
        return social.crewChoices.count > 1 ? "\(taken), \(CrewScreens.crewName(photo.crewID))" : taken
    }

    private func words(_ caption: String) -> some View {
        Text(caption)
            .titleFont(size: 26, relativeTo: .title)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .allowsHitTesting(false)
            .accessibilityIdentifier("feed.caption")
    }

    // MARK: Comment and react

    private func bar(_ photo: StoryPhoto) -> some View {
        HStack(spacing: 4) {
            ForEach(["🔥", "😂"], id: \.self) { emoji in
                reaction(emoji, photo: photo)
            }
            comments(photo)
            Spacer(minLength: 0)
        }
        // Three buttons side by side: bigger than this they no longer fit a small phone.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// "3 comments"; the comments say who reacted, too.
    private func comments(_ photo: StoryPhoto) -> some View {
        let isMine = photo.memberID == CrewScreens.myID
        let commented = social.crewSnapshots[photo.crewID].flatMap { snap in
            CrewScreens.myID.flatMap { snap.myComment(on: photo.item.id, by: $0) }
        } != nil
        let count = CrewScreens.conversationsLoaded(photo.crewID) ? CrewScreens.entry(photo)?.messageCount ?? 0 : 0
        let words = count > 0 ? "\(count) \(count == 1 ? "comment" : "comments")" : (isMine ? "Comments" : "Comment")
        let action = isMine ? "See the comments" : (commented ? "You’ve commented" : "Comment on \(CrewScreens.name(photo.memberID))’s photo")
        return Button { commenting = photo } label: {
            HStack(spacing: 8) {
                Image(systemName: commented ? "bubble.left.fill" : "bubble.left").font(.system(size: 19, weight: .medium))
                Text(words)
                    .font(.figtree(size: 17, .semibold, relativeTo: .body))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(count > 0 ? "\(action), \(words)" : action)
        .accessibilityIdentifier("feed.comments")
    }

    private func reaction(_ emoji: String, photo: StoryPhoto) -> some View {
        let entry = CrewScreens.entry(photo)
        let loaded = CrewScreens.conversationsLoaded(photo.crewID)
        let mark = entry?.reactions.first { $0.emoji == emoji }
        let isMine = CrewScreens.myID.map { mark?.includes($0) ?? false } ?? false
        let count = loaded ? mark?.count ?? 0 : 0
        return Button {
            guard let entry else { return }
            looked(at: photo.id, .acted)
            Haptics.tap()
            Task {
                let message = await social.toggleReaction(emoji, on: entry, in: photo.crewID)
                if let message { Feedback.shared.problem(message) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(emoji).font(.system(size: 23))
                if count > 0 {
                    Text("\(count)").font(.figtree(size: 17, .semibold, relativeTo: .body)).monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 48, minHeight: 48)
            .background(isMine ? Color.white.opacity(0.22) : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isMine ? .white : .clear, lineWidth: 2))
            .animation(.snappy(duration: 0.25), value: isMine)
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(!loaded)
        .opacity(loaded ? 1 : 0.5)
        .accessibilityLabel(emoji == "🔥" ? "React with fire" : "React with laughing")
        .accessibilityValue(count > 0 ? "\(count)" : "")
        .accessibilityIdentifier("feed.react.\(emoji)")
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }
}

/// Stories over the tab they were opened from: on their way up, or down again under the finger. Smaller, rounded,
/// with the tab showing behind them. With Reduce Motion they fade.
struct HangsOverItsTab: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let part = Swiping.shared.storiesDrop ?? 0, height = Swiping.shared.height
        let down = reduceMotion ? 0 : part * height
        content
            .mask { RoundedRectangle(cornerRadius: min(44, down), style: .continuous).ignoresSafeArea() }
            .scaleEffect(reduceMotion ? 1 : 1 - 0.1 * part)
            .offset(y: down)
            .background { Color.black.opacity(0.6 * (1 - part)).ignoresSafeArea() }
            .opacity(reduceMotion ? 1 - part : 1)
    }
}

/// Along the top: a line per photo, grouped by friend, with the friend's picture under their first one.
/// It shows where I am; it doesn't count down.
private struct StoryProgress: View {
    var run: StoryRun

    /// More people than this and the pictures would touch.
    private static let mostPeople = 6

    var body: some View {
        let range = Stories.window(count: run.people.count, around: run.personIndex, limit: Self.mostPeople)
        Shares(weights: range.map { run.people[$0].photos.count }) {
            ForEach(Array(range), id: \.self) { i in
                person(run.people[i], index: i)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Friend \(run.personIndex + 1) of \(run.people.count), photo \(run.photoIndex + 1) of \(run.person?.photos.count ?? 1)")
    }

    private func person(_ p: StoryPerson, index i: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                ForEach(p.photos.indices, id: \.self) { k in
                    let done = i < run.personIndex || (i == run.personIndex && k <= run.photoIndex)
                    Capsule().fill(.white.opacity(done ? 1 : 0.35)).frame(height: 4)
                }
            }
            MemberAvatar(memberID: p.memberID, name: "", size: 22)
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
                .opacity(i == run.personIndex ? 1 : 0.55)
        }
    }
}

/// Side by side, each as wide as its share, never narrower than a picture.
private struct Shares: Layout {
    var weights: [Int]
    var spacing: CGFloat = 6
    var minimum: CGFloat = 22

    private func widths(total: CGFloat) -> [CGFloat] {
        let sum = CGFloat(max(1, weights.reduce(0, +)))
        let room = max(0, total - spacing * CGFloat(max(0, weights.count - 1)))
        let shares = weights.map { room * CGFloat($0) / sum }
        guard shares.contains(where: { $0 < minimum }) else { return shares }
        let rest = max(0, room - minimum * CGFloat(weights.count))
        return weights.map { minimum + rest * CGFloat($0) / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 300
        let height = zip(subviews, widths(total: total)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(total: bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

/// After the last photo, or when nobody has posted: one sentence and what's next.
struct StoriesDone: View {
    var crewID: String?
    /// The photos of the Stories before these (`StoryPhoto.id`).
    var watched: Set<String> = []
    var isEmpty: Bool
    /// Nothing yet, but a Crew is still on its way.
    var isLoading = false
    var close: () -> Void
    /// To the photo I came from; nil when there was none.
    var back: (() -> Void)?
    var watch: (Stories.NextCrew) -> Void
    var playRecap: (Recap) -> Void

    var body: some View {
        let now = Date()
        let crews = CrewScreens.crews(now: now).map(\.weekPhotos)
        let next = Stories.nextCrew(after: crewID, watched: watched, crews: crews, seen: SeenPhotosStore.shared.seen, me: CrewScreens.myID)
        let recap = lastWeek(now: now)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let back {
                    Button(action: back) {
                        HStack(spacing: 6) {
                            SVGIcon.chevronLeft.stroked(size: 20, lineWidth: 2.2)
                            Text("Last photo").font(.figtree(size: 16, .semibold, relativeTo: .callout))
                        }
                        .foregroundStyle(.white)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Back to the last photo")
                    .accessibilityIdentifier("stories.back")
                    .padding(.leading, -6)
                    .padding(.bottom, -8)
                }
                HStack(alignment: .top) {
                    Text(sentence(crews)).font(.figtree(size: 16, relativeTo: .callout)).foregroundStyle(Theme.inkMute)
                        .padding(.top, 11)
                    Spacer(minLength: 8)
                    Button(action: close) {
                        SVGIcon.close.stroked(size: 20, lineWidth: 2.2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Close")
                }
                if let next {
                    let name = CrewScreens.crewName(next.crewID)
                    Button { watch(next) } label: { nextCard(next, name: name, now: now) }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("\(name), \(spoken(next.reason))")
                    Button("Watch \(name)") { watch(next) }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if let recap {
                    Button("Play last week’s recap") { playRecap(recap) }
                        .buttonStyle(PillButtonStyle(fill: Theme.bar, text: Theme.ink))
                }
                Button("Back to \(TabRouter.shared.tab == .home ? "Home" : (TabRouter.shared.tab == .board ? "Crew" : "Me"))", action: close)
                    .buttonStyle(PillButtonStyle(fill: next == nil && recap == nil ? Theme.raised : .clear, text: Theme.ink))
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 34)
        }
        .coveredStatusBar(Printed.dark(.background))
        .environment(\.colorScheme, .dark)
    }

    private func sentence(_ crews: [Stories.CrewPhotos]) -> String {
        if isLoading { return "Getting your Crews’ photos…" }
        if isEmpty, let crewID, !Stories.nobodyPosted(crews) { return "No photos in \(CrewScreens.crewName(crewID)) yet this week." }
        if isEmpty { return "No photos yet this week. They show up here when someone posts from class." }
        return crewID.map { "You’ve seen everything from \(CrewScreens.crewName($0))." } ?? "You’ve seen everything from this week."
    }

    /// Only the Crew on screen has last week loaded.
    private func lastWeek(now: Date) -> Recap? {
        let social = SocialModel.shared
        guard !DataFlags.showsExamples, crewID == nil || crewID == social.selectedCrewID else { return nil }
        let week = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        return social.recap(.week, containing: week.start, at: now).flatMap { $0.hasActivity ? $0 : nil }
    }

    private func spoken(_ reason: Stories.NextCrew.Reason) -> String {
        switch reason {
        case .new(let count): return "\(count) new"
        case .mine(let count): return count == 1 ? "Your photo is here" : "Your photos are here"
        case .photos(let count): return "\(count) \(count == 1 ? "photo" : "photos") this week"
        }
    }

    /// "3 new from Jo, Sam"; without anything new, why it's offered.
    private func line(_ next: Stories.NextCrew, now: Date) -> String {
        guard case .new = next.reason, let crew = CrewScreens.crew(next.crewID, now: now) else { return spoken(next.reason) }
        let people = Stories.people(crew.photos, seen: SeenPhotosStore.shared.seen, me: CrewScreens.myID)
            .filter(\.hasUnseen).map { crew.memberName($0.memberID) }
        let names = people.count > 3 ? "\(people.prefix(2).joined(separator: ", ")) and \(people.count - 2) more"
            : people.joined(separator: ", ")
        return "\(spoken(next.reason)) from \(names)"
    }

    private func nextCard(_ next: Stories.NextCrew, name: String, now: Date) -> some View {
        let photo = next.photo
        return VStack(alignment: .leading, spacing: 4) {
            Text(name).titleFont(size: 32, relativeTo: .title)
            Text(line(next, now: now)).font(.figtree(.footnote))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .photoScrim(.bottom, fade: 80)
        .frame(maxWidth: .infinity, minHeight: 380, alignment: .bottomLeading)
        .background {
            SharedPhotoView(photoID: photo.photoID, label: CrewScreens.label(photo), crewID: next.crewID, crop: .home,
                            sharpUpTo: SharedPhotoView.fullScreen)
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

extension CrewLook {
    /// For what Stories offer next, on their last page and on Home. Not loaded is never "none".
    var weekPhotos: Stories.CrewPhotos { Stories.CrewPhotos(crewID: id, photos: snapshot == nil ? nil : photos) }
}
