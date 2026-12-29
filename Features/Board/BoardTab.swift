import SwiftUI
import ClassDomain
import ClassSync

/// The Board (`docs/design/screens/03-board.jpg`): me against the person next to me as two photos, then
/// everyone this week, then the bet as a strip of paper. The order is always by attendance %. A swipe goes to
/// my next Crew: the page stays put and what differs changes in place (`PassingOver`). Past the last one it goes
/// to the next page (`Swiping`).
struct BoardTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    @State private var path = NavigationPath()
    @State private var showCrewList = false
    @State private var joining = false

    private var swiping: Swiping { Swiping.shared }

    /// The bet, opened from its strip of paper.
    private struct BetRoute: Hashable {}
    /// The season's page, for a change that waits for my OK.
    private struct SeasonRoute: Hashable {}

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
            .navigationDestination(for: SeasonRoute.self) { _ in SeasonEditorView().plainBack() }
            .navigationDestination(isPresented: $joining) { CircleView().plainBack() }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let crews = CrewScreens.crews(now: now)
        if !crews.isEmpty {
            let shown = crews.first { $0.id == swiping.boardCrewID } ?? crews[0]
            BoardPage(pair: pair(crews, shown: shown), shown: shown, crews: crews, now: now, pick: { pick($0) },
                      openList: { showCrewList = true }, openFriend: { open($0) }, openBet: { open(BetRoute()) },
                      openSeason: { open(SeasonRoute()) })
            // Picked by name: both Crews are drawn now, so it can go over to the new one.
            .onChange(of: swiping.crewMove) { _, move in if move?.isPicked == true { swiping.glideCrew() } }
            .sheet(isPresented: $showCrewList) {
                CrewListSheet(crews: crews, showsAll: false, selected: shown.id, pick: { pick($0) })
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

    private func pair(_ crews: [CrewLook], shown: CrewLook) -> CrewPair {
        guard let move = swiping.crewMove, let from = crews.first(where: { $0.id == move.from }) else { return CrewPair(from: shown) }
        return CrewPair(from: from, to: crews.first { $0.id == move.to })
    }

    private func pick(_ id: String?) {
        if let id { swiping.pickCrew(id) }
    }

    private func open(_ route: some Hashable) {
        swiping.openFromBoard { path.append(route) }
    }
}

/// The Board of one Crew, or on its way from one to another.
private struct BoardPage: View {
    var pair: CrewPair
    /// The Crew on the Board: what VoiceOver reads and a tap opens.
    var shown: CrewLook
    var crews: [CrewLook]
    var now: Date
    var pick: (String?) -> Void
    var openList: () -> Void
    var openFriend: (FriendRoute) -> Void
    var openBet: () -> Void
    var openSeason: () -> Void

    /// Where the Crew names on the photos end.
    @State private var namesBottom: CGFloat = 0
    @State private var topPhoto = PhotoUnderStatusBar.atRest

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                DuelHeader(pair: pair, shown: shown, now: now)
                    .environment(\.crewNamesBottom, crews.count > 1 ? namesBottom : 0)
                    .overlay(alignment: .top) {
                        if crews.count > 1 {
                            BoardNames(crews: crews, selected: shown.id, pick: pick, openList: openList)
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
                        // It takes the place of the other line, so nothing moves.
                        Text(isOldCopy ? "Loading…" : "Ends Sunday night").font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, -4)
                    rows
                    BetStrip(pair: pair, shown: shown, now: now, open: openBet, openSeason: openSeason)
                }
                // Between two Crews nobody can tell whose row or bet it would be.
                .allowsHitTesting(pair.to == nil)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .ignoresSafeArea(edges: .top)
        .refreshable { await PullToRefresh.run() }
        .coveredStatusBar(over: topPhoto)
    }

    /// This Crew's server is taking its time: what's here is what the phone had.
    private var isOldCopy: Bool { social.isLate && shown.id == social.selectedCrewID && shown.snapshot != nil }

    // MARK: The list

    /// One card per place on the board. The cards stay, the people on them change.
    private var rows: some View {
        var lists = [pair.from.id: looks(pair.from)]
        if let to = pair.to { lists[to.id] = looks(to) }
        if lists[shown.id] == nil { lists[shown.id] = looks(shown) }
        let all = lists
        func look(_ crew: CrewLook, _ i: Int) -> BoardRow.Look? {
            guard let list = all[crew.id], list.indices.contains(i) else { return nil }
            return list[i]
        }
        return VStack(spacing: 0) {
            if let loading = pair.having({ $0.snapshot == nil }) {
                CrewBlend { ProgressView().padding(24).passes(loading.side, .plain) }
            }
            ForEach(0..<max(pair.from.board.count, pair.to?.board.count ?? 0), id: \.self) { i in
                if let place = pair.having({ $0.board.indices.contains(i) }) {
                    CrewBlend(alignment: .top) {
                        Button { open(look(shown, i)) } label: {
                            BoardRow(pair: place.pair, look: { look($0, i) })
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(look(shown, i)?.spoken ?? "")
                                .accessibilityAddTraits(.isButton)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityHint(look(shown, i)?.isMe == true ? "Opens your week" : "Opens their week")
                        .accessibilityHidden(look(shown, i) == nil)
                        .padding(.top, i == 0 ? 0 : 6)
                        .passes(place.side, .plain)
                    }
                }
            }
        }
    }

    private func open(_ look: BoardRow.Look?) {
        guard let look else { return }
        if look.isMe {
            TabRouter.shared.select(.me)
        } else {
            openFriend(FriendRoute(memberID: look.memberID, crewID: shown.id))
        }
    }

    private func looks(_ crew: CrewLook) -> [BoardRow.Look] {
        let inTheBet = Set(crew.snapshot?.inTheBet(at: now) ?? [])
        let away = crew.snapshot?.away(at: now) ?? []
        let percents = crew.percents
        return crew.board.map { entry in
            BoardRow.Look(memberID: entry.memberID, rank: entry.sitsOut ? nil : entry.rank, name: crew.memberName(entry.memberID),
                          isMe: entry.memberID == CrewScreens.myID, percent: entry.score.attendancePercent ?? 0,
                          shown: percents[entry.memberID] ?? CrewCopy.percent(entry.score),
                          sub: sub(entry, in: crew, inTheBet: inTheBet, isAway: away.contains(entry.memberID)))
        }
    }

    private func sub(_ entry: LeaderboardEntry, in crew: CrewLook, inTheBet: Set<String>, isAway: Bool) -> String {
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
            return Extras(photos: photos, streak: streak, makeup: ScoreMakeup(of: id, sessions: crew.sessions, in: week, at: now))
        }
        return BoardWords.row(attended: entry.score.attendedCount, counted: entry.score.countedCount, makeup: more.makeup,
                              notInBet: !inTheBet.isEmpty && !inTheBet.contains(id), isAway: isAway,
                              sitsOut: isAway && inTheBet.contains(id),
                              photos: more.photos, streak: more.streak)
    }

    /// The second half of a row, from someone's whole history.
    private struct Extras {
        var photos: Int
        var streak: Int
        var makeup: ScoreMakeup
    }

    private static let extras = Memo<[SessionSummary], Extras>()
}

