import SwiftUI
import ClassDomain
import ClassSync

/// Me (`docs/design/screens/04-me-week.jpg`): my week as a calendar of squares, the month one tap away
/// (only I see it), then my numbers, my badges and finished yearbooks. The timetable and Settings are behind the button at
/// the top. Every photo I ever took is in the calendar.
struct MeTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    enum Span { case week, month }

    /// Where a square or a button leads.
    private enum Route: Hashable {
        case profile
        case settings
        case badges
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var photoStore = PhotoStore.shared
    @State private var route: Route?
    @State private var span: Span
    /// Any day of the month shown.
    @State private var month = Date()
    /// The class a card is open for.
    @State private var selectedID: String?
    @State private var viewing: PhotoViewerRequest?
    @State private var day: MonthDay?
    @State private var yearbook: YearbookCenter.Entry?
    @State private var addingClasses = false
    /// The Timetable screen, for a timetable that can't be opened: it says why and can mend it.
    @State private var mendingTimetable = false
    /// "Try again" didn't help.
    @State private var triedAgain = false
    /// "The class is cancelled", open here and not in the class's card (`ClassCard.tellCrews`).
    @State private var cancelling: Cancelling?

    struct Cancelling: Identifiable {
        var request: CancellationRequest
        var id: String { request.sessionID }
    }

    /// - Parameter cancelling: with that sheet open (tests).
    init(span: Span = .week, selected: String? = nil, cancelling: CancellationRequest? = nil) {
        _span = State(initialValue: span)
        _selectedID = State(initialValue: selected)
        _cancelling = State(initialValue: cancelling.map { Cancelling(request: $0) })
    }

    private var model: AppDataModel { AppDataModel.shared }
    private var social: SocialModel { SocialModel.shared }
    private var calendar: Calendar { social.calendar }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: isOnScreen ? 60 : 3600)) { context in
                content(now: context.date)
            }
            .background(Theme.background)
            .coveredStatusBar()
            .toolbar(.hidden, for: .navigationBar)
            .clearsTabBar()
            .navigationDestination(item: $route) { route in
                switch route {
                case .profile: NameAndPhotoView().plainBack()
                case .settings: SettingsView()
                case .badges: BadgeShelfView()
                }
            }
        }
        .fullScreenCover(item: $viewing) { PhotoViewer(request: $0) }
        .addsClasses(isPresented: $addingClasses)
        .background {
            Color.clear.sheet(isPresented: $mendingTimetable, onDismiss: { model.reload() }) {
                TimetableTab().presentationDragIndicator(.visible)
            }
        }
        .background {
            Color.clear.sheet(item: $day) { DaySheet(day: $0) }
        }
        .background {
            Color.clear.fullScreenCover(item: $yearbook) { YearbookScreen(entry: $0) }
        }
        .background {
            Color.clear.sheet(item: $cancelling) { PostCancellationView(request: $0.request) }
        }
    }

    private func content(now: Date) -> some View {
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let classes = MeCalendar.classes(in: week, now: now)
        let shown = span == .month ? Scoring.monthInterval(containing: month, calendar: calendar) : week
        let shownClasses = span == .month ? MeCalendar.classes(in: shown, now: now) : classes
        let badges = FirstDay.badges(now: now, calendar: calendar)
        let showsNumbers = FirstDay.showsNumbers(crew: CrewScreens.crew(social.selectedCrewID, now: now), now: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(classes, now: now)
                // One for both, so that the line under Week or Month glides.
                title(titleWords(shownClasses, in: shown, now: now))
                switch span {
                case .week: weekView(classes, week: week, showsNumbers: showsNumbers, badges: badges, now: now)
                case .month: monthView(shownClasses, interval: shown, badges: badges, now: now)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .calmAnimation(selectedID, reduceMotion: reduceMotion)
            .calmAnimation(span == .week, reduceMotion: reduceMotion)
            .calmAnimation([badges != nil, showsNumbers], reduceMotion: reduceMotion)
        }
        .refreshable { await PullToRefresh.run() }
    }

    // MARK: Header

    private func header(_ classes: [CalendarClass], now: Date) -> some View {
        let name = CrewScreens.myID.flatMap { social.member($0)?.displayName } ?? SyncProvider.shared.displayName
        let courses = CrewCopy.courses(classes)
        return HStack(spacing: 12) {
            Button { route = .profile } label: {
                HStack(spacing: 18) {
                    // Drawn at 52; a little bigger so the badges on it can be told apart.
                    WornBadgesAvatar(memberID: CrewScreens.myID ?? AppDataModel.liveMember.id, name: name, size: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.isEmpty ? "You" : name).titleFont(.title2).foregroundStyle(Theme.ink)
                        if !courses.isEmpty {
                            Text(courses).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute).lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
            }
            .buttonStyle(.pressable)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Change your name and picture")
            Spacer(minLength: 0)
            Button { route = .settings } label: { RoundIcon(icon: .settings) }
                .buttonStyle(.pressable)
                .accessibilityLabel("Settings and timetable")
                .accessibilityIdentifier("me.settings")
        }
        .padding(.leading, 6)
        .padding(.top, 5)   // the upper badge sticks out
        .padding(.bottom, 16)
    }

    private func titleWords(_ classes: [CalendarClass], in interval: DateInterval, now: Date) -> String {
        let score = ClassCalendar.score(classes)
        let hasUnknown = classes.contains { $0.mark == .noResult && $0.missing != nil }
        // There may be classes that can't be shown.
        let isUnread = score.counted == 0 && FirstDay.timetable(now: now) == .unknown
        switch span {
        case .week:
            return CrewCopy.week(went: score.went, counted: score.counted, left: ClassCalendar.left(classes),
                                 showsLeft: classes.contains { $0.id == selectedID }, hasUnknown: hasUnknown,
                                 isUnread: isUnread)
        case .month:
            return CrewCopy.month(went: score.went, counted: score.counted, isThisMonth: interval.contains(now),
                                  name: interval.start.formatted(.dateTime.month(.wide)), hasUnknown: hasUnknown,
                                  isUnread: isUnread)
        }
    }

    private func title(_ text: String) -> some View {
        // One line as drawn; with large text the choice goes under the title.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                titleText(text).fixedSize()
                Spacer(minLength: 8)
                spanButtons
            }
            VStack(alignment: .leading, spacing: 0) {
                titleText(text)
                spanButtons.padding(.leading, -9)
            }
        }
        .padding(.leading, 4)
        .frame(minHeight: 52)
    }

    private func titleText(_ text: String) -> some View {
        Text(text)
            .titleFont(size: 25, relativeTo: .title2)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private var spanButtons: some View {
        HStack(spacing: 0) {
            spanButton("Week", .week)
            spanButton("Month", .month)
        }
        .pickedLine(Picked(id: span == .week ? "Week" : "Month"), color: Theme.accentLine, bottom: 5)
    }

    private func spanButton(_ text: String, _ value: Span) -> some View {
        let on = span == value
        return Button {
            selectedID = nil
            month = .now
            span = value
        } label: {
            Text(text)
                .font(.figtree(size: 16, on ? .bold : .medium, relativeTo: .callout))
                .foregroundStyle(on ? Theme.ink : Theme.inkMute)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .pickSpot(text)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Week

    @ViewBuilder
    private func weekView(_ classes: [CalendarClass], week: DateInterval, showsNumbers: Bool, badges: Unlocks.BadgeEntry?, now: Date) -> some View {
        let selected = classes.first { $0.id == selectedID }
        let crew = CrewScreens.crew(social.selectedCrewID, now: now).map { FakePreview.firstDay($0) }
        let days = ClassCalendar.weekDays(of: week, classes: classes, calendar: calendar)
        Text(gap(crew))
            .font(.figtree(.subheadline, .semibold))
            .foregroundStyle(Theme.accentLine)
            .padding(.leading, 4)
        WeekGrid(days: days, classes: classes, today: calendar.startOfDay(for: now), calendar: calendar, openID: selected?.id) { c in
            Button { selectedID = selectedID == c.id ? nil : c.id } label: {
                MyClassSquare(item: c, minHeight: selected == nil ? 108 : 92)
                    .overlay {
                        if c.id == selectedID {
                            RoundedRectangle(cornerRadius: CalendarSquare.cornerRadius, style: .continuous)
                                .strokeBorder(Theme.ink, lineWidth: 2.5)
                        }
                    }
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("\(CrewCopy.weekday(c.start)), \(c.label), \(spoken(c))")
            .accessibilityHint(c.id == selectedID ? "Closes its card" : hint(c.mark))
            .accessibilityAddTraits(c.id == selectedID ? .isSelected : [])
            .accessibilityIdentifier("me.class")
        } card: {
            if let selected {
                ClassCard(item: selected, pointer: pointer(selected, days: days), now: now, close: { selectedID = nil },
                          openPhotos: { viewing = PhotoViewerRequest(classes: [selected]) },
                          tellCrews: { cancelling = Cancelling(request: $0) })
                    .id(selected.id)
                    .transition(.opacity)
            }
        }
        .padding(.top, 16)
        if classes.isEmpty {
            let timetable = FirstDay.timetable(now: now)
            EmptyWeek(timetable: timetable, triedAgain: triedAgain, now: now, calendar: calendar) {
                if timetable == .unknown { readTimetableAgain() } else { addingClasses = true }
            }
                .padding(.top, 16)
        }
        if selected == nil {
            if showsNumbers {
                StatsLine(stats: MeStats.make(memberID: CrewScreens.myID ?? AppDataModel.liveMember.id, crew: crew, now: now, calendar: calendar))
                    .padding(.top, 22)
                    .transition(.opacity)
            }
            badgeEntry(badges)
            YearbookList(entries: YearbookCenter.shared.entries(now: now)) { yearbook = $0 }
        }
    }

    private func readTimetableAgain() {
        let fix = FirstDay.readTimetableAgain()
        mendingTimetable = fix == .openTimetable
        triedAgain = fix != .none
        if fix == .none { Haptics.success() }
    }

    @ViewBuilder
    private func badgeEntry(_ entry: Unlocks.BadgeEntry?) -> some View {
        if let entry {
            BadgeShelfEntry(entry: entry, badges: model.stats?.badges ?? [],
                            worn: model.stats.map { social.wornBadges($0.me.id) } ?? []) { route = .badges }
                .padding(.top, 22)
                .transition(.opacity)
        }
    }

    /// "11% behind Jo" in the Crew on screen.
    private func gap(_ crew: CrewLook?) -> String {
        guard let crew, crew.standing?.neighbor != nil else { return "" }
        let text = crew.gapText
        return social.crewChoices.count > 1 && crew.standing?.gap != nil ? "\(text) in \(crew.name)" : text
    }

    /// The middle of the class's column, 0…1.
    private func pointer(_ c: CalendarClass, days: [Date]) -> CGFloat? {
        days.firstIndex { calendar.isDate($0, inSameDayAs: c.start) }.map { (CGFloat($0) + 0.5) / CGFloat(max(1, days.count)) }
    }

    private func spoken(_ c: CalendarClass) -> String {
        switch c.mark {
        case .photo: return "went, with a photo"
        case .went: return "went"
        case .missed: return "missed"
        case .unsure: return "unsure: were you there?"
        case .upcoming: return "coming up"
        case .off: return c.isCancelled ? "cancelled" : "off this week"
        case .noResult: return "not counted"
        }
    }

    private func hint(_ mark: ClassMark) -> String {
        switch mark {
        case .photo: return "Opens its card below, with your photo"
        case .went, .missed: return "Opens its card below"
        case .unsure: return "Answer below"
        case .upcoming, .off: return "More choices below"
        case .noResult: return "Says why below"
        }
    }

    // MARK: Month

    @ViewBuilder
    private func monthView(_ classes: [CalendarClass], interval: DateInterval, badges: Unlocks.BadgeEntry?, now: Date) -> some View {
        let isThisMonth = interval.contains(now)
        let name = interval.start.formatted(.dateTime.month(.wide))
        HStack(spacing: 0) {
            arrow(.chevronLeft, label: "Previous month", enabled: MeCalendar.earliest(now: now) < interval.start) { move(-1) }
            Text(calendar.isDate(interval.start, equalTo: now, toGranularity: .year) ? name
                 : interval.start.formatted(.dateTime.month(.wide).year()))
                .font(.figtree(size: 16, .semibold, relativeTo: .callout))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 88)
            arrow(.chevronRight, label: "Next month", enabled: !isThisMonth) { move(1) }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                SVGIcon.lock.stroked(size: 15, lineWidth: 2.2, round: false)
                Text("Only you see this").font(.figtree(.footnote))
            }
            .foregroundStyle(Theme.inkMute)
            .padding(.trailing, 12)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, -8)
        MonthGrid(rows: ClassCalendar.monthGrid(interval, classes: classes, calendar: calendar),
                  today: calendar.startOfDay(for: now), calendar: calendar, open: open)
            .padding(.top, 2)
        badgeEntry(badges)
        YearbookList(entries: YearbookCenter.shared.entries(now: now)) { yearbook = $0 }
    }

    private func arrow(_ icon: SVGIcon, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon.stroked(size: 20, lineWidth: 2.4)
                .foregroundStyle(enabled ? Theme.ink : Theme.inkFaint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func move(_ by: Int) {
        let start = Scoring.monthInterval(containing: month, calendar: calendar).start
        month = calendar.date(byAdding: .month, value: by, to: start) ?? month
    }

    private func open(_ d: MonthDay) {
        // Only photos: they open right away. A day with something else on it too lists its classes, each with its card.
        if d.classes.allSatisfy({ $0.mark == .photo }) { viewing = PhotoViewerRequest(classes: d.classes) } else { day = d }
    }
}

/// One of my classes on the week. Its photo is loaded and decoded away from the main thread.
private struct MyClassSquare: View {
    var item: CalendarClass
    var minHeight: CGFloat

    @State private var image: UIImage?

    var body: some View {
        CalendarSquare(state: state, className: item.shortLabel, minHeight: minHeight)
            .task(id: item.photoID) {
                image = nil
                if let id = item.photoID { image = await MyPhotos.load(id) }
            }
    }

    private var state: CalendarSquareState {
        switch item.mark {
        case .photo:
            return .wentWithPhoto(image ?? item.photoID.flatMap { MyPhotos.ready($0, label: item.label, crop: .square) })
        case .went: return .wentNoPhoto
        case .missed: return .missed
        case .unsure: return .unsure
        case .upcoming: return .upcoming
        case .off: return .notOnThisWeek
        case .noResult: return .noResult
        }
    }
}

/// My picture from this phone (the calendar works without a Crew too).
struct MyAvatar: View {
    var size: CGFloat

    var body: some View {
        if let image = ProfilePictureCache.shared.image(for: "\u{0}me", data: ProfilePictureStore.shared.data) {
            Avatar(image: image, size: size)
        } else {
            MemberAvatar(memberID: CrewScreens.myID ?? AppDataModel.liveMember.id, name: "", size: size)
        }
    }
}

/// A week without a class: when the next one is, that there's no timetable yet and the way to bring one in, or that
/// it can't be opened.
private struct EmptyWeek: View {
    var timetable: TimetableState
    var triedAgain: Bool
    var now: Date
    var calendar: Calendar
    /// What the button does.
    var act: () -> Void

    var body: some View {
        let words = FirstStepWords.emptyWeek(timetable, triedAgain: triedAgain, now: now, calendar: calendar)
        VStack(alignment: .leading, spacing: 14) {
            Text(words.text)
                .font(.figtree(.body))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("me.emptyWeek")
            if let button = words.button {
                Button(button, action: act)
                    .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                    .accessibilityIdentifier("me.addClasses")
            }
        }
        .padding(.leading, 4)
    }
}
