import Foundation

/// One notification the phone shows by itself.
public struct PlannedAlert: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        /// "BIO 201 is on".
        case classStart
        /// "Were you there?", after a class without a photo or a result.
        case question
        /// "Your recap is ready".
        case recap
        /// The evening before the first day with classes after a break.
        case backToClass
    }

    public var kind: Kind
    /// What it's about: an occurrence id, or the day it's for.
    public var key: String
    public var fireAt: Date

    public init(kind: Kind, key: String, fireAt: Date) {
        self.kind = kind
        self.key = key
        self.fireAt = fireAt
    }

    public var id: String { "\(kind.rawValue):\(key)" }
}

/// When the app may speak up, and which alerts get a place: iOS keeps at most 64 pending per app.
public enum AlertPlan {
    /// Under iOS's 64, with room for alerts about something that just happened.
    public static let limit = 60
    /// Recaps and "classes are back" are few, and are what calls somebody back after a while.
    public static let rareLimit = 4
    /// At most this many questions a day …
    public static let questionsPerDay = 2
    /// … and no more after this many without the app being opened. So there are never more waiting either.
    public static let questionLimit = 3

    /// The alerts to hand to iOS, soonest first. Recaps and returns go first, then the questions (`questions`
    /// has picked them), and the nearest class reminders get all the room that's left. The rest gets its turn at
    /// the next open.
    public static func choose(_ all: [PlannedAlert], now: Date, limit: Int = AlertPlan.limit) -> [PlannedAlert] {
        let sorted = all.filter { $0.fireAt > now }.sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
        let rare = sorted.filter { $0.kind == .recap || $0.kind == .backToClass }.prefix(min(rareLimit, limit))
        let questions = sorted.filter { $0.kind == .question }.prefix(max(0, min(questionLimit, limit - rare.count)))
        let starts = sorted.filter { $0.kind == .classStart }.prefix(max(0, limit - rare.count - questions.count))
        return (rare + questions + starts)
            .sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
    }

    /// The questions that really come, of those that could (`candidates`: classes without an answer that weren't
    /// asked about). Each day the last classes get them: by then the first ones may have been answered, and one
    /// look at the app shows them all.
    ///
    /// - Parameters:
    ///   - asked: when the questions of the last days came.
    ///   - opened: when the app was last opened. What came after that is unanswered.
    public static func questions(_ candidates: [PlannedAlert], asked: [Date], opened: Date?, now: Date,
                                 calendar: Calendar) -> [PlannedAlert] {
        var left = questionLimit - asked.filter { time in opened.map { time > $0 } ?? true }.count
        let byDay = Dictionary(grouping: candidates.filter { $0.fireAt > now }) { calendar.startOfDay(for: $0.fireAt) }
        var out: [PlannedAlert] = []
        for (day, ones) in byDay.sorted(by: { $0.key < $1.key }) {
            guard left > 0 else { break }
            let room = min(left, questionsPerDay - asked.filter { calendar.isDate($0, inSameDayAs: day) }.count)
            guard room > 0 else { continue }
            let chosen = ones.sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }.suffix(room)
            out += chosen
            left -= chosen.count
        }
        return out
    }

    /// The first moment from `time` on when an alert disturbs nobody: no class of mine is on (`classes`; also not
    /// in the 5 minutes after, for a photo), and it isn't night (22:00 to 8:00 waits until 9:00). Nil: not before
    /// `latest`, so better not at all.
    public static func quietTime(from time: Date, classes: [DateInterval], latest: Date, calendar: Calendar) -> Date? {
        var time = time
        while time <= latest {
            if let on = classes.first(where: { $0.start <= time && time < $0.end.addingTimeInterval(Attendance.photoWindowAfter) }) {
                time = on.end.addingTimeInterval(Attendance.photoWindowAfter)
                continue
            }
            let hour = calendar.component(.hour, from: time)
            guard hour >= 22 || hour < 8 else { return time }
            let day = hour >= 22 ? calendar.date(byAdding: .day, value: 1, to: time) ?? time : time
            guard let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day), morning > time else { return nil }
            time = morning
        }
        return nil
    }

    /// "Were you there?" comes 15 minutes after the class: its photo time is over (5 minutes), and location has
    /// had its say. Later when another class is on or it's night, but always with half an hour left to answer.
    public static func questionTime(scheduledEnd: Date, classes: [DateInterval], calendar: Calendar) -> Date? {
        quietTime(from: scheduledEnd.addingTimeInterval(15 * 60), classes: classes,
                  latest: scheduledEnd.addingTimeInterval(Attendance.unverifiedDeadline - 30 * 60), calendar: calendar)
    }

    /// The week closes on Sunday at midnight; its recap is announced on Monday at 8:45, or after the class that's
    /// on then. `day`: any day of the week.
    public static func recapTime(forWeekOf day: Date, classes: [DateInterval], calendar: Calendar) -> Date? {
        let monday = Scoring.weekInterval(containing: day, calendar: calendar).end
        return calendar.date(bySettingHour: 8, minute: 45, second: 0, of: monday)
            .flatMap { quietTime(from: $0, classes: classes, latest: endOfDay($0, calendar: calendar), calendar: calendar) }
    }

    /// 18:00 on the evening before the first class after a break, or after the class that's on then. It says
    /// "tomorrow", so never a day later.
    public static func backTime(firstClass: Date, classes: [DateInterval], calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: firstClass))
            .flatMap { calendar.date(bySettingHour: 18, minute: 0, second: 0, of: $0) }
            .flatMap { quietTime(from: $0, classes: classes, latest: endOfDay($0, calendar: calendar), calendar: calendar) }
    }

    private static func endOfDay(_ time: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 22, minute: 0, second: 0, of: time) ?? time
    }
}
