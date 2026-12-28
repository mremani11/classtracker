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
    /// Questions get at most this many places as long as class reminders want the rest.
    public static let questionLimit = 16

    /// The alerts to hand to iOS, soonest first. Recaps and returns go first; then the nearest questions, at
    /// most `questionLimit`, and the nearest class reminders for all the room that's left. What reminders
    /// don't use goes to questions. The rest gets its turn at the next open.
    public static func choose(_ all: [PlannedAlert], now: Date, limit: Int = AlertPlan.limit) -> [PlannedAlert] {
        let sorted = all.filter { $0.fireAt > now }.sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
        let rare = sorted.filter { $0.kind == .recap || $0.kind == .backToClass }.prefix(min(rareLimit, limit))
        let questions = sorted.filter { $0.kind == .question }
        let room = limit - rare.count
        let starts = sorted.filter { $0.kind == .classStart }.prefix(max(0, room - min(questions.count, questionLimit)))
        return (rare + starts + questions.prefix(max(0, room - starts.count)))
            .sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
    }

    /// "Were you there?" comes 15 minutes after the class: its photo time is over (5 minutes), and location has
    /// had its say. Between 22:00 and 8:00 it waits until 9:00, long before the 24 hours to answer are over.
    public static func questionTime(scheduledEnd: Date, calendar: Calendar) -> Date {
        let time = scheduledEnd.addingTimeInterval(15 * 60)
        let hour = calendar.component(.hour, from: time)
        guard hour >= 22 || hour < 8 else { return time }
        let day = hour >= 22 ? calendar.date(byAdding: .day, value: 1, to: time) ?? time : time
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? time
    }

    /// The week closes on Sunday at midnight; its recap is announced on Monday at 8:45. `day`: any day of the week.
    public static func recapTime(forWeekOf day: Date, calendar: Calendar) -> Date {
        let monday = Scoring.weekInterval(containing: day, calendar: calendar).end
        return calendar.date(bySettingHour: 8, minute: 45, second: 0, of: monday) ?? monday.addingTimeInterval(31_500)
    }

    /// 18:00 on the evening before the first class after a break.
    public static func backTime(firstClass: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: firstClass))
            .flatMap { calendar.date(bySettingHour: 18, minute: 0, second: 0, of: $0) }
    }
}
