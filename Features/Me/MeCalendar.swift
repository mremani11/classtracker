import SwiftUI
import ClassDomain
import ClassSync

/// My classes for the calendar: results, what's coming and my archive's photos. The rules are
/// `ClassCalendar` (tested); this only reads the stores.
@MainActor
enum MeCalendar {
    static func classes(in interval: DateInterval, now: Date) -> [CalendarClass] {
        if FakePreview.home == .firstClasses { return [] }
        let model = AppDataModel.shared
        _ = model.lastLoaded   // `NotOnThisWeekStore` isn't observed; every change to it reloads the model
        let photos = PhotoStore.shared.library.photos.map {
            CalendarPhoto(id: $0.id, sessionID: $0.occurrenceID, label: $0.className, takenAt: $0.takenAt)
        }
        let planned = NotOnThisWeekStore.classes(in: interval, now: now)
        let list = ClassCalendar.classes(sessions: Array(model.mySessions.values), planned: planned, photos: photos,
                                         cancelled: CrewScreens.myCancelledClasses,
                                         predating: DataFlags.useFakeData ? [] : ResultBackfill.predating(planned),
                                         results: model.results,
                                         in: interval, at: now)
        return withPreviews(list, now: now)
    }

    /// Fake data: classes in a state that depends on the day or on luck.
    private static func withPreviews(_ list: [CalendarClass], now: Date) -> [CalendarClass] {
        var list = FakePreview.unsureClass ? withUnsureClass(list, now: now) : list
        if FakePreview.classWithoutResult, let i = list.firstIndex(where: { $0.end <= now && !$0.classID.isEmpty }) {
            list[i] = CalendarClass(id: list[i].id, classID: list[i].classID, label: list[i].label, start: list[i].start, end: list[i].end,
                                    mark: .noResult)
        }
        return list
    }

    /// Fake data, "Were you there?": my latest finished class of the week asks, until I answer.
    private static func withUnsureClass(_ list: [CalendarClass], now: Date) -> [CalendarClass] {
        var list = list
        guard let i = list.lastIndex(where: { $0.end <= now && !$0.classID.isEmpty && $0.mark != .off && $0.mark != .missed })
        else { return list }
        list[i].photoID = nil
        list[i].photoIDs = []
        list[i].mark = ResolutionStore.shared.get(list[i].id)?.note == nil ? .unsure : .went
        return list
    }

    /// How far back the months go: my first class or photo.
    static func earliest(now: Date) -> Date {
        let sessions = AppDataModel.shared.mySessions.values.map(\.scheduledStart)
        let photos = PhotoStore.shared.library.photos.map(\.takenAt)
        return (sessions + photos).min() ?? now
    }
}

// MARK: - The week

/// Days across, each day's classes down. The card of a class opens right under the class's row, so that its
/// pointer touches that class and no other.
struct WeekGrid<Square: View, Card: View>: View {
    var days: [Date]
    var classes: [CalendarClass]
    var today: Date
    var calendar: Calendar
    /// The class `card` is about.
    var openID: String?
    @ViewBuilder var square: (CalendarClass) -> Square
    @ViewBuilder var card: Card

