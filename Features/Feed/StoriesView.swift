import SwiftUI
import ClassDomain
import ClassSync

/// Stories (`docs/design/screens/02-stories.jpg`): one friend after another, unseen first. Tap the right
/// side for next, the left for back; nothing moves on its own. It covers the whole screen and looks the
/// same in light and dark. Watching a photo marks it as seen on this phone. Dragging it down closes it, and a
/// sideways swipe goes to the next or the last photo.
struct StoriesView: View {
    let request: TabRouter.StoriesRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whose photos; nil: all my Crews. Changes when I go on to another Crew at the end.
    @State private var crewID: String?
    /// Fixed when it opens, so photos becoming seen don't reorder anyone.
    @State private var run: StoryRun
    @State private var commenting: StoryPhoto?
    @State private var recap: ShownRecap?
    @State private var hasSelfie = false
    /// My photo, while it asks whether to delete it.
    @State private var deleting: SocialModel.PhotoToDelete?
    /// Photos in several Crews: the Crew picked under Comments, by photo. The bar here goes with it.
    @State private var pickedCrews: [String: String] = [:]
    @State private var conversations = ConversationHolder()
    /// Where the name and class on the photo end; the selfie and the tapping start below.
    @State private var headerBottom: CGFloat = 0
    /// How far it's dragged down.
    @State private var dropped: CGFloat = 0
    @State private var dragsDown = false
    /// When the last drag let go: what's under the finger then wasn't tapped.
    @State private var draggedAt = Date.distantPast
    /// The last tap on the photo, and what was on before it.
    @State private var lastTap: (at: Date, before: StoryRun)?
    @State private var height: CGFloat = 800
    @Environment(\.dynamicTypeSize) private var textSize

