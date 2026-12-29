import Foundation

/// What a square on the Me calendar (or a friend's page) shows; see "Calendar squares" in
/// `docs/design/README.md`.
public enum ClassMark: String, Sendable, Hashable, CaseIterable {
    case photo
    case went
    case missed
    /// "Were you there?"
    case unsure
    case upcoming
    /// Not on this week, or cancelled.
    case off
    /// Over and not counted: from before it was in my timetable, or nobody knows how it went
    /// (`CalendarClass.missing`).
    case noResult
}

/// One class on the calendar.
public struct CalendarClass: Sendable, Hashable, Identifiable {
    /// The occurrence id (`SessionSummary.id`, `PlannedClass.id`).
    public var id: String
    /// Empty for a photo whose class is no longer in the timetable.
    public var classID: String
    public var label: String
    public var start: Date
    public var end: Date
    public var mark: ClassMark
    /// The photo to draw, when there is one.
    public var photoID: String?
    /// Every photo taken in it, whatever its mark (a class can be cancelled with me sitting in it).
    public var photoIDs: [String]
    /// Off because it was cancelled, not because its owner marked it "Not on this week".
    public var isCancelled: Bool
    /// Why nobody knows how it went (with `noResult`). With `unsure`: its result is lost, and I can still say.
    public var missing: MissingResult?
    /// The note that settled it ("Phone died, I was there").
    public var note: String?

    public init(id: String, classID: String, label: String, start: Date, end: Date, mark: ClassMark,
                photoID: String? = nil, photoIDs: [String]? = nil, isCancelled: Bool = false, note: String? = nil) {
        self.id = id
        self.classID = classID
        self.label = label
        self.start = start
        self.end = end
        self.mark = mark
        self.photoID = photoID
        self.photoIDs = photoIDs ?? (photoID.map { [$0] } ?? [])
        self.isCancelled = isCancelled
        self.note = note
    }

    public var shortLabel: String { ClassLabel.short(label) }
}

/// A photo in my archive, for the calendar.
public struct CalendarPhoto: Sendable, Hashable {
    public var id: String
    public var sessionID: String
    public var label: String
    public var takenAt: Date

    public init(id: String, sessionID: String, label: String, takenAt: Date) {
        self.id = id
        self.sessionID = sessionID
        self.label = label
        self.takenAt = takenAt
    }
}

/// One square of the month: one per day.
public struct MonthDay: Sendable, Hashable, Identifiable {
    /// Midnight of the day.
    public var date: Date
    /// Nil: no class that day.
    public var mark: ClassMark?
    /// Classes missed on a day that isn't all missed: the small ✕ in the corner.
    public var missed: Int
    public var photoID: String?
    public var classes: [CalendarClass]

    public init(date: Date, mark: ClassMark?, missed: Int, photoID: String?, classes: [CalendarClass]) {
        self.date = date
        self.mark = mark
        self.missed = missed
        self.photoID = photoID
        self.classes = classes
    }

    public var id: Date { date }
}

public enum ClassCalendar {
    /// The square for a finished (or marked) class. Nil for a test class: it isn't on the calendar.
    /// The same rules as the score (`SessionSummary.scoringState`).
    public static func mark(for s: SessionSummary, at now: Date) -> ClassMark? {
        switch s.scoringState(at: now) {
        case .cancelled: return .off
        case .test: return nil
        case .pending: return s.scheduledEnd > now ? .upcoming : .unsure
        case .counted(attended: true): return s.photoID != nil ? .photo : .went
        case .counted(attended: false): return .missed
        }
    }

