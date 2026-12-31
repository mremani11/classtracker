import SwiftUI
import ClassDomain
import ClassSync

/// Home (docs/design/calm, decision D60), from top to bottom: the name of my Crew, one headline and one line about my
/// classes, one big photo or the camera, and one line. What each of them says is decided in `ClassDomain`
/// (`HomeMoment`, `HomeSpot`, `Race`) and `HomeFrame`.
struct HomeTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    /// The class to photograph now, from the tabs: they look every few seconds.
    @Environment(\.classOn) private var classOn
    @State private var showCrewList = false
    @State private var joining = false
    @State private var addingClasses = false
    @State private var showsBet = false
    @State private var showsSeason = false
    @State private var showsSettings = false
    @State private var showsBadges = false
    @State private var inviting: CrewMembership?
    /// The questions answered since Home was opened, or another Crew was picked.
    @State private var votes = VoteTurn()

    private var router: TabRouter { TabRouter.shared }
    private var social: SocialModel { SocialModel.shared }
    private var recaps: RecapCenter { RecapCenter.shared }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: isOnScreen ? 30 : 3600)) { context in
                // The frame takes what the words leave, so that it all fits a small iPhone and a big one.
                GeometryReader { geo in content(now: context.date, room: geo.size.height) }
            }
            .background(Theme.background)
            .coveredStatusBar()
            .toolbar(.hidden, for: .navigationBar)
            .clearsTabBar()
            .navigationDestination(isPresented: $joining) { CircleView().plainBack() }
            .navigationDestination(isPresented: $showsBet) { AgreementView() }
            .navigationDestination(isPresented: $showsSeason) { SeasonEditorView().plainBack() }
            .navigationDestination(isPresented: $showsSettings) { SettingsView() }
            .navigationDestination(isPresented: $showsBadges) { BadgeShelfView() }
        }
        .addsClasses(isPresented: $addingClasses)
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
        .onChange(of: router.tab) { _, _ in votes = VoteTurn() }
        // Out of the window it may not hear of the tab any more. Behind Stories it's still Home.
        .onDisappear { if router.tab != .home { votes = VoteTurn() } }
        .onChange(of: router.homeCrewID) { _, _ in votes = VoteTurn() }
    }

    // MARK: Content

    private func content(now: Date, room: CGFloat) -> some View {
        let crews = FakePreview.firstDay(CrewScreens.crews(now: now))
        let look = HomeLook.make(crews: crews, shown: router.homeCrewID, classOn: classOn, recap: waitingRecap(now: now), votes: votes,
                                 now: now, calendar: social.calendar)
        let hasName = crews.count > 1
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if hasName, let crew = look.crew { name(crew, hasNews: CrewNewsDot.isShown(crews, shown: crew.id, now: now)) }
                Text(look.words.title)
                    .titleFont(size: 38, relativeTo: .largeTitle)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.title")
                Text(look.words.line)
                    .font(.figtree(size: 18, relativeTo: .body))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home.line")
                HomeFrameView(frame: look.frame, crewName: look.crew?.name ?? "", height: height(room, look: look, hasName: hasName), now: now,
                              ask: { ask(look) }, openRecap: { recaps.open($0) },
                              openPhoto: { router.openStories(crewID: router.homeCrewID, start: .photo($0.id)) },
                              photosButton: look.photosButton, openPhotos: { router.openStories(crewID: router.homeCrewID) })
                    .padding(.top, 18)
                    .padding(.horizontal, -6)
                spot(look, now: now)
                // The line above says it already to somebody who didn't choose it.
                if social.isFake, !AppDataModel.shared.showsExamples { FakeDataTag().padding(.leading, 8) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
        .refreshable { await PullToRefresh.run() }
        .sheet(isPresented: $showCrewList) {
            CrewListSheet(crews: crews, shown: router.homeCrewID, now: now, pick: { router.pick($0) }, join: { joining = true })
        }
    }

    /// The rest of Home at the normal text size: what's above and below the frame.
    private func height(_ room: CGFloat, look: HomeLook, hasName: Bool) -> CGFloat {
        let rest: CGFloat = (hasName ? 56 : 0) + 98 + (look.vote == nil ? 76 : 196)
        return min(620, max(280, room - rest))
    }

    private func name(_ crew: CrewLook, hasNews: Bool) -> some View {
        CrewNameButton(crew: crew.name, hasNews: hasNews, action: { showCrewList = true }) {
            HStack(spacing: 8) {
                Text(crew.name).font(.figtree(size: 17, .semibold, relativeTo: .headline)).lineLimit(1)
                if hasNews { NewsDot() }
                SVGIcon.chevronDown.stroked(size: 16, lineWidth: 2.4).foregroundStyle(Theme.inkSoft)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Theme.raised, in: Capsule())
        }
        .padding(.leading, -6)
        .padding(.bottom, 12)
    }

    // MARK: The bottom of Home

    @ViewBuilder
    private func spot(_ look: HomeLook, now: Date) -> some View {
        if let crew = look.crew, let vote = look.vote {
            let key = VoteTurn.key(crew.id, vote.id)
            VoteCard(cancellation: vote, crew: crew, now: now, answered: Binding(
                get: { votes.answered.contains(key) },
                set: { on in
                    if on { votes.answered.insert(key) } else { votes.answered.remove(key) }
                }), goOn: { votes.done.insert(key) })
                .id(key)
                .padding(.top, 14)
                .padding(.horizontal, -6)
        } else if let line = HomeLine.make(look, now: now, calendar: social.calendar) {
            Button { open(look) } label: { HomeLineView(line: line) }
                .buttonStyle(.pressable)
                .accessibilityLabel(line.text)
                .accessibilityIdentifier(line.id)
                .padding(.top, 8)
        }
    }

    private func ask(_ look: HomeLook) {
        if look.crew == nil { joining = true } else { addingClasses = true }
    }

    private func open(_ look: HomeLook) {
        switch look.spot {
        case .examples: joining = true
        case .bet: showsBet = true
        case .season: showsSeason = true
        case .addClasses: addingClasses = true
        case .signing, .location: showsSettings = true
        case .news(.bet): showsBet = true
        case .news(.season): showsSeason = true
        case .invite(let id): inviting = social.crewChoices.first { $0.groupID == id }
        case .alreadyIn(let ids): router.openStories(crewID: router.homeCrewID, start: ids.first.map { .person($0) })
        case .newBadge: showsBadges = true
        case .coming: router.select(.me)
        case .race:
            // Nobody to race with: the way out is a friend.
            if look.race.isAlone { inviting = social.crewChoices.first { $0.groupID == look.crew?.id } } else { router.openBoard() }
        case .vote, .nothing: break
        }
    }

    private func waitingRecap(now: Date) -> RecapTurn.Card? {
        if let card = recaps.onHome(now: now) { return card }
        guard FakePreview.home == .recap, let id = router.homeCrewID else { return nil }
        let week = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        return social.recap(.week, containing: week.start, at: now).map { RecapTurn.Card(crewID: id, recap: $0) }
    }
}