/// The names on their own, so that a moving finger redraws only the line under them.
private struct BoardNames: View {
    var crews: [CrewLook]
    var selected: String
    var pick: (String?) -> Void
    var openList: () -> Void

    var body: some View {
        let swiping = Swiping.shared
        CrewStrip(items: crews.map { CrewStrip.Item(crewID: $0.id, name: $0.name) }, selected: selected,
                  move: swiping.crewMove.map { (from: $0.from, to: $0.to, part: swiping.crewPart) }, pick: pick, openList: openList)
    }
}

/// One place on the board: rank, picture, "8 of 9 · 2 notes · 1 off", a small bar and their %.
private struct BoardRow: View {
    struct Look: Equatable {
        var memberID: String
        /// Nil: no classes counted, so they sit out and have no place.
        var rank: Int?
        var name: String
        var isMe: Bool
        var percent: Double
        /// Their %, as everywhere else in the Crew.
        var shown: String
        var sub: String

        var place: String { rank.map { "\($0)" } ?? "–" }
        var spoken: String {
            let who = name + (isMe ? ", you" : ""), words = sub.replacingOccurrences(of: " · ", with: ", ")
            return rank.map { "Number \($0), \(who), \(shown), \(words)" } ?? "No place yet, \(who), \(words)"
        }
        var person: [String] { [memberID, name] }
    }

