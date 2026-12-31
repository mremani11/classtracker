import SwiftUI
import ClassDomain
import ClassSync

/// Me (docs/design/calm/me-dark.jpg): my week as a calendar of squares with one count, the month one tap away (only
/// I see it), and a row each for the timetable, my badges and finished yearbooks. What my percentage is made of is
/// below them, quietly. Every photo I ever took is in the calendar.
struct MeTab: View {
    @Environment(\.isPageOnScreen) private var isOnScreen
    enum Span { case week, month }

    /// Where a square or a button leads.
    private enum Route: Hashable {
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
    /// The Timetable screen. For a timetable that can't be opened it says why and can mend it.
    @State private var showsTimetable = false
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
                case .settings: SettingsView()
                case .badges: BadgeShelfView()
                }
            }
        }
        .fullScreenCover(item: $viewing) { PhotoViewer(request: $0) }
        .addsClasses(isPresented: $addingClasses)
        .background {
            Color.clear.sheet(isPresented: $showsTimetable, onDismiss: { model.reload() }) {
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
                header(shown, now: now)
                count(countWords(shownClasses, in: shown, now: now))
                switch span {
                case .week: weekView(classes, week: week, now: now)
                case .month: monthView(shownClasses, interval: shown, now: now)
                }
                // A class's card is what counts while it's open.
                if span == .month || !classes.contains(where: { $0.id == selectedID }) {
                    rows(badges: badges, yearbooks: YearbookCenter.shared.entries(now: now), now: now)
                        .padding(.top, 22)
                    if span == .week { numbers(showsNumbers: showsNumbers, now: now) }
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

    private func header(_ interval: DateInterval, now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(titleWords(interval, now: now))
                .titleFont(size: 38, relativeTo: .largeTitle)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { route = .settings } label: {
                SVGIcon.settings.stroked(size: 24, lineWidth: 2)
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("me.settings")
        }
        .padding(.leading, 6)
        .padding(.top, 8)
    }

    /// "This week", "May", "May 2025".
    private func titleWords(_ interval: DateInterval, now: Date) -> String {
        if span == .week { return "This week" }
        return calendar.isDate(interval.start, equalTo: now, toGranularity: .year) ? interval.start.formatted(.dateTime.month(.wide))
            : interval.start.formatted(.dateTime.month(.wide).year())
    }

    private func countWords(_ classes: [CalendarClass], in interval: DateInterval, now: Date) -> String {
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

    /// "8 of 9 classes so far", and the way to the month (or back) next to it.
    private func count(_ text: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                countText(text).fixedSize()
                Spacer(minLength: 0)
                spanButton
            }
            VStack(alignment: .leading, spacing: 0) {
                countText(text)
                spanButton.padding(.leading, -10)
            }
        }
        .padding(.leading, 6)
        .frame(minHeight: 44)
    }

    private func countText(_ text: String) -> some View {
        Text(text)
            .font(.figtree(size: 18, relativeTo: .body))
            .foregroundStyle(Theme.inkSoft)
            .accessibilityIdentifier("me.count")
    }

    private var spanButton: some View {
        Button {
            selectedID = nil
            month = .now
            span = span == .week ? .month : .week
        } label: {
            Text(span == .week ? "Month" : "Week")
                .font(.figtree(size: 16, .semibold, relativeTo: .callout))
                .foregroundStyle(Theme.accentLine)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityHint(span == .week ? "Shows the whole month" : "Shows this week")
    }

    // MARK: Week

    @ViewBuilder
    private func weekView(_ classes: [CalendarClass], week: DateInterval, now: Date) -> some View {
        let selected = classes.first { $0.id == selectedID }
        let days = ClassCalendar.weekDays(of: week, classes: classes, calendar: calendar)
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
        .padding(.top, 12)
        if classes.isEmpty {
            let timetable = FirstDay.timetable(now: now)
            EmptyWeek(timetable: timetable, triedAgain: triedAgain, now: now, calendar: calendar) {
                if timetable == .unknown { readTimetableAgain() } else { addingClasses = true }
            }
                .padding(.top, 16)
        }
    }

    private func readTimetableAgain() {
        let fix = FirstDay.readTimetableAgain()
        showsTimetable = fix == .openTimetable
        triedAgain = fix != .none
        if fix == .none { Haptics.success() }
    }

    // MARK: The rows

    private func rows(badges: Unlocks.BadgeEntry?, yearbooks: [YearbookCenter.Entry], now: Date) -> some View {
        VStack(spacing: 0) {
            MeRow(icon: .calendar, title: "Timetable", value: FirstDay.timetable(now: now) == .unknown ? "Can’t be opened" : "") {
                showsTimetable = true
            }
            .accessibilityIdentifier("me.timetable")
            if let badges {
                MeRow(icon: .star, title: "Badges", value: badgeValue(badges)) { route = .badges }
                    .overlay(alignment: .top) { MeRow.divider }
                    .accessibilityIdentifier("me.badges")
                    .transition(.opacity)
            }
            ForEach(yearbooks) { entry in
                let title = entry.book.map(YearbookCopy.title) ?? "Ready to open"
                MeRow(icon: .book, title: "Yearbook", value: yearbooks.count > 1 ? "\(entry.crewName), \(title)" : title) { yearbook = entry }
                    .overlay(alignment: .top) { MeRow.divider }
                    .accessibilityIdentifier("me.yearbook")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// How many kinds I have. Before the first one: which is close.
    private func badgeValue(_ entry: Unlocks.BadgeEntry) -> String {
        switch entry {
        case .close(let goal): return "\(BadgeWords.title(goal.kind)) is close"
        case .mine:
            // One I wear can be from another Crew.
            let worn = model.stats.map { social.wornBadges($0.me.id) } ?? []
            return "\(Set(Badges.tallies(model.stats?.badges ?? []).map(\.kind) + worn).count)"
        }
    }

    /// What the Board's percentage is made of, and the longer run.
    private func numbers(showsNumbers: Bool, now: Date) -> some View {
        let crew = CrewScreens.crew(social.selectedCrewID, now: now).map { FakePreview.firstDay($0) }
        let id = CrewScreens.myID ?? AppDataModel.liveMember.id
        let made = crew.map { BoardWords.week(of: id, in: $0, now: now, calendar: calendar) } ?? ""
        let gap = self.gap(crew)
        return VStack(alignment: .leading, spacing: 8) {
            if showsNumbers {
                if !made.isEmpty { BoardLine(words: made).accessibilityElement(children: .combine) }
                if !gap.isEmpty { Text(gap) }
                StatsLine(stats: MeStats.make(memberID: id, crew: crew, now: now, calendar: calendar)).padding(.horizontal, -4)
            }
        }
        .font(.figtree(.subheadline))
        .foregroundStyle(Theme.inkSoft)
        .padding(.horizontal, 6)
        .padding(.top, 20)
        .transition(.opacity)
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
    private func monthView(_ classes: [CalendarClass], interval: DateInterval, now: Date) -> some View {
        let isThisMonth = interval.contains(now)
        HStack(spacing: 0) {
            arrow(.chevronLeft, label: "Previous month", enabled: MeCalendar.earliest(now: now) < interval.start) { move(-1) }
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

/// "(calendar) Timetable        ›" on Me.
private struct MeRow: View {
    var icon: SVGIcon
    var title: String
    var value = ""
    var action: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    static var divider: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    var body: some View {
        // With very large text the value goes under the title, so no word is cut in two.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        Button(action: action) {
            HStack(spacing: 14) {
                icon.stroked(size: 21, lineWidth: 2).foregroundStyle(Theme.inkSoft)
                layout {
                    Text(title).font(.figtree(size: 17, .semibold, relativeTo: .body)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !value.isEmpty {
                        Text(value).font(.figtree(size: 15, relativeTo: .subheadline)).foregroundStyle(Theme.inkMute)
                            .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                    }
                }
                SVGIcon.chevronRight.stroked(size: 17, lineWidth: 2.2).foregroundStyle(Theme.inkMute)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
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
