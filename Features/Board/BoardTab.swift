import SwiftUI
import ClassDomain
import ClassSync

/// The Board (`docs/design/screens/03-board.jpg`): me against the person next to me as two photos, then
/// everyone this week, then the bet as a strip of paper. The order is always by attendance %. My Crews are
/// side by side: a swipe goes to the next one, and past the last one to the next tab (`Swiping`).
struct BoardTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    @State private var path = NavigationPath()
    @State private var showCrewList = false
    @State private var joining = false

    private var swiping: Swiping { Swiping.shared }

    /// The bet, opened from its strip of paper.
    private struct BetRoute: Hashable {}

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: isOnScreen ? 60 : 3600)) { context in
                content(now: context.date)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .clearsTabBar()
            .navigationDestination(for: FriendRoute.self) { FriendPageView(route: $0) }
            .navigationDestination(for: BetRoute.self) { _ in AgreementView() }
            .navigationDestination(isPresented: $joining) { CircleView() }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let crews = CrewScreens.crews(now: now)
        if !crews.isEmpty {
            let shown = crews.firstIndex { $0.id == swiping.boardCrewID } ?? 0
            ZStack {
                // The one on screen, and its neighbours only while a finger moves them: a page that waits would
                // still be read out.
                ForEach(crews.indices.filter { abs($0 - shown) <= (swiping.isMovingCrews ? 1 : 0) }.map { crews[$0] }) { crew in
                    BoardPage(crew: crew, crews: crews, selected: crews[shown].id, now: now, pick: { pick($0) },
                              openList: { showCrewList = true }, openFriend: { open($0) }, openBet: { open(BetRoute()) })
                        .modifier(SideBySide(row: .crews, place: (crews.firstIndex { $0.id == crew.id } ?? shown) - shown))
                        .transition(.identity)
                }
            }
            .sheet(isPresented: $showCrewList) {
                CrewListSheet(crews: crews, showsAll: false, selected: crews[shown].id, pick: { pick($0) })
            }
        } else {
            VStack(spacing: 20) {
                Text("You’re not in a Crew yet. The board is where you and your friends compare weeks.")
                    .font(.figtree(.body))
                    .foregroundStyle(Theme.inkSoft)
                    .multilineTextAlignment(.center)
                Button("Join or start a Crew") { joining = true }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func pick(_ id: String?) {
        if let id { swiping.pickCrew(id) }
    }

    private func open(_ route: some Hashable) {
        swiping.openFromBoard { path.append(route) }
    }
}

/// One Crew on the Board.
private struct BoardPage: View {
    var crew: CrewLook
    var crews: [CrewLook]
    /// The Crew on screen: the names say the same on every page.
    var selected: String
    var now: Date
    var pick: (String?) -> Void
    var openList: () -> Void
    var openFriend: (FriendRoute) -> Void
    var openBet: () -> Void

    /// Where the Crew names on the photos end.
    @State private var namesBottom: CGFloat = 0
    @State private var topPhoto = PhotoUnderStatusBar.atRest

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                DuelHeader(crew: crew, now: now)
                    .environment(\.crewNamesBottom, crews.count > 1 ? namesBottom : 0)
                    .overlay(alignment: .top) {
                        if crews.count > 1 {
                            CrewStrip(items: crews.map { CrewStrip.Item(crewID: $0.id, name: $0.name) }, selected: selected,
                                      pick: pick, openList: openList)
                                .padding(.top, 48)
                                .onHeight { namesBottom = $0 }
                        }
                    }
                    .tellsStatusBar($topPhoto)
                VStack(spacing: 14) {
                    HStack {
                        Text("This week").font(.figtree(.footnote, .semibold)).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Text("Ends Sunday night").font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, -4)
                    rows
                    BetStrip(crew: crew, now: now, open: openBet)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .ignoresSafeArea(edges: .top)
        .refreshable { await PullToRefresh.run() }
        .coveredStatusBar(over: topPhoto)
    }

    // MARK: The list

    private var rows: some View {
        let inTheBet = Set(crew.snapshot?.inTheBet(at: now) ?? [])
        let percents = crew.percents
        return VStack(spacing: 6) {
            if crew.snapshot == nil {
                ProgressView().padding(24)
            }
            ForEach(crew.board, id: \.memberID) { entry in
                let isMe = entry.memberID == CrewScreens.myID
                Button {
                    if isMe {
                        TabRouter.shared.select(.me)
                    } else {
                        openFriend(FriendRoute(memberID: entry.memberID, crewID: crew.id))
                    }
                } label: {
                    BoardRow(entry: entry, name: crew.memberName(entry.memberID), isMe: isMe,
                             shown: percents[entry.memberID] ?? CrewCopy.percent(entry.score), sub: sub(entry, inTheBet: inTheBet))
                }
                .buttonStyle(.pressable)
                .accessibilityHint(isMe ? "Opens your week" : "Opens their week")
            }
        }
    }

    private func sub(_ entry: LeaderboardEntry, inTheBet: Set<String>) -> String {
        let id = entry.memberID
        let more = Self.extras.value("\(crew.id)|\(id)", key: crew.sessions, now: now, until: {
            Standings.goodUntil(crew.sessions, at: now, calendar: social.calendar)
        }) {
            let week = Scoring.weekInterval(containing: now, calendar: social.calendar)
            let photos = crew.sessions.filter {
                $0.memberID == id && week.start <= $0.scheduledStart && $0.scheduledStart < week.end
                    && $0.hasClassPhoto && $0.scoringState(at: now).isAttended
            }.count
            let streak = Streaks.classStreaks(for: id, sessions: crew.sessions, at: now).values.map(\.current).max() ?? 0
            return Extras(photos: photos, streak: streak)
        }
        return CrewCopy.boardRow(attended: entry.score.attendedCount, counted: entry.score.countedCount, photos: more.photos,
                                 streak: more.streak, notInBet: !inTheBet.isEmpty && !inTheBet.contains(id))
    }

    /// The second half of a row, from someone's whole history.
    private struct Extras {
        var photos: Int
        var streak: Int
    }

    private static let extras = Memo<[SessionSummary], Extras>()
}

/// One person: rank, picture, "8 of 9, 5 photos", a small bar and their %.
private struct BoardRow: View {
    var entry: LeaderboardEntry
    var name: String
    var isMe: Bool
    /// Their %, as everywhere else in the Crew.
    var shown: String
    var sub: String

    @Environment(\.dynamicTypeSize) private var textSize

    private var percent: Double { entry.score.attendancePercent ?? 0 }

    var body: some View {
        HStack(spacing: 12) {
            Text("\(entry.rank)")
                .titleFont(size: 17, relativeTo: .headline)
                .foregroundStyle(entry.rank == 1 ? Theme.accentLine : Theme.inkMute)
                .frame(minWidth: 20)
            MemberAvatar(memberID: entry.memberID, name: name, size: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.figtree(size: 16, .bold, relativeTo: .callout)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(sub).font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !textSize.isAccessibilitySize {   // the % says the same
                Capsule().fill(Theme.raised)
                    .frame(width: 64, height: 6)
                    .overlay(alignment: .leading) {
                        Capsule().fill(isMe ? Theme.accentLine : Theme.inkSoft).frame(width: 64 * percent / 100, height: 6)
                    }
            }
            Text(shown)
                .titleFont(size: 20, relativeTo: .title3)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 52, alignment: .trailing)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            if isMe {
                RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(Theme.accentLine, lineWidth: 2).padding(-2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Number \(entry.rank), \(name)\(isMe ? ", you" : ""), \(shown), \(sub)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - The head to head

/// Me and the person next to me, half and half, with our percentages.
private struct DuelHeader: View {
    var crew: CrewLook
    var now: Date

    @Environment(\.crewNamesBottom) private var namesBottom

    var body: some View {
        let standing = crew.standing
        let neighbor = standing?.neighbor
        VStack(spacing: 0) {
            Color.clear.frame(height: max(100, namesBottom + 8))
            Spacer(minLength: 0)
            // On each picture, at the outer edge: the faces are in the middle.
            HStack {
                WornBadgesRow(badges: worn(CrewScreens.myID))
                Spacer(minLength: 0)
                WornBadgesRow(badges: worn(neighbor?.memberID))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 2)
            .zIndex(1)   // above the film behind the numbers
            HStack(alignment: .bottom, spacing: 8) {
                side(standing.map { crew.percent($0.mine) } ?? "–", name: "You", tint: Theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(note)
                    .font(.figtree(.footnote))
                    .foregroundStyle(PhotoText.soft)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 150)
                    .padding(.bottom, 4)
                    .layoutPriority(1)
                Group {
                    if let neighbor {
                        side(crew.percent(neighbor), name: crew.memberName(neighbor.memberID), tint: .white, alignment: .trailing)
                    } else {
                        Text(crew.snapshot == nil ? "Loading…" : "Nobody else yet").font(.figtree(.footnote, .semibold))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            // Darker than behind white text: my number is apricot.
            .photoScrim(.bottom, fade: 60, strength: 0.62, atEdge: 0.92, color: Color(uiColor: UIColor(hex: 0x141110)))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 262)
        .background {
            DuelPortraits(mine: CrewScreens.myID, theirs: neighbor?.memberID)
            .overlay(alignment: .top) {
                PhotoScrim(edge: .top, fade: 36, atEdge: 0.62).frame(height: max(56, namesBottom) + 36)
            }
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func worn(_ id: String?) -> [BadgeKind] { id.map { SocialModel.shared.wornBadges($0) } ?? [] }

    private func side(_ number: String, name: String, tint: Color, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(number)
                .titleFont(size: 52, relativeTo: .largeTitle)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.3)   // "100%" with the largest text: smaller, never "10…"
            Text(name).font(.figtree(.footnote, .semibold)).lineLimit(1)
        }
    }

    private var note: String {
        guard let standing = crew.standing else { return "" }
        let upcoming = CrewScreens.upcoming(now: now)
        let next = upcoming.first.map {
            (label: ClassLabel.short($0.classLabel), when: CrewCopy.when($0.scheduledStart, now: now, calendar: .current))
        }
        return CrewCopy.duelNote(standing, nextClass: next, left: upcoming.count)
    }

    private var spoken: String {
        guard crew.snapshot != nil else { return "\(crew.name) is loading" }
        guard let standing = crew.standing, let neighbor = standing.neighbor else { return "You’re the only one on this board" }
        func wearing(_ id: String?) -> String {
            let badges = worn(id)
            return badges.isEmpty ? "" : ", wearing \(CancellationPosting.list(badges.map(BadgeWords.title)))"
        }
        return "You \(crew.percent(standing.mine))\(wearing(CrewScreens.myID)), \(crew.memberName(neighbor.memberID)) "
            + "\(crew.percent(neighbor))\(wearing(neighbor.memberID)). \(note)"
    }
}

// MARK: - The bet

/// The bet as a strip of paper with its text in handwriting; tapping opens it.
private struct BetStrip: View {
    var crew: CrewLook
    var now: Date
    var open: () -> Void

    var body: some View {
        if let snapshot = crew.snapshot, snapshot.loaded.contains(.bet) {
            let settings = snapshot.settings(at: now)
            let text = Self.text(settings)
            VStack(spacing: 10) {
                Button(action: open) {
                    VStack(spacing: 0) {
                        // Who it's about, printed as on the paper. A bet that is a sentence of its own says it itself.
                        if let text, BetWording.finishesTheLine(text) {
                            Text(BetCopy.line)
                                .font(.figtree(.footnote))
                                .foregroundStyle(Theme.Bet.paperMute)
                        }
                        Text(text ?? "no bet yet. make one?")
                            .font(.handwriting(size: 31, relativeTo: .title))
                            .foregroundStyle(Theme.Bet.pen)
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color(uiColor: UIColor(hex: 0xF6EEDF)), in: RoundedRectangle(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.28), radius: 6, x: 0, y: 5)
                    .rotationEffect(.degrees(-1.2))
                }
                .buttonStyle(.pressable)
                .padding(.horizontal, 10)
                .accessibilityLabel(text.map { "The bet: \(BetCopy.sentence($0))" } ?? "No bet yet")
                .accessibilityHint("Opens the bet")
                if let note = waiting(snapshot, settings) {
                    Text(note).font(.figtree(.footnote, .semibold)).foregroundStyle(Theme.accentLine).padding(.top, 4)
                }
            }
            .padding(.top, 2)
        }
    }

    /// The text in force, or the one that starts on Monday.
    private static func text(_ settings: GroupSettings) -> String? {
        if !settings.agreement.text.isEmpty { return settings.agreement.text }
        for p in settings.upcoming.reversed() {
            if case .agreement(let text) = p.change { return text }
        }
        return nil
    }

    private func waiting(_ snapshot: GroupSnapshot, _ settings: GroupSettings) -> String? {
        guard let me = CrewScreens.myID else { return nil }
        let mine = settings.open.filter { snapshot.voters(for: $0).contains(me) && !$0.acceptedBy.contains(me) }
        return mine.isEmpty ? nil : "A change is waiting for your OK"
    }
}