    var pair: CrewPair
    var look: (CrewLook) -> Look?

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line
            // Very large text: next to the picture and the % there is no room for "11 streak" in one piece.
            if textSize.isAccessibilitySize { words.padding(.leading, 8) }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            PassingOver(pair: pair, style: .plain, value: { look($0)?.isMe ?? false }) { isMe in
                RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(isMe ? Theme.accentLine : .clear, lineWidth: 2)
            }
            .padding(-2)
        }
        .contentShape(Rectangle())
    }

    /// How the score came about.
    private var words: some View {
        PassingOver(pair: pair, alignment: .leading, value: { look($0)?.sub ?? "" }) { words in
            BoardLine(words: words).font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var line: some View {
        HStack(spacing: 12) {
            PassingOver(pair: pair, value: { look($0)?.place ?? "–" }) { place in
                Text(place)
                    .titleFont(size: 17, relativeTo: .headline)
                    .foregroundStyle(place == "1" ? Theme.accentLine : Theme.inkMute)
            }
            .frame(minWidth: 20)
            PassingOver(pair: pair, style: .picture, value: { look($0)?.person ?? ["", ""] }) { person in
                MemberAvatar(memberID: person[0], name: person[1], size: 44)
            }
            // The bar is next to the name only: the words under them have both widths, so they stay on one line.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    PassingOver(pair: pair, alignment: .leading, value: { look($0)?.name ?? "" }) { name in
                        Text(name).font(.figtree(size: 16, .bold, relativeTo: .callout)).foregroundStyle(Theme.ink)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !textSize.isAccessibilitySize {   // the % says the same
                        BoardBar(from: look(pair.from), to: pair.to.flatMap { look($0) })
                    }
                }
                if !textSize.isAccessibilitySize {
                    // Half of the gap before the %: "No word for 35 days · sits out" is one line on a 375 pt phone too.
                    words.padding(.trailing, -6)
                }
            }
            PassingOver(pair: pair, alignment: .trailing, value: { look($0)?.shown ?? "" }) { shown in
                Text(shown)
                    .titleFont(size: 20, relativeTo: .title3)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: 52, alignment: .trailing)
        }
    }
}

/// A bar that grows or shrinks to the other Crew's.
private struct BoardBar: View {
    var from: BoardRow.Look?
    var to: BoardRow.Look?

    var body: some View {
        let part = Swiping.shared.crewPart
        let old = from?.percent ?? 0, new = to?.percent ?? old
        let wasMe: Double = from?.isMe == true ? 1 : 0
        let isMe: Double = to.map { $0.isMe ? 1 : 0 } ?? wasMe
        Capsule().fill(Theme.raised)
            .frame(width: 64, height: 6)
            .overlay(alignment: .leading) {
                Capsule().fill(Theme.inkSoft)
                    .overlay { Capsule().fill(Theme.accentLine).opacity(wasMe + (isMe - wasMe) * Double(part)) }
                    .frame(width: max(0, 64 * (old + (new - old) * Double(part)) / 100), height: 6)
            }
    }
}

// MARK: - The head to head

/// Me and the person next to me, half and half, with our percentages.
private struct DuelHeader: View {
    var pair: CrewPair
    /// The Crew that's read out.
    var shown: CrewLook
    var now: Date

    @Environment(\.crewNamesBottom) private var namesBottom

    /// Drawn 262 high, with one digit on it. The % and the line under it need more of the picture, and the faces
    /// have to stay clear between the Crew names and the numbers.
    private static let height: CGFloat = 320

