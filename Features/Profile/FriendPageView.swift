import SwiftUI
import ClassDomain
import ClassSync

/// A friend's page (`docs/design/screens/03-friend-page.jpg`): this week only, as their Crew sees it. What
/// isn't settled yet isn't shown, and neither is what's still coming (their timetable stays theirs).
struct FriendPageView: View {
    var route: FriendRoute

    @Environment(\.dismiss) private var dismiss

    private var social: SocialModel { SocialModel.shared }
    private static let earned = Memo<EarnedKey, [BadgeTally]>()

    /// What a friend's badges are worked out from.
    private struct EarnedKey: Equatable {
        var sessions: [SessionSummary]
        var joined: [String: Date]
    }

    var body: some View {
        let now = Date()
        ScrollView {
            let crew = CrewScreens.crew(route.crewID, now: now)
            if let crew, let member = crew.snapshot?.member(route.memberID) {
                page(member, crew: crew, now: now)
            } else if let crew, crew.snapshot == nil {
                VStack(alignment: .leading, spacing: 20) {
                    back
                    ProgressView("Loading \(crew.name)…").foregroundStyle(Theme.inkMute)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    back
                    Text("This page isn’t here any more.").foregroundStyle(Theme.inkMute)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            }
        }
        .background(Theme.background)
        .coveredStatusBar()
        .toolbar(.hidden, for: .navigationBar)
        .background(SwipeBack())
    }

    private var back: some View {
        PlainIconButton(icon: .back, label: "Back", color: Theme.ink) { dismiss() }
            .padding(.leading, -8)   // the arrow itself is at the margin
    }

    private func page(_ member: Member, crew: CrewLook, now: Date) -> some View {
        let calendar = social.calendar
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let classes = ClassCalendar.classes(sessions: crew.sessions.filter { $0.memberID == member.id }, planned: [], in: week, at: now)
            .filter { $0.mark != .unsure && $0.mark != .upcoming }
        return VStack(spacing: 0) {
            back.frame(maxWidth: .infinity, alignment: .leading)
            WornBadgesAvatar(memberID: member.id, name: member.displayName, size: 104)
                .padding(.top, 6)
            Text(member.displayName)
                .titleFont(size: 34, relativeTo: .largeTitle)
                .foregroundStyle(Theme.ink)
                .padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            Text(place(member, crew: crew))
                .font(.figtree(size: 17, relativeTo: .body))
                .foregroundStyle(Theme.inkSoft)
                .padding(.top, 2)
            WeekGrid(days: ClassCalendar.weekDays(of: week, classes: classes, calendar: calendar), classes: classes,
                     today: calendar.startOfDay(for: now), calendar: calendar) { c in
                square(c, crew: crew)
            }
            .padding(.top, 26)
            details(member, crew: crew, classes: classes, now: now)
            if crew.snapshot?.loaded.contains(.bet) == true {
                // The whole history is only here for the Crew on screen.
                StatsLine(stats: MeStats.make(memberID: member.id, crew: crew, now: now, calendar: calendar))
                    .padding(.top, 22)
            }
            badges(member, crew: crew, now: now)
                .padding(.top, 22)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }

    /// "1st in Lab Rats this week".
    private func place(_ member: Member, crew: CrewLook) -> String {
        guard let entry = crew.board.first(where: { $0.memberID == member.id }), !entry.sitsOut, entry.score.countedCount > 0 else {
            return "No place in \(crew.name) this week"
        }
        return "\(CrewCopy.ordinal(entry.rank)) in \(crew.name) this week"
    }

    /// What their percentage is made of and what they said, quietly under their week.
    private func details(_ member: Member, crew: CrewLook, classes: [CalendarClass], now: Date) -> some View {
        let courses = CrewCopy.courses(classes)
        let ofYou = gap(member, crew: crew)
        let said = classes.compactMap { CrewCopy.friendLine($0, name: member.displayName, now: now) }
        return VStack(alignment: .leading, spacing: 6) {
            BoardLine(words: BoardWords.week(of: member.id, in: crew, now: now, calendar: social.calendar))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("friend.week")
            if !ofYou.isEmpty { Text(ofYou) }
            if !courses.isEmpty { Text(courses) }
            // "Tuesday’s ECON: “phone died, I was there”".
            ForEach(said, id: \.self) { Text($0).lineLimit(3) }
        }
        .font(.figtree(.subheadline))
        .foregroundStyle(Theme.inkSoft)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 22)
    }

    /// "11% ahead of you", from their side.
    private func gap(_ member: Member, crew: CrewLook) -> String {
        guard let theirs = crew.board.first(where: { $0.memberID == member.id })?.score,
              let mine = crew.standing?.mine else { return "" }
        return CrewCopy.ofYou(theirs, mine: mine)
    }

    @ViewBuilder
    private func square(_ c: CalendarClass, crew: CrewLook) -> some View {
        if c.mark == .photo, let photoID = c.photoID, let photo = crew.photos.first(where: { $0.photoID == photoID }) {
            Button { TabRouter.shared.openStories(crewID: crew.id, start: .photo(photo.id)) } label: {
                PhotoSquare(label: c.shortLabel) {
                    SharedPhotoView(photoID: photoID, label: c.label, crewID: crew.id, crop: .square)
                }
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Opens the photo")
        } else {
            CalendarSquare(state: state(c.mark), className: c.shortLabel)
        }
    }

    private func state(_ mark: ClassMark) -> CalendarSquareState {
        switch mark {
        case .photo, .went: return .wentNoPhoto
        case .missed: return .missed
        case .off: return .notOnThisWeek
        case .noResult: return .noResult
        case .unsure: return .unsure
        case .upcoming: return .upcoming
        }
    }

    @ViewBuilder
    private func badges(_ member: Member, crew: CrewLook, now: Date) -> some View {
        let isWhole = crew.snapshot?.loaded.contains(.bet) == true
        let joined = Badges.joined(crew.snapshot?.members ?? [])
        let key = EarnedKey(sessions: crew.sessions, joined: joined)
        let earned = isWhole ? Self.earned.value("\(crew.id)|\(member.id)", key: key, now: now, until: {
            Standings.goodUntil(crew.sessions, at: now, calendar: social.calendar)
        }) {
            Badges.tallies(Badges.earned(by: member.id, sessions: crew.sessions, terms: [], calendar: social.calendar, at: now,
                                         crew: crew.memberIDs, joined: joined))
        } : []
        // The ones they wear first. A count that isn't known (0: another Crew's, or this one isn't all here) isn't shown.
        let shown = (member.wornBadges + earned.map(\.kind)).uniqued().prefix(4).map { kind in
            earned.first { $0.kind == kind } ?? BadgeTally(kind: kind, times: 0)
        }
        if !shown.isEmpty { BadgeRow(badges: shown) }
    }
}

/// Keeps "swipe from the edge to go back" on pages that hide the navigation bar, or its back button.
struct SwipeBack: UIViewControllerRepresentable {
    /// Off: going back would lose something, and a swipe can't ask.
    var isOn = true

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.isOn = isOn
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) { controller.isOn = isOn }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var isOn = true
        private weak var previous: UIGestureRecognizerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer, gesture.delegate !== self else { return }
            previous = gesture.delegate
            gesture.delegate = self
            gesture.isEnabled = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer, gesture.delegate === self else { return }
            gesture.delegate = previous
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            isOn && (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