/// Everything Home shows at one moment.
@MainActor
struct HomeLook {
    var crew: CrewLook?
    var words: HomeWords
    var frame: HomeFrame
    var spot: HomeSpot
    var vote: Cancellation?
    var race: Race
    /// The way to the Crew's photos, when the frame and the line aren't one.
    var photosButton: HomePhotosButton?

    static func make(crews: [CrewLook], shown: String?, classOn: ClassOccurrence?, recap waiting: RecapTurn.Card?, votes: VoteTurn,
                     now: Date, calendar: Calendar) -> HomeLook {
        let crew = crews.first { $0.id == shown } ?? crews.first
        let me = CrewScreens.myID
        let preview = FakePreview.home
        let timetable = FirstDay.timetable(now: now)
        let recap = waiting.flatMap { card -> RecapTurn.Card? in
            guard crews.contains(where: { $0.id == card.crewID }) else { return nil }
            return preview == .recap || (preview == .automatic && RecapTurn.isOnHome(weekEnd: card.recap.interval.end, at: now)) ? card : nil
        }

        let day = DateInterval(start: calendar.startOfDay(for: now), duration: 86_400)
        let today = preview.isFirstDay ? [] : MeCalendar.classes(in: day, now: now).filter { calendar.isDate($0.start, inSameDayAs: now) }
        let mine = today.compactMap { item in
            item.photoID.map { id in
                HomeFrame.Mine(id: id, label: item.label,
                               shared: crew?.photos.first { $0.memberID == me && $0.sessionID == item.id },
                               place: place(of: id, in: crew?.id))
            }
        }
        // The class that's on, with my photo of it.
        let on = today.first {
            $0.photoID != nil && Attendance.photoWindow(scheduledStart: $0.start, scheduledEnd: $0.end).contains(now)
        }
        let taken = on.flatMap { item in mine.first { $0.id == item.photoID } }
        let takenAt = on.map { item in item.photoID.flatMap { PhotoStore.shared.record(id: $0)?.takenAt } ?? taken?.shared?.createdAt ?? item.start }

        let moment = HomeMoment.decide(
            hasCrew: crew != nil, classOn: classOn?.meeting.className,
            taken: on.flatMap { item in takenAt.map { HomeMoment.Taken(label: item.label, at: $0) } },
            recapWeek: recap.map { calendar.component(.weekOfYear, from: $0.recap.interval.start) },
            timetable: timetable, day: HomeMoment.Day(finished: today), hasCounted: FirstDay.hasCounted(crew: crew, now: now))
        let frame = HomeFrame.decide(moment, crew: crew, classOn: classOn, mine: mine, taken: taken, recap: recap,
                                     seen: preview == .caughtUp ? nil : SeenPhotosStore.shared.seen, me: me, now: now, calendar: calendar)

        let race = Race.decide(crew?.standing, board: crew?.board.map(\.score) ?? [], memberCount: crew?.knownMemberCount ?? 0)
        let vote = crew.flatMap { votes.current(in: $0, now: now) }
        let snapshot = crew?.snapshot
        let next: PlannedClass? = { if case .has(let next) = timetable { return next } else { return nil } }()
        let alreadyIn = classOn.map {
            HomeSpot.alreadyIn(crew?.photos ?? [], sessions: crew?.sessions ?? [], label: $0.meeting.className, start: $0.start, end: $0.end, me: me)
        }
        let badge = on.flatMap { item in
            HomeSpot.newBadge(AppDataModel.shared.stats?.badges ?? [],
                              since: Attendance.photoWindow(scheduledStart: item.start, scheduledEnd: item.end).start)
        }
        let invited = crew.map { !social.isFake && InvitesSent.shared.crewIDs.contains($0.id) } ?? true
        let news: HomeNews? = preview.isFirstDay ? nil : snapshot.flatMap { HomeNews.latest($0.proposals, at: now, calendar: calendar) }
        let spot = HomeSpot.decide(
            isExample: AppDataModel.shared.showsExamples && preview == .automatic,
            questions: .init(vote: vote != nil,
                             bet: snapshot.map { $0.loaded.contains(.bet) && $0.isWaiting(.agreement, for: me, at: now) } ?? false,
                             season: SeasonChange.waitsForMe(snapshot, now: now),
                             signing: HealthCheck.signingNeedsHome,
                             addClasses: timetable.needsClasses,
                             location: HealthCheck.locationNeedsHome(HealthCheck.current)),
            moment: moment, frameAsks: frame.isAsking,
            invite: HomeSpot.invite(crewID: crew?.id, memberCount: crew?.knownMemberCount ?? 0, isInvited: invited),
            alreadyIn: alreadyIn ?? [], newBadge: badge, news: news, next: next, race: race)

        let seen = preview == .caughtUp ? nil : SeenPhotosStore.shared.seen
        // What the photos of this Crew would offer, opened from here.
        let offer = crew.flatMap { Stories.nextCrew(after: $0.id, crews: crews.map(\.weekPhotos), seen: SeenPhotosStore.shared.seen, me: me) }
        let photosButton = HomePhotosButton.decide(
            photos: crew?.weekPhotos.photos?.count, new: seen.map { Stories.unseen(crew?.photos ?? [], seen: $0, me: me).count } ?? 0,
            frame: frame.opens, lineOpensThem: { if case .alreadyIn = spot { return true } else { return false } }(),
            offersAnother: offer != nil)

        return HomeLook(crew: crew, words: .make(moment, classOn: classOn.map { classWords($0) }, room: room(of: moment, calendar: calendar),
                                                 now: now, calendar: calendar),
                        frame: frame, spot: spot, vote: spot == .vote ? vote : nil, race: race,
                        photosButton: photosButton)
    }