    /// Whoever is next to me: their % and name, or why there is nobody.
    private struct Neighbor: Equatable {
        var percent: String?
        var name: String
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: max(100, namesBottom + 8))
            Spacer(minLength: 0)
            // Under each other along the outer edges: the faces are in the middle of each half.
            HStack(alignment: .center) {
                WornBadgesColumn(badges: worn(CrewScreens.myID))
                Spacer(minLength: 0)
                PassingOver(pair: pair, alignment: .trailing, value: { worn($0.standing?.neighbor?.memberID) }) { WornBadgesColumn(badges: $0) }
            }
            .padding(.horizontal, 12)
            .zIndex(1)   // above the film behind the numbers
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 8) {
                PassingOver(pair: pair, alignment: .bottomLeading, value: { crew in crew.standing.map { crew.percent($0.mine) } ?? "–" }) {
                    side($0, name: "You", tint: Theme.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PassingOver(pair: pair, alignment: .bottom, value: { note($0) }) {
                    Text($0)
                        .font(.figtree(.footnote))
                        .foregroundStyle(PhotoText.soft)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 150)
                .padding(.bottom, 4)
                .layoutPriority(1)
                PassingOver(pair: pair, alignment: .bottomTrailing, value: { neighbor($0) }) { them in
                    if let percent = them.percent {
                        side(percent, name: them.name, tint: .white, alignment: .trailing)
                    } else {
                        Text(them.name).font(.figtree(.footnote, .semibold))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            // Darker than behind white text: my number is apricot.
            .photoScrim(.bottom, fade: 32, strength: 0.62, atEdge: 0.92, color: Color(uiColor: UIColor(hex: 0x141110)))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .background {
            // My half is the same picture in both: it doesn't change.
            PassingOver(pair: pair, style: .picture, value: { $0.standing?.neighbor?.memberID }) {
                DuelPortraits(mine: CrewScreens.myID, theirs: $0)
            }
            .overlay(alignment: .top) {
                PhotoScrim(edge: .top, fade: 24, atEdge: 0.62).frame(height: max(56, namesBottom) + 24)
            }
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func neighbor(_ crew: CrewLook) -> Neighbor {
        guard let them = crew.standing?.neighbor else {
            return Neighbor(percent: nil, name: crew.snapshot == nil ? "Loading…" : "Nobody else yet")
        }
        return Neighbor(percent: crew.percent(them), name: crew.memberName(them.memberID))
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

    private func note(_ crew: CrewLook) -> String {
        guard let standing = crew.standing else { return "" }
        let upcoming = CrewScreens.upcoming(now: now)
        let next = upcoming.first.map {
            (label: ClassLabel.short($0.classLabel), when: CrewCopy.when($0.scheduledStart, now: now, calendar: .current))
        }
        return CrewCopy.duelNote(standing, nextClass: next, left: upcoming.count)
    }

    private var spoken: String {
        let crew = shown
        guard crew.snapshot != nil else { return "\(crew.name) is loading" }
        guard let standing = crew.standing, let neighbor = standing.neighbor else { return "You’re the only one on this board" }
        func wearing(_ id: String?) -> String {
            let badges = worn(id)
            return badges.isEmpty ? "" : ", wearing \(CancellationPosting.list(badges.map(BadgeWords.title)))"
        }
        return "You \(crew.percent(standing.mine))\(wearing(CrewScreens.myID)), \(crew.memberName(neighbor.memberID)) "
            + "\(crew.percent(neighbor))\(wearing(neighbor.memberID)). \(note(crew))"
    }
}

// MARK: - The bet

/// The bet as a strip of paper with its text in handwriting; tapping opens it. The paper stays, the words change.
private struct BetStrip: View {
    var pair: CrewPair
    /// The Crew whose bet opens.
    var shown: CrewLook
    var now: Date
    var open: () -> Void
    var openSeason: () -> Void

    private struct Look: Equatable {
        /// Only the Crews I looked at lately have their bet here. Until it comes the paper is empty: "no bet
        /// yet" could be a lie.
        var isHere: Bool
        /// Nil: no bet yet.
        var text: String?
    }

    private func look(_ crew: CrewLook) -> Look {
        guard let snapshot = crew.snapshot, snapshot.loaded.contains(.bet) else { return Look(isHere: false) }
        return Look(isHere: true, text: Self.text(snapshot.settings(at: now)))
    }

    private func note(_ crew: CrewLook) -> String? {
        guard let snapshot = crew.snapshot, snapshot.loaded.contains(.bet) else { return nil }
        return snapshot.isWaiting(.agreement, for: CrewScreens.myID, at: now) ? "A change is waiting for your OK" : nil
    }

    private func seasonNote(_ crew: CrewLook) -> String? {
        SeasonChange.waitsForMe(crew.snapshot, now: now) ? "A season change is waiting for your OK" : nil
    }

    var body: some View {
        if let paper = pair.having({ $0.snapshot != nil }) {
            CrewBlend(alignment: .top) { strip(paper.pair).passes(paper.side, .plain) }
        }
    }

    private func strip(_ pair: CrewPair) -> some View {
        let bet = look(shown)
        return VStack(spacing: 0) {
            Button(action: open) {
                PassingOver(pair: pair, value: { look($0) }) { words($0) }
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
            .disabled(!bet.isHere)
            .accessibilityLabel(!bet.isHere ? "The bet is loading" : bet.text.map { "The bet: \(BetCopy.sentence($0))" } ?? "No bet yet")
            .accessibilityHint("Opens the bet")
            PassingOver(pair: pair, value: { note($0) }) { note in
                if let note {
                    Text(note).font(.figtree(.footnote, .semibold)).foregroundStyle(Theme.accentLine).padding(.top, 14)
                }
            }
            // Not on the bet's page: the season has its own.
            Button(action: openSeason) {
                PassingOver(pair: pair, value: { seasonNote($0) }) { note in
                    if let note {
                        Text(note).font(.figtree(.footnote, .semibold)).foregroundStyle(Theme.accentLine)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .padding(.top, 8)
                    }
                }
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Opens the season")
            .accessibilityHidden(seasonNote(shown) == nil)
        }
        .padding(.top, 2)
    }

    private func words(_ look: Look) -> some View {
        let text = look.text
        return VStack(spacing: 0) {
            // Who it's about, printed as on the paper. A bet that is a sentence of its own says it itself.
            if let text, BetWording.finishesTheLine(text) {
                Text(BetCopy.line)
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.Bet.paperMute)
            }
            Text(look.isHere ? text ?? "no bet yet. make one?" : " ")
                .font(.handwriting(size: 31, relativeTo: .title))
                .foregroundStyle(Theme.Bet.pen)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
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
}