    init(request: TabRouter.StoriesRequest) {
        self.request = request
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
                StoriesDone(crewID: crewID, isEmpty: run.people.isEmpty, isLoading: run.people.isEmpty && waiting > 0, close: { dismiss() },
                            back: run.people.isEmpty ? nil : { go { $0.back() } }, watch: watch,
                            playRecap: { recap = ShownRecap(recap: $0) })
            }
        }
        .foregroundStyle(.white)
        .modifier(FollowsTheFinger(dropped: dropped, height: height))
        .background { PanWatcher(begins: dragBegins, moves: { if dragsDown { dropped = CloseDrag.offset(finger: $0.y) } }, ends: dragEnds) }
        .onHeight { height = max(1, $0) }
        .accessibilityAction(.escape) { dismiss() }
        .task {
            // Once it has slid in, the tab behind it goes, until it's dragged or closed.
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled, !dragsDown { Swiping.shared.storiesFill(request.id) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            // The finger's end may never come.
            dragsDown = false
            dropped = 0
            Swiping.shared.storiesFill(request.id)
        }
        .showsFeedback(.below(max(120, headerBottom)))   // under the bin and the ✕
        .preferredColorScheme(.dark)
        // A Crew's reactions and comments stay from its first photo until Stories closes.
        .onChange(of: photo?.crewID, initial: true) { _, id in conversations.hold(id) }
        .onDisappear {
            // Comments and the recap open over this without closing it.
            if TabRouter.shared.stories?.id != request.id { conversations.releaseAll() }
        }
        // Opened before a Crew had loaded: its photos come in now.
        .onChange(of: waiting) { _, _ in
            if run.people.isEmpty { run = Self.makeRun(crewID: crewID, start: request.start) }
        }
        // Deleted, by me or by a friend, also while it's on screen: on to the next one.
        .onChange(of: CrewScreens.postIDs) { _, posts in run.keep(in: posts) }
        .deletePhotoQuestion($deleting, delete: delete)
        .onChange(of: run.current?.id, initial: true) { _, id in
            if let id { SeenPhotosStore.shared.mark(id) }
        }
        .fullScreenCover(item: $commenting) { photo in
            CommentsScreen(photo: run.photo(photo.id) ?? photo, in: photo.crewID, pick: { pickedCrews[photo.id] = $0 })
        }
        .background {
            Color.clear.fullScreenCover(item: $recap) { shown in
                RecapScreen(recap: shown.recap, onClose: { close(shown) }, onSeeBoard: {
                    close(shown)
                    TabRouter.shared.openBoard()
                })
            }
        }
    }

    // MARK: Dragging

    private func dragBegins(_ start: PanStart) -> Bool {
        dragsDown = start.isDown && !start.isOnScrolledList
        if dragsDown { Swiping.shared.storiesMove() }
        return dragsDown || (start.isSideways && !start.isOnSidewaysScroller)
    }

    private func dragEnds(_ moved: CGPoint, speed: CGPoint?) {
        draggedAt = .now
        guard dragsDown else {
            guard let speed else { return }
            let step = PageStep(finger: moved.x)
            if PageDrag(step: step, hasPage: true).lands(finger: moved.x, speed: speed.x, width: 160) {
                // Heard late, the photo can have taken the same finger for a tap: only the swipe counts.
                if let tap = lastTap, Date.now.timeIntervalSince(tap.at) < 0.15 { run = tap.before }
                lastTap = nil
                if step == .next { go { $0.next() } } else { go { $0.back() } }
            }
            return
        }
        if let speed, CloseDrag.closes(finger: moved.y, speed: speed.y) {
            withAnimation(.easeOut(duration: 0.2)) { dropped = height * 1.1 } completion: {
                // It's already off the screen: no second slide.
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { dismiss() }
            }
        } else {
            withAnimation(reduceMotion ? .linear(duration: 0.1) : .snappy(duration: 0.25)) { dropped = 0 } completion: {
                if dropped == 0, !dragsDown { Swiping.shared.storiesFill(request.id) }
            }
            dragsDown = false
        }
    }

    /// A tap on the photo.
    private func tapped(_ move: (inout StoryRun) -> Void) {
        guard Date.now.timeIntervalSince(draggedAt) > 0.15, dropped == 0 else { return }
        lastTap = (at: .now, before: run)
        go(move)
    }

    /// Watched here is watched: Home doesn't offer it again.
    private func close(_ shown: ShownRecap) {
        if let id = social.selectedCrewID { RecapCenter.shared.watched(RecapTurn.Card(crewID: id, recap: shown.recap)) }
        recap = nil
    }

    private func watch(_ id: String) {
        crewID = id
        run = Self.makeRun(crewID: id, start: nil)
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

    // MARK: One photo

    /// `photo`: with the conversation shown. The picture itself always comes from the Crew it opened in, so
    /// it isn't downloaded again for another one.
    private func playing(_ photo: StoryPhoto) -> some View {
        let picture = run.current ?? photo
        let selfie = SelfieSpot(height: 107, top: max(146, headerBottom + 8))
        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                SharedPhotoView(photoID: picture.photoID, label: CrewScreens.label(photo), crewID: picture.crewID, crop: .story,
                                badge: SharedPhotoView.Sticker(photo.item, size: 128, selfie: hasSelfie ? selfie : nil, top: headerBottom),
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
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
                    .onHeight { headerBottom = $0 }
                    .photoScrim(.top, fade: 72, atEdge: 0.62)
                    Spacer(minLength: 0)
                    caption(photo)
                        .padding(.horizontal, 14)
                        .photoScrim(.bottom, fade: 160)
                }
                PhotoSelfie(photoID: picture.photoID, crewID: picture.crewID, height: selfie.height, onLoad: { hasSelfie = $0 })
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, selfie.top)
                    .padding(.trailing, selfie.trailing)
                    .allowsHitTesting(false)
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
            bar(photo)
        }
        .ignoresSafeArea()
    }

    private var tapZones: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Button { tapped { $0.back() } } label: { Color.clear.contentShape(Rectangle()) }
                    .frame(width: geo.size.width * 0.33)
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("stories.back")
                Button { tapped { $0.next() } } label: { Color.clear.contentShape(Rectangle()) }
                    .accessibilityLabel("Next")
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
                Text("\(CrewScreens.label(photo)) at \(CrewCopy.time(photo.createdAt)) · \(CrewScreens.crewName(photo.crewID))")
                    .font(.figtree(.caption))
                    .foregroundStyle(PhotoText.soft)
                    .lineLimit(textSize.isAccessibilitySize ? 4 : 2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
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
            Button { dismiss() } label: {
                SVGIcon.close.stroked(size: 20, lineWidth: 2.2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("stories.close")
        }
    }

    private func caption(_ photo: StoryPhoto) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let caption = photo.caption {
                Text(caption)
                    .titleFont(size: 26, relativeTo: .title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(facts(photo))
                .font(.figtree(.footnote))
                .foregroundStyle(PhotoText.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 22)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feed.caption")
    }

    /// "9 of 9 this week · #1 · 🔥 Sam, Ria · 3 comments"
    private func facts(_ photo: StoryPhoto) -> String {
        var parts: [String] = []
        if let crew = CrewScreens.crew(photo.crewID, now: .now),
           let entry = crew.board.first(where: { $0.memberID == photo.memberID }), entry.score.countedCount > 0 {
            parts.append("\(entry.score.attendedCount) of \(entry.score.countedCount) this week")
            parts.append("#\(entry.rank)")
        }
        guard CrewScreens.conversationsLoaded(photo.crewID), let entry = CrewScreens.entry(photo) else {
            return parts.joined(separator: " · ")
        }
        if let top = entry.reactions.max(by: { $0.count < $1.count }) {
            let names = top.memberIDs.prefix(2).map { CrewScreens.name($0) }.joined(separator: ", ")
            let others = entry.reactions.reduce(0) { $0 + $1.count } - min(2, top.count)
            parts.append("\(top.emoji) \(names)" + (others > 0 ? " +\(others)" : ""))
        } else {
            parts.append("No reactions yet")
        }
        if entry.messageCount > 0 { parts.append("\(entry.messageCount) \(entry.messageCount == 1 ? "comment" : "comments")") }
        return parts.joined(separator: " · ")
    }

    // MARK: Comment and react

    private func bar(_ photo: StoryPhoto) -> some View {
        let isMine = photo.memberID == CrewScreens.myID
        let commented = social.crewSnapshots[photo.crewID].flatMap { snap in
            CrewScreens.myID.flatMap { snap.myComment(on: photo.item.id, by: $0) }
        } != nil
        let words = isMine ? "See the comments" : (commented ? "You’ve commented" : "Comment on \(CrewScreens.name(photo.memberID))’s photo")
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button { commenting = photo } label: {
                    Text(words)
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 18)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .background(Theme.bar, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("feed.comments")
                ForEach(["🔥", "😂"], id: \.self) { emoji in
                    reaction(emoji, photo: photo)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .padding(.bottom, 34)
        .environment(\.colorScheme, .dark)
    }

    private func reaction(_ emoji: String, photo: StoryPhoto) -> some View {
        let entry = CrewScreens.entry(photo)
        let loaded = CrewScreens.conversationsLoaded(photo.crewID)
        let isMine = CrewScreens.myID.map { me in
            entry?.reactions.first { $0.emoji == emoji }?.includes(me) ?? false
        } ?? false
        return Button {
            guard let entry else { return }
            Haptics.tap()
            Task {
                let message = await social.toggleReaction(emoji, on: entry, in: photo.crewID)
                if let message { Feedback.shared.problem(message) }
            }
        } label: {
            Text(emoji)
                .font(.system(size: 21))
                .frame(width: 52, height: 52)
                .background(isMine ? Theme.raised : Theme.bar, in: Circle())
                .overlay(Circle().strokeBorder(isMine ? Theme.accentLine : .clear, lineWidth: 2))
                .scaleEffect(isMine && !reduceMotion ? 1.08 : 1)
                .animation(.snappy(duration: 0.25), value: isMine)
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .disabled(!loaded)
        .opacity(loaded ? 1 : 0.5)
        .accessibilityLabel(emoji == "🔥" ? "React with fire" : "React with laughing")
        .accessibilityIdentifier("feed.react.\(emoji)")
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }
}

/// Stories on their way down: smaller, rounded, with the tab they were opened from showing behind them.
private struct FollowsTheFinger: ViewModifier {
    var dropped: CGFloat
    var height: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let part = min(1, dropped / height)
        content
            .mask { RoundedRectangle(cornerRadius: min(44, dropped), style: .continuous).ignoresSafeArea() }
            .scaleEffect(reduceMotion ? 1 : 1 - 0.1 * part)
            .offset(y: dropped)
            .background { Color.black.opacity(0.6 * (1 - part)).ignoresSafeArea() }
            .presentationBackground(.clear)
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
    var isEmpty: Bool
    /// Nothing yet, but a Crew is still on its way.
    var isLoading = false
    var close: () -> Void
    /// To the photo I came from; nil when there was none.
    var back: (() -> Void)?
    var watch: (String) -> Void
    var playRecap: (Recap) -> Void

    var body: some View {
        let now = Date()
        let next = CrewScreens.crews(now: now).first { $0.id != crewID && $0.unseen > 0 }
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
                    Text(sentence).font(.figtree(size: 16, relativeTo: .callout)).foregroundStyle(Theme.inkMute)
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
                if let next, let photo = next.photos.first {
                    Button { watch(next.id) } label: { nextCard(next, photo: photo) }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("\(next.name), \(next.unseen) new")
                    Button("Watch \(next.name)") { watch(next.id) }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if let recap {
                    Button("Play last week’s recap") { playRecap(recap) }
                        .buttonStyle(PillButtonStyle(fill: Theme.bar, text: Theme.ink))
                }
                Button("Back to \(TabRouter.shared.tab == .home ? "Home" : (TabRouter.shared.tab == .board ? "the board" : "Me"))", action: close)
                    .buttonStyle(PillButtonStyle(fill: next == nil && recap == nil ? Theme.raised : .clear, text: Theme.ink))
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 34)
        }
        .coveredStatusBar(Printed.dark(.background))
        .environment(\.colorScheme, .dark)
    }

    private var sentence: String {
        if isLoading { return "Getting your Crews’ photos…" }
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

    private func nextCard(_ crew: CrewLook, photo: StoryPhoto) -> some View {
        let people = Stories.people(crew.photos, seen: SeenPhotosStore.shared.seen, me: CrewScreens.myID)
            .filter(\.hasUnseen).map { crew.memberName($0.memberID) }
        let names = people.count > 3 ? "\(people.prefix(2).joined(separator: ", ")) and \(people.count - 2) more"
            : people.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 4) {
            Text(crew.name).titleFont(size: 32, relativeTo: .title)
            Text("\(crew.unseen) new from \(names)").font(.figtree(.footnote))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .photoScrim(.bottom, fade: 80)
        .frame(maxWidth: .infinity, minHeight: 380, alignment: .bottomLeading)
        .background {
            SharedPhotoView(photoID: photo.photoID, label: CrewScreens.label(photo), crewID: crew.id, crop: .home,
                            sharpUpTo: SharedPhotoView.fullScreen)
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}
