import SwiftUI
import ClassDomain
import ClassSync

/// Home (`docs/design/screens/01-home*.jpg`): the newest unseen photo on top with the Crew names on it,
/// friends' pictures, and one card per Crew with my rank and the gap. A cancelled class asks for a
/// vote on a small card.
struct HomeTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    @State private var showCrewList = false
    @State private var joining = false
    /// Vote cards I answered since Home came up: they say so until I leave.
    @State private var answered: Set<String> = []
    /// Where the Crew names on the photo end (they grow with the text size).
    @State private var namesBottom: CGFloat = 0
    @State private var topPhoto = PhotoUnderStatusBar.atRest

    private var router: TabRouter { TabRouter.shared }
    private var social: SocialModel { SocialModel.shared }
    private var recaps: RecapCenter { RecapCenter.shared }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: isOnScreen ? 30 : 3600)) { context in
                content(now: context.date)
            }
            .background(Theme.background)
            .coveredStatusBar(over: topPhoto)
            .toolbar(.hidden, for: .navigationBar)
            .clearsTabBar()
            .navigationDestination(for: FriendRoute.self) { FriendPageView(route: $0) }
            .navigationDestination(isPresented: $joining) { CircleView() }
        }
        .fullScreenCover(item: Binding(get: { recaps.turn.open.map { ShownRecap(recap: $0.card.recap) } },
                                       set: { if $0 == nil { recaps.interrupted() } })) { shown in
            RecapScreen(recap: shown.recap,
                        onClose: { recaps.close() },
                        onSeeBoard: {
                            recaps.close()
                            router.openBoard()
                        })
                .onAppear { recaps.cameUp() }
        }
        .onChange(of: router.tab) { _, _ in answered = [] }
        .onDisappear { answered = [] }   // out of the window it may not hear of the tab any more
        .onChange(of: router.homeCrewID) { _, _ in answered = [] }
    }

    // MARK: Content

    private func content(now: Date) -> some View {
        let crews = CrewScreens.crews(now: now)
        // With one Crew there is nothing to pick: its card is the wide one.
        let picked = crews.first { $0.id == router.homeCrewID } ?? (crews.count == 1 ? crews.first : nil)
        let shown = picked.map { [$0] } ?? crews
        let photos = CrewScreens.photos(shown, among: crews)
        let top = HomeTop.decide(crews: shown, photos: photos, recap: waitingRecap(now: now), seen: SeenPhotosStore.shared.seen,
                                 me: CrewScreens.myID, now: now, calendar: social.calendar, preview: FakePreview.home)
        return ScrollView {
            VStack(spacing: 0) {
                HomeHeader(top: top, crews: crews, picked: picked, now: now,
                           openRecap: { recaps.open($0) }, join: { joining = true })
                    .environment(\.crewNamesBottom, crews.count > 1 ? namesBottom : 0)
                    .overlay(alignment: .top) {
                        if crews.count > 1 {
                            CrewStrip(items: stripItems(crews), selected: router.homeCrewID, pick: { router.pickOnHome($0) },
                                      openList: { showCrewList = true })
                                .padding(.top, 48)
                                .onHeight { namesBottom = $0 }
                        }
                    }
                    .tellsStatusBar($topPhoto)
                VStack(spacing: 16) {
                    if AppDataModel.shared.showsExamples { ExamplesLine { joining = true } }
                    if !HealthCheck.current.isEmpty {
                        HealthBanner(problems: HealthCheck.current)
                            .padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                    ForEach(shown) { crew in
                        VoteCards(crew: crew, now: now, answered: $answered)
                    }
                    FriendsRow(crews: shown, photos: photos, isPicked: picked != nil)
                    CrewCards(crews: shown, isPicked: picked != nil)
                    SystemPostLine(crews: shown, now: now)
                    if social.isFake { FakeDataTag() }
                }
                .padding(.horizontal, 12)
                .padding(.top, 16)
                .padding(.bottom, 12)
            }
        }
        .ignoresSafeArea(edges: .top)
        .refreshable { await PullToRefresh.run() }
        .sheet(isPresented: $showCrewList) {
            CrewListSheet(crews: crews, showsAll: true, selected: router.homeCrewID, pick: { router.pickOnHome($0) })
        }
    }

    private func stripItems(_ crews: [CrewLook]) -> [CrewStrip.Item] {
        [CrewStrip.Item(crewID: nil, name: "All")]
            + crews.map { CrewStrip.Item(crewID: $0.id, name: $0.name, hasNew: $0.unseen > 0 && FakePreview.home != .caughtUp) }
    }

    private func waitingRecap(now: Date) -> RecapTurn.Card? {
        if let card = recaps.onHome(now: now) { return card }
        guard FakePreview.home == .recap, let id = social.selectedCrewID else { return nil }
        let week = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        return social.recap(.week, containing: week.start, at: now).map { RecapTurn.Card(crewID: id, recap: $0) }
    }
}

