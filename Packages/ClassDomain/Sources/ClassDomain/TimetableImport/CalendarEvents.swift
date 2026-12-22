import Foundation

/// One event from the phone's calendars, as a plain value.
public struct CalendarEvent: Sendable, Hashable {
    /// How the event repeats, when the calendar says so.
    public enum Rule: Sendable, Hashable {
        /// Every `n` weeks. A daily event is `.weekly(1)` on each of its days.
        case weekly(Int)
        case other
    }

    public var title: String
    public var location: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var isCancelled: Bool
    /// This one was changed apart from its series.
    public var isDetached: Bool
    /// When it would have been, for one that was moved.
    public var originalStart: Date?
    /// Nil = the calendar has no rule for it: a single event, or a school calendar that lists each class.
    public var rule: Rule?
    /// The weekdays of the rule. Empty = the weekday of the event.
    public var ruleWeekdays: Set<Int>
    /// The first event of the series, when known.
    public var seriesStart: Date?
    /// The series has no events after this moment.
    public var seriesEnd: Date?
    /// The series ends after this many times.
    public var count: Int?

    public init(title: String, location: String? = nil, start: Date, end: Date, isAllDay: Bool = false,
                isCancelled: Bool = false, isDetached: Bool = false, originalStart: Date? = nil, rule: Rule? = nil,
                ruleWeekdays: Set<Int> = [], seriesStart: Date? = nil, seriesEnd: Date? = nil, count: Int? = nil) {
        self.title = title
        self.location = location
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.isCancelled = isCancelled
        self.isDetached = isDetached
        self.originalStart = originalStart
        self.rule = rule
        self.ruleWeekdays = ruleWeekdays
        self.seriesStart = seriesStart
        self.seriesEnd = seriesEnd
        self.count = count
    }

    /// Its length on the clock, also on the night the clocks change.
    func minutes(calendar: Calendar) -> Int {
        guard calendar.isDate(start, inSameDayAs: end) else { return Int(end.timeIntervalSince(start) / 60) }
        return ClassTime.minute(of: end, calendar: calendar) - ClassTime.minute(of: start, calendar: calendar)
    }

    /// When the series stops.
    enum SeriesEnd: Hashable {
        case on(CalendarDay)
        /// It goes on, as far as the calendar knows.
        case never
        /// After a number of times, and we don't know since when.
        case unknown
    }

    /// The last day this event's series can be on.
    func lastDay(calendar: Calendar) -> SeriesEnd {
        if let seriesEnd {
            let day = CalendarDay(seriesEnd, calendar: calendar)
            // A series split "from Monday on" ends just before that Monday's class. Midnight is just a date.
            let minute = ClassTime.minute(of: start, calendar: calendar)
            if let midnight = day.date(in: calendar), seriesEnd != midnight,
               let thatDay = ClassTime.session(on: midnight, startMinute: minute, endMinute: minute + 1, calendar: calendar), thatDay.start > seriesEnd,
               let before = calendar.date(byAdding: .day, value: -1, to: midnight) {
                return .on(CalendarDay(before, calendar: calendar))
            }
            return .on(day)
        }
        guard let count else { return .never }
        guard case .weekly(let interval)? = rule, interval > 0, count > 0, let seriesStart else { return .unknown }
        let weekdays = ruleWeekdays.isEmpty ? [calendar.component(.weekday, from: seriesStart)] : ruleWeekdays
        let firstWeek = Scoring.weekInterval(containing: seriesStart, calendar: calendar).start
        var left = count, day = calendar.startOfDay(for: seriesStart)
        // Twenty years of days at most: a rule we can't follow stays unknown.
        for _ in 0..<7_400 {
            if weekdays.contains(calendar.component(.weekday, from: day)) {
                let days = calendar.dateComponents([.day], from: firstWeek, to: day).day ?? 0
                if (days / 7) % interval == 0 { left -= 1 }
                if left == 0 { return .on(CalendarDay(day, calendar: calendar)) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return .unknown
    }
}

/// What the title of an event says.
struct EventTitle {
    /// The course, when the title is about one: "BIO 201 - Introduction to Biology", "Introduction to
    /// Biology (BIO 201)". Not "Therapy, APT 204" or "Counseling - SSB 210".
    var course: String?
    /// "BIO 201 …", "Lecture BIO 201": only then it's probably a class. A code further on can be a room.
    var startsWithCourse = false
    /// The course with its kind of class ("BIO 201 lab"), else the title.
    var name: String
    /// The title without "Canceled:".
    var full: String
    /// What it says besides the course: "Introduction to Biology", "Office hours".
    var rest: String
    var isCancelled: Bool
    /// An exam, office hours, a deadline, an appointment.
    var isActivity: Bool
    /// Words that make a single event something else than a class ("Test", "Study with Jo").
    var mayBeActivity: Bool

    init(_ title: String) {
        isCancelled = CourseText.isCancelled(title)
        let changes = Self.changes.matches(in: title).map(\.range)
        full = isCancelled || !changes.isEmpty ? CourseText.withoutCancelled(title.blanking(changes))
            : title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        isActivity = CourseText.activity(in: full) != nil || (!CourseText.codes(in: full).isEmpty && CourseText.isStudying(event: full))
        mayBeActivity = CourseText.mayBeActivity(full)
        let code = CourseText.codes(in: full).first { !$0.isWeak }
        let text = full, isFirst = code.map { Self.isFirst($0, text) } ?? false
        startsWithCourse = isFirst
        if let code, isFirst || (CourseText.isSubject(code.prefix) && Self.isBeside(code, text)) {
            course = code.name
            name = code.name + (CourseText.component(in: full).map { " " + $0 } ?? "")
            let words = CourseText.withoutComponent(CourseText.withoutSection(full.blanking([code.range])))
            rest = words.filter(\.isLetter).isEmpty ? "" : words
            isActivity = isActivity || CourseText.isAppointment(rest: rest)
        } else {
            name = full
            rest = ""
        }
    }

    /// The code is at the start, or after "Lecture".
    private static func isFirst(_ code: CourseText.Code, _ text: String) -> Bool {
        let before = text.slice(NSRange(location: 0, length: code.range.location))
        return !before.contains { $0.isLetter || $0.isNumber } || CourseText.isSectionOnly(before)
    }

    /// The code is in brackets, or after a dash or colon.
    private static func isBeside(_ code: CourseText.Code, _ text: String) -> Bool {
        text.slice(NSRange(location: 0, length: code.range.location)).last { !$0.isWhitespace }.map { "([-–—:|/".contains($0) } ?? false
    }

    /// Notes about a change, not part of the name.
    private static let changes = Pattern(
        #"\b(?:moved|rescheduled|new (?:room|time|location)|room change|time change|online(?: today)?)\b:?|\b(?:updated|tentative|accepted|fwd?|re|invitation|invite)\s*:"#)
}