    private static var social: SocialModel { SocialModel.shared }

    /// Where a photo of mine is; nil when my archive doesn't know it, as with made-up classes.
    private static func place(of photoID: String, in crewID: String?) -> PhotoPlace? {
        guard let record = PhotoStore.shared.record(id: photoID) else { return nil }
        let having = PostLater.crewsHaving(record)
        return PhotoPlace.decide(shown: crewID, having: social.crewChoices.map(\.groupID).filter(having.contains),
                                 waiting: SyncProvider.shared.crewsAwaitingPhoto(takenAt: record.takenAt),
                                 isShownLoaded: crewID.map { social.crewSnapshots[$0] != nil } ?? true,
                                 isSending: PostLater.sending.contains(photoID))
    }

    private static func classWords(_ on: ClassOccurrence) -> HomeWords.ClassOn {
        HomeWords.ClassOn(start: on.start, end: on.end,
                          room: ClassRoomStore.room(for: TimetableConversion.classID(fromMeetingID: on.meeting.id),
                                                    on: Calendar.current.component(.weekday, from: on.start)))
    }

    private static func room(of moment: HomeMoment, calendar: Calendar) -> String {
        guard case .next(let next, _) = moment else { return "" }
        return ClassRoomStore.room(for: next.classID, on: calendar.component(.weekday, from: next.scheduledStart))
    }

}