struct ShownRecap: Identifiable {
    var recap: Recap
    var id: String { "\(recap.period.rawValue)|\(recap.interval.start.timeIntervalSince1970)" }
}

/// For someone who has never been in a Crew: nobody on Home is real yet. Opens the page to join or start one.
struct ExamplesLine: View {
    var join: () -> Void

    var body: some View {
        Button(action: join) {
            HStack(spacing: 6) {
                Text("Example people, until you join or start a Crew")
                    .font(.figtree(.footnote, .semibold))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SVGIcon.chevronRight.stroked(size: 16, lineWidth: 2.2)
            }
            .foregroundStyle(Theme.accentLine)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .padding(.vertical, -8)
        .accessibilityIdentifier("home.examples")
    }
}

struct FakeDataTag: View {
    var body: some View {
        Text("FAKE DATA")
            .font(.figtree(.caption2, .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.raised, in: Capsule())
            .foregroundStyle(Theme.inkSoft)
            .accessibilityLabel("Showing fake data")
    }
}

// MARK: - Friends

/// A friend's page, opened from Home or the Board.
struct FriendRoute: Hashable {
    var memberID: String
    var crewID: String
}

/// Friends' pictures: an apricot ring for something new. Tapping one plays their photos, or opens
/// their page when they have none this week.
private struct FriendsRow: View {
    var crews: [CrewLook]
    var photos: [StoryPhoto]
    var isPicked: Bool

    private struct Friend: Identifiable {
        var id: String
        var crewID: String
        var name: String
        var hasPhotos: Bool
        var isNew: Bool
    }

    /// Six fit across, as drawn.
    private static let fitting = 6

    var body: some View {
        let list = friends()
        if list.count > Self.fitting {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(list) { cell($0).frame(width: 54) }
                }
                .padding(.horizontal, 20)
            }
            .background { SwipeZone() }
            .padding(.horizontal, -12)
        } else if !list.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                ForEach(list) { friend in
                    cell(friend).frame(width: isPicked ? 54 : nil).frame(maxWidth: isPicked ? 54 : .infinity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
        }
    }

    private func friends() -> [Friend] {
        let me = CrewScreens.myID
        let caughtUp = FakePreview.home == .caughtUp
        let withPhotos = Stories.people(photos, seen: SeenPhotosStore.shared.seen, me: me).filter { $0.memberID != me }
        var out = withPhotos.map { p in
            Friend(id: p.memberID, crewID: p.photos[0].crewID, name: SocialModel.shared.name(p.memberID), hasPhotos: true,
                   isNew: p.hasUnseen && !caughtUp)
        }
        var known = Set(out.map(\.id))
        for crew in crews {
            for entry in crew.board where entry.memberID != me {
                guard known.insert(entry.memberID).inserted else { continue }
                out.append(Friend(id: entry.memberID, crewID: crew.id, name: crew.memberName(entry.memberID),
                                  hasPhotos: false, isNew: false))
            }
        }
        return out
    }

