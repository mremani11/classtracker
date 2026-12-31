import SwiftUI
import ClassDomain
import ClassSync

/// The Board (docs/design/calm, decision D61): the Crew's name, one line, everyone once with their place and
/// percentage, and the bet as a paper note. How somebody's percentage came about is on their page, mine is on Me.
struct BoardTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    @State private var path = NavigationPath()
    @State private var showCrewList = false
    @State private var joining = false
    @State private var inviting: CrewMembership?

    private var router: TabRouter { TabRouter.shared }
    private var social: SocialModel { SocialModel.shared }

    private struct BetRoute: Hashable {}
    private struct SeasonRoute: Hashable {}

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: isOnScreen ? 60 : 3600)) { context in
                content(now: context.date)
            }
            .background(Theme.background)
            .coveredStatusBar()
            .toolbar(.hidden, for: .navigationBar)
            .clearsTabBar()
            .navigationDestination(for: FriendRoute.self) { FriendPageView(route: $0) }
            .navigationDestination(for: BetRoute.self) { _ in AgreementView() }
            .navigationDestination(for: SeasonRoute.self) { _ in SeasonEditorView().plainBack() }
            .navigationDestination(isPresented: $joining) { CircleView().plainBack() }
        }
        .background {
            Color.clear.sheet(item: $inviting) { crew in
                ShareSheet(text: CrewInvite.text(from: SyncProvider.shared.displayName, crew: crew.groupName, code: crew.inviteCode)) { sent in
                    inviting = nil
                    if sent { InvitesSent.shared.mark(crew.groupID) }
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let crews = CrewScreens.crews(now: now)
        if let shown = crews.first(where: { $0.id == router.homeCrewID }) ?? crews.first {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    title(shown, hasNews: CrewNewsDot.isShown(crews, shown: shown.id, now: now))
                    line(shown, now: now)
                    rows(shown)
                        .padding(.top, 18)
                    BetNote(crew: shown, now: now) { path.append(BetRoute()) }
                        .padding(.top, 22)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .refreshable { await PullToRefresh.run() }
            .sheet(isPresented: $showCrewList) {
                CrewListSheet(crews: crews, shown: shown.id, now: now, pick: { router.pick($0) }, join: { joining = true })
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

    // MARK: The top

    private func title(_ crew: CrewLook, hasNews: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CrewNameButton(crew: crew.name, hasNews: hasNews, action: { showCrewList = true }) {
                HStack(spacing: 10) {
                    Text(crew.name)
                        .titleFont(size: 38, relativeTo: .largeTitle)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.leading)
                    if hasNews { NewsDot() }
                    SVGIcon.chevronDown.stroked(size: 20, lineWidth: 2.4).foregroundStyle(Theme.inkSoft)
                }
                .foregroundStyle(Theme.ink)
            }
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Menu {
                Button("Invite a friend") { inviting = social.crewChoices.first { $0.groupID == crew.id } }
                Button("Start or join a Crew") { joining = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier("board.more")
        }
        .padding(.horizontal, 10)
    }

    @ViewBuilder
    private func line(_ crew: CrewLook, now: Date) -> some View {
        let isLoaded = crew.snapshot != nil
        let note = BoardNote.decide(seasonWaits: SeasonChange.waitsForMe(crew.snapshot, now: now),
                                    isLate: social.isLate && crew.id == social.selectedCrewID, isAlone: crew.knownMemberCount == 1,
                                    board: crew.board.map(\.score))
        Group {
            if isLoaded, note == .seasonWaits {
                Button { path.append(SeasonRoute()) } label: {
                    Text("A season change is waiting for your OK")
                        .font(.figtree(size: 18, .semibold, relativeTo: .body))
                        .foregroundStyle(Theme.accentLine)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Opens the season")
            } else {
                Text(isLoaded ? BoardWords.note(note, name: crew.memberName, myID: CrewScreens.myID) : "Loading…")
                    .font(.figtree(size: 18, relativeTo: .body))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .accessibilityIdentifier("board.line")
    }

    // MARK: The list

    @ViewBuilder
    private func rows(_ crew: CrewLook) -> some View {
        if crew.snapshot == nil {
            ProgressView().padding(24).frame(maxWidth: .infinity)
        } else {
            let percents = crew.percents
            VStack(spacing: 4) {
                ForEach(crew.board, id: \.memberID) { entry in
                    let isMe = entry.memberID == CrewScreens.myID
                    let row = BoardRow(memberID: entry.memberID, rank: entry.sitsOut ? nil : entry.rank,
                                       name: isMe ? "You" : crew.memberName(entry.memberID), isMe: isMe,
                                       percent: percents[entry.memberID] ?? CrewCopy.percent(entry.score))
                    Button { open(entry.memberID, isMe: isMe, crew: crew) } label: { row }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(row.spoken)
                        .accessibilityHint(isMe ? "Opens your week" : "Opens their week")
                }
            }
        }
    }

    private func open(_ memberID: String, isMe: Bool, crew: CrewLook) {
        if isMe {
            router.select(.me)
        } else {
            path.append(FriendRoute(memberID: memberID, crewID: crew.id))
        }
    }
}

/// "2 (picture) You 89%". My row is raised.
struct BoardRow: View {
    var memberID: String
    /// Nil: no place, because nothing counted or they sit out.
    var rank: Int?
    var name: String
    var isMe: Bool
    var percent: String

    @Environment(\.dynamicTypeSize) private var textSize

    var spoken: String {
        rank.map { "Number \($0), \(name), \(percent)" } ?? "No place yet, \(name)"
    }

    var body: some View {
        HStack(spacing: 14) {
            Text(rank.map { "\($0)" } ?? "–")
                .titleFont(size: 21, relativeTo: .title3)
                .foregroundStyle(isMe ? Theme.ink : Theme.inkMute)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 20)
            // Very large text needs the room more than the picture does.
            if !textSize.isAccessibilitySize { MemberAvatar(memberID: memberID, name: name, size: 46) }
            Text(name)
                .font(.figtree(size: 19, .semibold, relativeTo: .body))
                .foregroundStyle(Theme.ink)
                .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(percent)
                .titleFont(size: 25, relativeTo: .title2)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 13)
        .frame(minHeight: 72)
        .background(isMe ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
    }
}

// MARK: - The bet

/// The bet in handwriting on a paper note, and whether a change to it waits for my OK. Tapping it opens the bet.
private struct BetNote: View {
    var crew: CrewLook
    var now: Date
    var open: () -> Void

    private var isHere: Bool { crew.snapshot?.loaded.contains(.bet) == true }
    private var text: String? { isHere ? crew.snapshot.flatMap { Self.text($0.settings(at: now)) } : nil }
    private var isWaiting: Bool { isHere && crew.snapshot?.isWaiting(.agreement, for: CrewScreens.myID, at: now) == true }

    var body: some View {
        if crew.snapshot != nil {
            VStack(spacing: 12) {
                Button(action: open) { paper }
                    .buttonStyle(.pressable)
                    .disabled(!isHere)
                    .accessibilityLabel(!isHere ? "The bet is loading" : text.map { "The bet: \(BetCopy.sentence($0))" } ?? "No bet yet")
                    .accessibilityHint("Opens the bet")
                if isWaiting {
                    Button(action: open) {
                        Text("A change is waiting for your OK")
                            .font(.figtree(.subheadline, .semibold))
                            .foregroundStyle(Theme.accentLine)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Opens the bet")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14)
        }
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Who it's about, printed as on the paper. A bet that is a sentence of its own says it itself.
            if let text, BetWording.finishesTheLine(text) { printed(BetCopy.line) }
            Text(isHere ? text ?? "no bet yet. make one?" : " ")
                .font(.handwriting(size: 33, relativeTo: .title))
                .foregroundStyle(Theme.Bet.pen)
                .lineLimit(4)
                .minimumScaleFactor(0.7)
            if text != nil { printed("The bet, ends Sunday") }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(Theme.Bet.paper, in: RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.25), radius: 7, x: 0, y: 6)
        .rotationEffect(.degrees(-1))
    }

    private func printed(_ words: String) -> some View {
        Text(words).font(.figtree(.footnote)).foregroundStyle(Theme.Bet.paperMute)
    }

    /// A bet that starts later is shown when there is none now.
    private static func text(_ settings: GroupSettings) -> String? {
        if !settings.agreement.text.isEmpty { return settings.agreement.text }
        for p in settings.upcoming.reversed() {
            if case .agreement(let text) = p.change { return text }
        }
        return nil
    }
}