/// The one line at the bottom of Home.
struct HomeLine: Equatable {
    var text: String
    var id: String
    /// Whose faces go before it.
    var faces: [String] = []
    var badge: BadgeKind?

    @MainActor
    static func make(_ look: HomeLook, now: Date, calendar: Calendar) -> HomeLine? {
        let crew = look.crew?.name ?? ""
        let name: (String) -> String = { look.crew?.memberName($0) ?? CrewScreens.name($0) }
        switch look.spot {
        case .examples: return HomeLine(text: "Example people, until you join or start a Crew", id: "home.examples")
        case .bet: return HomeLine(text: "A change to the bet waits for your OK", id: "home.bet")
        case .season: return HomeLine(text: "A change to the season waits for your OK", id: "home.season")
        case .signing: return HomeLine(text: "Tendance stops opening soon. Refresh it in SideStore", id: "home.signing")
        case .news(let news): return HomeLine(text: HomeWords.news(news), id: "home.news")
        case .addClasses: return HomeLine(text: "Add your classes to get in the race", id: "home.addClasses")
        case .location: return HomeLine(text: "Location needs a fix", id: "home.location")
        case .invite: return HomeLine(text: "\(crew) is just you. Invite someone", id: "home.step")
        case .alreadyIn(let ids): return HomeLine(text: HomeWords.alreadyIn(ids.map(name)), id: "home.alreadyIn", faces: Array(ids.prefix(2)))
        case .newBadge(let kind): return HomeLine(text: "New badge: \(BadgeWords.title(kind))", id: "home.newBadge", badge: kind)
        case .coming(let next): return HomeLine(text: HomeWords.coming(next, now: now, calendar: calendar), id: "home.coming")
        case .race: return HomeLine(text: look.race.words(crew: crew, name: name), id: "home.race")
        case .vote, .nothing: return nil
        }
    }
}

private struct HomeLineView: View {
    var line: HomeLine

    var body: some View {
        HStack(spacing: 10) {
            if !line.faces.isEmpty {
                HStack(spacing: -10) {
                    ForEach(line.faces, id: \.self) { MemberAvatar(memberID: $0, name: CrewScreens.name($0), size: 34) }
                }
            }
            if let badge = line.badge { BadgeSquare(kind: badge, size: 34) }
            Text(line.text)
                .font(.figtree(size: 18, .medium, relativeTo: .body))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            SVGIcon.chevronRight.stroked(size: 18, lineWidth: 2.2).foregroundStyle(Theme.inkMute)
        }
        .padding(.horizontal, 2)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

struct ShownRecap: Identifiable {
    var recap: Recap
    var id: String { "\(recap.period.rawValue)|\(recap.interval.start.timeIntervalSince1970)" }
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

/// A friend's page, opened from Home or the Board.
struct FriendRoute: Hashable {
    var memberID: String
    var crewID: String
}

extension EnvironmentValues {
    /// The class to photograph now (`CheckInStatus.current`), looked up by the tabs.
    var classOn: ClassOccurrence? {
        get { self[ClassOnKey.self] }
        set { self[ClassOnKey.self] = newValue }
    }
}

private struct ClassOnKey: EnvironmentKey {
    static let defaultValue: ClassOccurrence? = nil
}
