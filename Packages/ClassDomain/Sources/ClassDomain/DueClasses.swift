import Foundation

/// How many classes a member has on each of the next 35 days (decision D41): a number per day, no names and no
/// times. Their phone shares it with every Crew, so that a class nobody hears about counts as missed 24 hours after
/// its day, also when that phone never runs again.
///
/// **It only speaks for days the member's phone hasn't spoken about itself.** `from` is the day the app last ran.
/// Every class before that day has a result of its own in the Crew, or the phone knows that nobody can tell how it
/// went (`LostResults`): then it's not counted, on friends' phones neither. So each run moves `from` along, and
/// whatever was counted as missed for the days before gives way to what really happened.
public struct DueClasses: Codable, Sendable, Hashable {
    /// How far ahead a phone shares, and how long the app can stay closed before its owner sits out of the bet
    /// (decision D42): after that nobody knows about their classes.
    public static let daysAhead = 35
    /// Most absences kept. The oldest go first.
    public static let maxAbsences = 12
    /// More classes than this on one day are shared as this many: one digit per day.
    static let maxPerDay = 9

    /// Days on which nobody knew about someone's classes: from `first` up to, not including, `back`, the day the app
    /// ran again.
    public struct Absence: Codable, Sendable, Hashable {
        public var first: CalendarDay
        public var back: CalendarDay

        public init(first: CalendarDay, back: CalendarDay) {
            self.first = first
            self.back = back
        }
    }

    /// The day the app last ran.
    public var from: CalendarDay
    /// Whose days these are: the time zone of the member's phone ("America/Toronto").
    public var zone: String
    /// Classes on `from`, the day after, and so on. Empty: the timetable couldn't be read, so nothing is known.
    public private(set) var days: [Int]
    /// Earlier absences, oldest first. They keep a finished week as it was once the app runs again.
    public private(set) var absences: [Absence]

    public init(from: CalendarDay, zone: String, days: [Int], absences: [Absence] = []) {
        self.from = from
        self.zone = zone
        self.days = days.prefix(Self.daysAhead).map { min(max($0, 0), Self.maxPerDay) }
        self.absences = Array(absences.suffix(Self.maxAbsences))
    }

    /// What to share now, given what was shared before: an absence that has just ended is written down.
    public func following(_ previous: DueClasses?) -> DueClasses {
        guard let previous else { return self }
        var absences = previous.absences
        let first = previous.from.adding(days: Self.daysAhead)
        if first < from { absences.append(Absence(first: first, back: from)) }
        return DueClasses(from: from, zone: zone, days: days, absences: absences)
    }

    /// Whether the app hadn't run for 35 days at `date`, so that its owner sits out of the bet.
    public func isAway(at date: Date) -> Bool {
        let day = CalendarDay(date, calendar: calendar ?? Calendar(identifier: .gregorian))
        return from.adding(days: Self.daysAhead) <= day || absences.contains { $0.first <= day && day < $0.back }
    }

    private var calendar: Calendar? {
        guard let zone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// The classes shared by number that the Crew has no result for. Each is a class without a name in the middle
    /// of its day that "ends" with the day. So by the ordinary rules it's pending for the 24 hours after that, then
    /// missed (`SessionSummary.isUnreported`).
    ///
    /// - Parameters:
    ///   - summaries, cancellations: the Crew's, of everybody.
    ///   - joinedAt: when the member joined. Nothing counts on the days before.
    ///   - since: from when `summaries` is complete; nil: all of them are there.
    ///   - heardUntil: up to when the server's word is in all this; nil: now. A class that wasn't a miss by then is
    ///     left out: its result may be on the server.
    public func unreported(by memberID: String, summaries: [SessionSummary], cancellations: [Cancellation], memberIDs: [String],
                           joinedAt: Date?, since: Date?, heardUntil: Date? = nil) -> [SessionSummary] {
        guard let calendar else { return [] }
        let last = from.adding(days: days.count)
        var ids: [CalendarDay: Set<String>] = [:]
        func add(_ id: String, start: Date) {
            let day = CalendarDay(ofClassID: id) ?? CalendarDay(start, calendar: calendar)
            if from <= day, day < last { ids[day, default: []].insert(id) }
        }
        // One that's off wasn't in the number.
        for s in summaries where s.memberID == memberID && !s.isTest && !s.notOnThisWeek && !s.isUnreported {
            add(s.id, start: s.scheduledStart)
        }
        // A cancelled class needs no result, unless the Crew voted that down.
        for c in cancellations where c.posterID == memberID
            && Cancellations.tally(of: c, memberIDs: memberIDs)?.isOverturned != true {
            add(c.sessionID, start: c.scheduledStart)
        }
        let joined = joinedAt.map { CalendarDay($0, calendar: calendar) }
        return days.enumerated().flatMap { offset, count -> [SessionSummary] in
            let day = from.adding(days: offset)
            let missing = count - (ids[day]?.count ?? 0)
            guard missing > 0, joined.map({ $0 <= day }) ?? true, let midnight = day.date(in: calendar),
                  let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: midnight),
                  let end = day.adding(days: 1).date(in: calendar), since.map({ $0 <= noon }) ?? true,
                  heardUntil.map({ end.addingTimeInterval(Attendance.unverifiedDeadline) <= $0 }) ?? true else { return [] }
            return (0..<missing).map {
                SessionSummary(id: "\(SessionSummary.unreportedPrefix)\($0):\(day.compact)", memberID: memberID, classID: "",
                               classLabel: "A class", scheduledStart: noon, scheduledEnd: end, minutesPresent: 0, status: .unverified)
            }
        }
    }
}

extension SessionSummary {
    static let unreportedPrefix = "unreported-"

    /// Not a summary anybody sent: a class known only by number (`DueClasses`). It has no name, and its times are
    /// not the real ones. Until its day is over it counts for nothing.
    public var isUnreported: Bool { id.hasPrefix(Self.unreportedPrefix) }
}

extension CalendarDay {
    /// "20261228".
    public var compact: String { String(format: "%04d%02d%02d", year, month, day) }

    /// Nil when it isn't eight digits that make a day.
    public init?(compact: String) {
        guard compact.utf8.count == 8, compact.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(compact) else { return nil }
        self.init(year: n / 10_000, month: n / 100 % 100, day: n % 100)
        guard year > 0, (1...12).contains(month), (1...31).contains(day) else { return nil }
    }

    /// The day in a class's id (`meetingID:yyyyMMdd`). It stays the same wherever the phone is.
    public init?(ofClassID id: String) {
        guard let colon = id.lastIndex(of: ":") else { return nil }
        self.init(compact: String(id[id.index(after: colon)...]))
    }

    public func adding(days: Int) -> CalendarDay {
        let calendar = Self.utc
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              let moved = calendar.date(byAdding: .day, value: days, to: date) else { return self }
        return CalendarDay(moved, calendar: calendar)
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()
}