    @ViewBuilder
    private func cell(_ friend: Friend) -> some View {
        if friend.hasPhotos {
            Button {
                TabRouter.shared.openStories(crewID: TabRouter.shared.homeCrewID, start: .person(friend.id))
            } label: {
                label(friend)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(friend.name + (friend.isNew ? ", new photos" : ", photos seen"))
        } else {
            NavigationLink(value: FriendRoute(memberID: friend.id, crewID: friend.crewID)) { label(friend) }
                .buttonStyle(.pressable)
                .accessibilityLabel("\(friend.name), no photos this week")
        }
    }

    private func label(_ friend: Friend) -> some View {
        VStack(spacing: 4) {
            MemberAvatar(memberID: friend.id, name: friend.name, size: 42)
                .padding(4)
                .overlay(Circle().strokeBorder(friend.isNew ? Theme.accentLine : Theme.line, lineWidth: 2))
            Text(friend.name)
                .font(.figtree(.caption))
                .foregroundStyle(friend.isNew ? Theme.ink : Theme.inkMute)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Crew cards

/// One card per Crew: its photos, my rank and the gap. One Crew picked: a wide card.
private struct CrewCards: View {
    var crews: [CrewLook]
    var isPicked: Bool

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Half a screen is too narrow for a % in very large text.
        let columns = isPicked || textSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 10), GridItem(.flexible())]
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(crews) { crew in
                CrewCard(crew: crew, isWide: isPicked)
            }
        }
    }
}

private struct CrewCard: View {
    var crew: CrewLook
    var isWide: Bool

    private var gap: String {
        guard crew.snapshot != nil else { return "Loading…" }
        guard isWide, crew.standing?.neighbor != nil else { return crew.gapText }
        let photos = crew.photos.count
        return CrewCopy.you(crew.standing, name: crew.neighborName, levelWith: crew.levelWith.count)
            + (photos > 0 ? " · \(photos) \(photos == 1 ? "photo" : "photos") so far" : "")
    }

