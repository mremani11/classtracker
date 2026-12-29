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
        let score = ClassCalendar.score(classes)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                back
                WornBadgesAvatar(memberID: member.id, name: member.displayName, size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.displayName).titleFont(.title2).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    let courses = CrewCopy.courses(classes)
                    if !courses.isEmpty {
                        Text(courses).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                    }
                }
            }
            .frame(minHeight: 52)
            .padding(.top, 5)   // the upper badge sticks out
            VStack(alignment: .leading, spacing: 0) {
                Text(CrewCopy.week(went: score.went, counted: score.counted, left: 0, showsLeft: false))
                    .titleFont(size: 25, relativeTo: .title2)
                    .foregroundStyle(Theme.ink)
                    .frame(minHeight: 52)
                Text(gap(member, crew: crew))
                    .font(.figtree(.subheadline, .semibold))
                    .foregroundStyle(Theme.accentLine)
            }
            .padding(.leading, 4)
            .padding(.top, 20)
            WeekGrid(days: ClassCalendar.weekDays(of: week, classes: classes, calendar: calendar), classes: classes,
                     today: calendar.startOfDay(for: now), calendar: calendar) { c in
                square(c, crew: crew)
            }
            .padding(.top, 16)
            FriendLines(lines: classes.compactMap { CrewCopy.friendLine($0, name: member.displayName, now: now) })
            if crew.snapshot?.loaded.contains(.bet) == true {
                // The whole history is only here for the Crew on screen.
                StatsLine(stats: MeStats.make(memberID: member.id, crew: crew, now: now, calendar: calendar))
                    .padding(.top, 22)
            }
            badges(member, crew: crew, now: now)
                .padding(.top, 22)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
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

/// "Tuesday’s ECON: “phone died, I was there”", under a friend's week. Nothing when the squares say it all.
private struct FriendLines: View {
    var lines: [String]

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lines, id: \.self) { Text($0).lineLimit(3) }
            }
            .font(.figtree(.footnote))
            .foregroundStyle(Theme.inkMute)
            .padding(.horizontal, 4)
            .padding(.top, 14)
        }
    }
}

/// A 44 pt round button on `raised` with a line icon (Settings).
struct RoundIcon: View {
    var icon: SVGIcon
    var lineWidth: CGFloat = 2

    var body: some View {
        icon.stroked(size: 22, lineWidth: lineWidth)
            .foregroundStyle(Theme.ink)
            .frame(width: 44, height: 44)
            .background(Theme.raised, in: Circle())
            .contentShape(Circle())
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