    var body: some View {
        let byDay = days.map { day in classes.filter { calendar.isDate($0.start, inSameDayAs: day) } }
        let openRow = openID.flatMap { ClassCalendar.row(of: $0, in: classes, calendar: calendar) }
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(days.indices, id: \.self) { d in
                    heading(days[d])
                        .frame(maxWidth: .infinity)
                        .accessibilitySortPriority(order(d))
                }
            }
            .weekTextSize()
            ForEach(0..<(byDay.map(\.count).max() ?? 0), id: \.self) { r in
                HStack(alignment: .top, spacing: 6) {
                    ForEach(days.indices, id: \.self) { d in
                        if r < byDay[d].count {
                            square(byDay[d][r])
                                .id(byDay[d][r].id)
                                .frame(maxWidth: .infinity)
                                .accessibilitySortPriority(order(d, row: r))
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 0).accessibilityHidden(true)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .weekTextSize()
                if r == openRow {
                    card
                        .padding(.top, 8)   // for the pointer
                        .padding(.bottom, 6)
                        .accessibilityElement(children: .contain)
                        .accessibilitySortPriority(order(openDay, row: r) - 0.5)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var openDay: Int {
        guard let open = classes.first(where: { $0.id == openID }) else { return 0 }
        return days.firstIndex { calendar.isDate($0, inSameDayAs: open.start) } ?? 0
    }

    /// VoiceOver reads day by day, and the card right after its class.
    private func order(_ day: Int, row: Int = -1) -> Double { -Double(day * 100 + row + 1) }

    private func heading(_ day: Date) -> some View {
        Text(day.formatted(.dateTime.weekday(.abbreviated)))
            .font(.figtree(.footnote, day == today ? .bold : .medium))
            .foregroundStyle(day == today ? Theme.ink : Theme.inkMute)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityLabel(CrewCopy.weekday(day) + (day == today ? ", today" : ""))
    }
}

extension WeekGrid where Card == EmptyView {
    /// A week without cards (a friend's).
    init(days: [Date], classes: [CalendarClass], today: Date, calendar: Calendar, @ViewBuilder square: @escaping (CalendarClass) -> Square) {
        self.init(days: days, classes: classes, today: today, calendar: calendar, openID: nil, square: square, card: { EmptyView() })
    }
}

private extension View {
    /// Seven words can't grow side by side; the full name is read out and on the class's card.
    func weekTextSize() -> some View { dynamicTypeSize(...DynamicTypeSize.xxLarge) }
}

/// A square filled by a photo view (a friend's photo loads on its own; mine is a `CalendarSquare`).
struct PhotoSquare<Photo: View>: View {
    var label: String
    var minHeight: CGFloat = 108
    @ViewBuilder var photo: Photo

    var body: some View {
        Text(label)
            .font(.figtree(size: 13, .semibold, relativeTo: .caption))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, CalendarSquare.textInset)
            .padding(.bottom, 9)
            .frame(maxWidth: .infinity)
            .photoScrim(.bottom, fade: 30, atEdge: 0.6)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottom)
            .background { photo }
            .clipShape(RoundedRectangle(cornerRadius: CalendarSquare.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), went, with a photo")
    }
}

// MARK: - The month

struct MonthGrid: View {
    var rows: [[MonthDay?]]
    var today: Date
    var calendar: Calendar
    var open: (MonthDay) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(weekdays, id: \.self) { name in
                    Text(name)
                        .font(.figtree(.footnote, .medium))
                        .foregroundStyle(Theme.inkMute)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 6) {
                    ForEach(rows[r].indices, id: \.self) { c in
                        if let day = rows[r][c] {
                            if day.classes.isEmpty {
                                MonthSquare(day: day, isToday: day.date == today, calendar: calendar)
                            } else {
                                Button { open(day) } label: {
                                    MonthSquare(day: day, isToday: day.date == today, calendar: calendar)
                                }
                                .buttonStyle(.pressable)
                            }
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 70).accessibilityHidden(true)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Mon, Tue … for as many columns as there are.
    private var weekdays: [String] {
        let symbols = calendar.shortWeekdaySymbols   // Sunday first
        return (0..<(rows.first?.count ?? 5)).map { symbols[($0 + 1) % 7] }
    }
}

/// One day of the month (design README, "Month"): a photo wins; went without one is apricot with the
/// mark; only a fully missed day is grey. A miss on another day is a small ✕ in the corner.
struct MonthSquare: View {
    var day: MonthDay
    var isToday: Bool
    var calendar: Calendar

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }
    private var number: Int { calendar.component(.day, from: day.date) }

    var body: some View {
        Text("\(number)")
            .font(.figtree(.footnote, .bold))
            .foregroundStyle(textColor)
            .padding(.leading, 10)
            .padding(.top, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if day.mark == .photo { PhotoScrim(edge: .top, fade: 24, atEdge: 0.6).padding(.bottom, -24) }
            }
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .top)
            .overlay(alignment: .bottomTrailing) { symbol }
            .overlay(alignment: .topTrailing) {
                if day.missed > 0 {
                    Text("✕")
                        .font(.bricolage(size: 13, relativeTo: .caption))
                        .foregroundStyle(Theme.onMissed)
                        .frame(width: 22, height: 22)
                        .background(Theme.missed, in: Circle())
                        .padding(6)
                }
            }
            .background { fill }
            .clipShape(shape)
            .overlay { outline }
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
    }

    @ViewBuilder
    private var symbol: some View {
        switch day.mark {
        case .went:
            LogoMark().fill(Theme.onAccent).frame(width: 18, height: 24).padding(.trailing, 10).padding(.bottom, 8)
        case .missed:
            Text("✕").titleFont(size: 19, relativeTo: .headline).foregroundStyle(Theme.onMissed).padding(.trailing, 10).padding(.bottom, 7)
        case .unsure:
            Text("?").titleFont(size: 19, relativeTo: .headline).foregroundStyle(Theme.accentLine).padding(.trailing, 10).padding(.bottom, 7)
        case .off:
            Text("Off").font(.figtree(.caption, .semibold)).foregroundStyle(Theme.inkMute).padding(.trailing, 10).padding(.bottom, 8)
        case .photo, .upcoming, .noResult, nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var fill: some View {
        switch day.mark {
        case .photo:
            if let photo = day.classes.first(where: { $0.mark == .photo }), let id = photo.photoID {
                MyPhotoView(photoID: id, label: photo.label)
            }
        case .went: Theme.accent
        case .missed: Theme.missed
        case .noResult: Theme.card
        case .unsure, .upcoming, .off, nil: Color.clear
        }
    }

    @ViewBuilder
    private var outline: some View {
        if isToday {
            shape.strokeBorder(Theme.ink, lineWidth: 2)
        } else if day.mark == .unsure {
            shape.strokeBorder(Theme.accentLine, lineWidth: 2)
        } else if day.mark == .upcoming || day.mark == .off {
            shape.strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        }
    }

    private var textColor: Color {
        switch day.mark {
        case .photo: return .white
        case .went: return Theme.onAccent
        case .missed: return Theme.onMissed
        case .unsure, .upcoming: return Theme.ink
        case .off, .noResult, nil: return Theme.inkMute
        }
    }

    private var spoken: String {
        let date = day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        var parts = [date + (isToday ? ", today" : "")]
        switch day.mark {
        case .photo: parts.append("went, with a photo")
        case .went: parts.append("went")
        case .missed: parts.append("missed")
        case .unsure: parts.append("unsure")
        case .upcoming: parts.append("coming up")
        case .off: parts.append("off")
        case .noResult: parts.append("not counted")
        case nil: parts.append("no class")
        }
        if day.missed > 0 { parts.append("missed \(day.missed)") }
        return parts.joined(separator: ", ")
    }
}

/// The classes of a day without photos, from the month. A tap opens the same card as on the week, right under
/// the class.
struct DaySheet: View {
    var day: MonthDay
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var viewing: PhotoViewerRequest?
    @State private var cancelling: Cancelling?

    private struct Cancelling: Identifiable {
        var request: CancellationRequest
        var id: String { request.sessionID }
    }

    init(day: MonthDay) {
        self.day = day
        _selectedID = State(initialValue: day.classes.count == 1 ? day.classes[0].id : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(classes(now: .now)) { c in
                        let isOpen = c.id == selectedID
                        Button { selectedID = isOpen ? nil : c.id } label: { row(c, isOpen: isOpen) }
                            .buttonStyle(.pressable)
                            .accessibilityAddTraits(isOpen ? .isSelected : [])
                            .accessibilityHint(isOpen ? "Closes its card" : "Opens its card below")
                        if isOpen {
                            ClassCard(item: c, pointer: 0.5, now: .now, close: { selectedID = nil },
                                      openPhotos: { viewing = PhotoViewerRequest(classes: [c]) },
                                      tellCrews: { cancelling = Cancelling(request: $0) })
                                .padding(.top, 8)
                                .padding(.bottom, 6)
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.bar)
            .navigationTitle(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .showsFeedback()
        .fullScreenCover(item: $viewing) { PhotoViewer(request: $0) }
        .background {
            Color.clear.sheet(item: $cancelling) { PostCancellationView(request: $0.request) }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(34)
        .presentationDragIndicator(.visible)
    }

    /// The day's classes as they are now: an answer given here changes them.
    private func classes(now: Date) -> [CalendarClass] {
        guard let first = day.classes.first, let last = day.classes.last else { return [] }
        let live = MeCalendar.classes(in: DateInterval(start: first.start, end: last.start.addingTimeInterval(1)), now: now)
        return day.classes.map { c in live.first { $0.id == c.id } ?? c }
    }

    private func row(_ c: CalendarClass, isOpen: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(c.label).font(.figtree(size: 16, .bold, relativeTo: .callout)).foregroundStyle(Theme.ink)
                Text(CrewCopy.time(c.start)).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            }
            Spacer()
            Text(word(c)).font(.figtree(.subheadline, .semibold)).foregroundStyle(Theme.inkSoft)
            SVGIcon.chevronRight.stroked(size: 16, lineWidth: 2.2).foregroundStyle(Theme.inkMute)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func word(_ c: CalendarClass) -> String {
        switch c.mark {
        case .photo, .went: return "Went"
        case .missed: return "✕ Missed"
        case .unsure: return "? Unsure"
        case .upcoming: return "Coming up"
        case .off: return c.isCancelled ? "Cancelled" : "Off"
        case .noResult: return "Not counted"
        }
    }
}

// MARK: - The numbers

/// "92% season", "6 week streak", "3 weeks won".
struct MeStats: Equatable {
    var percent: String
    /// "season", or "this month" while the Crew has no season.
    var percentLabel: String
    var weekStreak: Int
    var weeksWon: Int?

    @MainActor
    static func make(memberID: String, crew: CrewLook?, now: Date, calendar: Calendar) -> MeStats {
        let sessions = crew?.snapshot != nil ? crew?.sessions ?? []
            : AppDataModel.shared.mySessions.values.sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
        let season = AppDataModel.shared.stats?.season.flatMap { $0.contains(now) ? $0 : nil }
        // The whole history, grouped by week: only when something in it changed.
        let key = Key(sessions: sessions, memberIDs: crew?.memberIDs, season: season,
                      month: Scoring.monthInterval(containing: now, calendar: calendar).start)
        return known.value("\(crew?.id ?? "")|\(memberID)", key: key, now: now, until: {
            Standings.goodUntil(sessions, at: now, calendar: calendar)
        }) {
            compute(memberID: memberID, crew: crew, sessions: sessions, season: season, now: now, calendar: calendar)
        }
    }

    private struct Key: Equatable {
        var sessions: [SessionSummary]
        var memberIDs: [String]?
        var season: Season?
        var month: Date
    }

    @MainActor private static let known = Memo<Key, MeStats>()
    /// How often they were worked out (for tests).
    @MainActor static var made: Int { known.made }

    private static func compute(memberID: String, crew: CrewLook?, sessions: [SessionSummary], season: Season?, now: Date,
                                calendar: Calendar) -> MeStats {
        let line = Scoring.score(for: memberID, sessions: sessions,
                                 in: season?.interval ?? Scoring.monthInterval(containing: now, calendar: calendar), at: now)
        return MeStats(percent: CrewCopy.percent(line), percentLabel: season == nil ? "this month" : "season",
                       weekStreak: Standings.weekStreak(for: memberID, sessions: sessions, calendar: calendar, at: now),
                       weeksWon: crew.map {
                           Standings.weeksWon(by: memberID, memberIDs: $0.memberIDs, sessions: sessions, calendar: calendar, at: now)
                       })
    }
}

struct StatsLine: View {
    var stats: MeStats

    var body: some View {
        // Side by side as drawn; one under the other when the text is large.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                stat(stats.percent, stats.percentLabel)
                Spacer(minLength: 8)
                stat("\(stats.weekStreak)", "week streak")
                Spacer(minLength: 8)
                if let won = stats.weeksWon { stat("\(won)", won == 1 ? "week won" : "weeks won") }
            }
            VStack(alignment: .leading, spacing: 4) {
                stat(stats.percent, stats.percentLabel)
                stat("\(stats.weekStreak)", "week streak")
                if let won = stats.weeksWon { stat("\(won)", won == 1 ? "week won" : "weeks won") }
            }
        }
        .padding(.horizontal, 4)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(value).font(.figtree(.subheadline, .bold)).foregroundStyle(Theme.ink)
            Text(label).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