    private var spoken: String {
        var parts = [crew.name, crew.standing.map { "you’re number \($0.rank)" }, gap]
        if let mine = crew.standing?.mine, mine.countedCount > 0 { parts.insert("you \(crew.percent(mine))", at: 2) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        Button {
            if crew.photos.isEmpty {
                TabRouter.shared.openBoard(crewID: crew.id)
            } else {
                TabRouter.shared.openStories(crewID: crew.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(isWide && !crew.photos.isEmpty ? "\(crew.name) reel" : crew.name)
                        .titleFont(size: 18, relativeTo: .headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    if let rank = crew.standing?.rank {
                        Text("#\(rank)").titleFont(size: 22, relativeTo: .title3)
                    }
                }
                if let standing = crew.standing {
                    CrewFaces(standing: standing, others: crew.levelWith.isEmpty ? [standing.neighbor?.memberID].compactMap { $0 } : crew.levelWith,
                              name: crew.memberName, percent: crew.percent, isWide: isWide)
                        .padding(.vertical, 6)
                }
                HStack(spacing: 6) {
                    if crew.snapshot == nil { ProgressView().controlSize(.mini).tint(.white) }
                    Text(gap).font(.figtree(.caption)).foregroundStyle(PhotoText.soft).lineLimit(2)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .photoScrim(.bottom, fade: 44)
            .padding(.top, 36)
            .frame(maxWidth: .infinity, minHeight: 160, alignment: .bottomLeading)
            .background {
                ZStack {
                    Theme.background
                    mosaic
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(spoken)
        .accessibilityHint(crew.photos.isEmpty ? "Opens the board" : "Plays this week’s photos")
    }

    /// Four tiles: this week's photos, then members' pictures.
    @ViewBuilder
    private var mosaic: some View {
        if isWide {
            HStack(spacing: 2) { ForEach(0..<4, id: \.self) { tile($0) } }
        } else {
            VStack(spacing: 2) {
                HStack(spacing: 2) { tile(0); tile(1) }
                HStack(spacing: 2) { tile(2); tile(3) }
            }
        }
    }

    @ViewBuilder
    private func tile(_ i: Int) -> some View {
        let people = crew.memberIDs.filter { $0 != CrewScreens.myID }
        if i < crew.photos.count {
            SharedPhotoView(photoID: crew.photos[i].photoID, label: CrewScreens.label(crew.photos[i]), crewID: crew.id,
                            crop: .tile)
        } else if !people.isEmpty {
            MemberPortrait(memberID: people[(i - crew.photos.count) % people.count])
        } else {
            Color(uiColor: UIColor(hex: 0x2A2019))   // white text goes on it, in light mode too
        }
    }
}

/// Who the gap is about: my picture and %, and theirs. Level with several: their pictures over each other.
/// Alone in the Crew: just me. Before anyone's first class: the pictures, and a line instead of a %.
private struct CrewFaces: View {
    var standing: CrewStanding
    /// The one next to me, or everyone level with me.
    var others: [String]
    var name: (String) -> String
    var percent: (ScoreLine) -> String
    var isWide: Bool

    var body: some View {
        // Side by side, with smaller numbers if needed (what fits is measured without shrinking), else one under
        // the other: a % is never cut.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: isWide ? 18 : 10) { sides(1) }
            HStack(spacing: isWide ? 18 : 10) { sides(0.88) }
            HStack(spacing: isWide ? 14 : 8) { sides(0.77) }   // 13 pt: nothing smaller is readable
            VStack(alignment: .leading, spacing: 6) { sides(1) }
        }
    }

    @ViewBuilder
    private func sides(_ scale: CGFloat) -> some View {
        side([standing.mine.memberID], number: percent(standing.mine), tint: Theme.accent, scale: scale)
        if let theirs = standing.neighbor { side(others, number: percent(theirs), tint: .white, scale: scale) }
    }

    private func side(_ ids: [String], number: String, tint: Color, scale: CGFloat) -> some View {
        let size: CGFloat = isWide ? 36 : 28
        return HStack(spacing: isWide ? 8 : 5) {
            HStack(spacing: -size * 0.45) {
                ForEach(Array(ids.prefix(isWide ? 4 : 2).enumerated()), id: \.element) { i, id in
                    MemberAvatar(memberID: id, name: name(id), size: size)
                        .overlay(Circle().strokeBorder(tint, lineWidth: 1.5))
                        .zIndex(Double(-i))
                }
            }
            Text(number)
                .titleFont(size: (isWide ? 22 : 17) * scale, relativeTo: .headline)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

// MARK: - System posts

/// The week's latest change that isn't a photo (a new bet, a cancelled class), as one small line.
private struct SystemPostLine: View {
    var crews: [CrewLook]
    var now: Date

    private struct Post {
        var date: Date
        var crewID: String
        var text: String
        var symbol: String
    }

    var body: some View {
        if let post = crews.flatMap(posts).max(by: { $0.date < $1.date }) {
            Button { TabRouter.shared.openBoard(crewID: post.crewID) } label: {
                Label(post.text, systemImage: post.symbol)
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.inkMute)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Opens the board")
        }
    }

    private func posts(_ crew: CrewLook) -> [Post] {
        guard let snapshot = crew.snapshot else { return [] }
        let me = CrewScreens.myID
        let place = crews.count > 1 ? " in \(crew.name)" : ""
        func from(_ proposalID: String) -> String {
            guard let date = snapshot.proposal(proposalID)?.effectiveFrom, date > now else { return "" }
            return ", from \(CrewCopy.weekday(date))"
        }
        return snapshot.feedItems(at: now, calendar: .current).compactMap { item -> Post? in
            switch item.kind {
            case .agreementChanged(let id):
                return Post(date: item.createdAt, crewID: crew.id, text: "New bet\(place)\(from(id))", symbol: "signature")
            case .seasonChanged(let id):
                return Post(date: item.createdAt, crewID: crew.id, text: "New season\(place)\(from(id))", symbol: "calendar")
            case .cancellation(let id):
                // Its own card asks for my vote; the line is for the rest.
                // Someone who left has no name here any more.
                guard let c = snapshot.cancellation(id), crew.memberIDs.contains(c.posterID) else { return nil }
                if let me, let ask = CancellationAsk(c, for: me, memberIDs: crew.memberIDs, at: now), !ask.iVoted { return nil }
                let who = c.posterID == me ? "You said" : "\(crew.memberName(c.posterID)) said"
                return Post(date: item.createdAt, crewID: crew.id, text: "\(who) \(c.classLabel) was cancelled",
                            symbol: "calendar.badge.minus")
            case .photo, .unknown:
                return nil
            }
        }
    }
}