    /// My classes starting in `interval`, in order: the ones with a result, the ones still coming
    /// (`planned`), and photos whose class is no longer in the timetable (nothing saved disappears).
    ///
    /// A photo gives a class its result at once. Without one it comes when the photo window closes, 5 minutes
    /// after the end; until then the class is still "coming up". After that it asks "Were you there?", also while
    /// the tracker is still finishing its record. After 24 hours it's too late to answer: missed, but only when
    /// results are loaded and readable, so that having none means something (`ResultsState.missing`).
    ///
    /// - Parameters:
    ///   - cancelled: ids of classes I said are cancelled. One that's still coming has no session yet to
    ///     say so.
    ///   - predating: ids of planned classes that started before they were in my timetable. They never get
    ///     a result.
    ///   - results: whether no result means anything.
    public static func classes(sessions: [SessionSummary], planned: [PlannedClass], photos: [CalendarPhoto] = [],
                               cancelled: Set<String> = [], predating: Set<String> = [],
                               results: ResultsState = .complete, in interval: DateInterval, at now: Date) -> [CalendarClass] {
        func inside(_ d: Date) -> Bool { interval.start <= d && d < interval.end }
        var byID: [String: CalendarClass] = [:]
        for p in planned where inside(p.scheduledStart) && !p.isTest {
            let isCancelled = cancelled.contains(p.id) && !p.notOnThisWeek
            let isOpen = now <= Attendance.photoWindow(scheduledStart: p.scheduledStart, scheduledEnd: p.scheduledEnd).end
            let missing = isOpen || predating.contains(p.id) ? nil : results.missing(p.id, scheduledEnd: p.scheduledEnd, at: now)
            let open: ClassMark = isOpen ? .upcoming : predating.contains(p.id) ? .noResult
                : Attendance.canAnswer(scheduledEnd: p.scheduledEnd, at: now) ? .unsure : missing != nil ? .noResult : .missed
            byID[p.id] = CalendarClass(id: p.id, classID: p.classID, label: p.classLabel, start: p.scheduledStart,
                                       end: p.scheduledEnd, mark: p.notOnThisWeek || isCancelled ? .off : open,
                                       isCancelled: isCancelled)
            if open == byID[p.id]?.mark { byID[p.id]?.missing = missing }
        }
        for s in sessions where inside(s.scheduledStart) {
            guard let mark = mark(for: s, at: now) else { continue }
            byID[s.id] = CalendarClass(id: s.id, classID: s.classID, label: s.classLabel, start: s.scheduledStart,
                                       end: s.scheduledEnd, mark: mark, photoID: mark == .photo ? s.photoID : nil,
                                       photoIDs: s.photoID.map { [$0] } ?? [], isCancelled: s.isCancelled && !s.notOnThisWeek,
                                       note: mark == .went && s.proof.contains(.note)
                                           ? s.resolutionNote?.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        }
        let withResult = Set(sessions.map(\.id))
        for p in photos.sorted(by: { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }) {
            if var c = byID[p.sessionID] {
                if !c.photoIDs.contains(p.id) { c.photoIDs.append(p.id) }
                // Taken in a class without a result yet (it's still on): the photo shows at once.
                let isOpen = c.mark == .upcoming || c.mark == .noResult || ((c.mark == .unsure || c.mark == .missed) && !withResult.contains(c.id))
                if c.photoID == nil, isOpen {
                    c.mark = .photo
                    c.missing = nil
                    c.photoID = p.id
                }
                byID[p.sessionID] = c
            } else if inside(p.takenAt) {
                byID[p.sessionID] = CalendarClass(id: p.sessionID, classID: "", label: p.label, start: p.takenAt,
                                                  end: p.takenAt, mark: .photo, photoID: p.id)
            }
        }
        return byID.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// Midnights of the days to draw for a week: Monday to Friday, and the weekend up to its last day
    /// with a class.
    public static func weekDays(of week: DateInterval, classes: [CalendarClass], calendar: Calendar) -> [Date] {
        let last = lastColumn(classes, calendar: calendar)
        return (0...last).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }

    /// Which class of its day this is, from the top: 0 is the first. Nil: it isn't one of them.
    public static func row(of id: String, in classes: [CalendarClass], calendar: Calendar) -> Int? {
        guard let item = classes.first(where: { $0.id == id }) else { return nil }
        return classes.filter { calendar.isDate($0.start, inSameDayAs: item.start) }.firstIndex { $0.id == id }
    }

    /// 4 (Friday), 5 or 6: the last weekday column needed, Monday = 0.
    static func lastColumn(_ classes: [CalendarClass], calendar: Calendar) -> Int {
        max(4, classes.map { column($0.start, calendar: calendar) }.max() ?? 0)
    }

    /// Monday = 0 … Sunday = 6.
    static func column(_ date: Date, calendar: Calendar) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 }

    /// The month as rows of weeks, Monday first; nil where the month hasn't started or is over. Five
    /// columns, or more when there are weekend classes.
    public static func monthGrid(_ month: DateInterval, classes: [CalendarClass], calendar: Calendar) -> [[MonthDay?]] {
        let columns = lastColumn(classes, calendar: calendar) + 1
        let byDay = Dictionary(grouping: classes) { calendar.startOfDay(for: $0.start) }
        var rows: [[MonthDay?]] = []
        var weekStart = Scoring.weekInterval(containing: month.start, calendar: calendar).start
        while weekStart < month.end {
            let row = (0..<columns).map { c -> MonthDay? in
                guard let date = calendar.date(byAdding: .day, value: c, to: weekStart),
                      month.start <= date, date < month.end else { return nil }
                return day(date, classes: byDay[date] ?? [])
            }
            if row.contains(where: { $0 != nil }) { rows.append(row) }
            weekStart = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? month.end
        }
        return rows
    }

    /// A photo wins; went without a photo comes next; only a fully missed day is grey. A miss on any
    /// other day is the small ✕.
    static func day(_ date: Date, classes: [CalendarClass]) -> MonthDay {
        let missed = classes.filter { $0.mark == .missed }.count
        let marks = Set(classes.map(\.mark))
        // The day shows the first of these it has.
        let mark = [ClassMark.photo, .went, .unsure, .upcoming, .missed, .off, .noResult].first { marks.contains($0) }
        return MonthDay(date: date, mark: mark, missed: mark == .missed ? 0 : missed,
                        photoID: classes.first { $0.mark == .photo }?.photoID, classes: classes)
    }

    /// "8 of 9": classes went to, and classes counted so far.
    public static func score(_ classes: [CalendarClass]) -> (went: Int, counted: Int) {
        let went = classes.filter { !$0.classID.isEmpty && ($0.mark == .photo || $0.mark == .went) }.count
        return (went, went + classes.filter { $0.mark == .missed }.count)
    }

    public static func left(_ classes: [CalendarClass]) -> Int { classes.filter { $0.mark == .upcoming }.count }
}

/// Course names on small squares: "BIO 201" reads "BIO". Names without a course code stay whole.
public enum ClassLabel {
    public static func short(_ label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = trimmed.prefix { $0.isLetter }
        guard (2...5).contains(code.count), code.allSatisfy(\.isUppercase) else { return trimmed }
        let rest = trimmed.dropFirst(code.count).drop { $0 == " " || $0 == "-" }
        return rest.first?.isNumber == true ? String(code) : trimmed
    }
}
