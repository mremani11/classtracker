import Foundation

/// A day on the calendar (no time, no time zone): "14 Jan 2027". Exact class days and the anchor
/// week of an every-2-weeks class are stored like this, so they don't move when the phone's time
/// zone changes. Always a Gregorian date, whatever calendar the phone is set to; `calendar`
/// parameters only give the time zone.
public struct CalendarDay: Codable, Sendable, Hashable, Comparable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in `calendar`.
    public init(_ date: Date, calendar: Calendar) {
        let c = Self.gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 0, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Midnight starting this day in `calendar`.
    public func date(in calendar: Calendar) -> Date? {
        Self.gregorian(calendar).date(from: DateComponents(year: year, month: month, day: day))
            .map(calendar.startOfDay(for:))
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        return c
    }

    /// Calendar weekday, 1 = Sunday … 7 = Saturday.
    public func weekday(in calendar: Calendar) -> Int? {
        date(in: calendar).map { calendar.component(.weekday, from: $0) }
    }

    public static func < (a: CalendarDay, b: CalendarDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}

/// How often a timetable class meets on its weekdays (stage 7; docs/PRODUCT.md, "Timetable").
///
/// - `weekly`: every week of the term (every class saved before this existed).
/// - `everyTwoWeeks`: the weeks (Mon–Sun) an even number of weeks away from `anchor`'s week.
/// - `dates`: only on these days; the time of day comes from the timetable.
///
/// Weekday and term are checked by the caller (the app's `Schedule`); `includes` only says whether
/// the class meets in that week, or on that day for `dates`.
public enum MeetingRecurrence: Sendable, Hashable {
    case weekly
    case everyTwoWeeks(anchor: CalendarDay)
    /// Build it with `exactDates(_:)` so the days are sorted and unique (decoding does too).
    case dates([CalendarDay])

    /// `.dates`, sorted and without duplicates.
    public static func exactDates(_ days: [CalendarDay]) -> MeetingRecurrence {
        .dates(Array(Set(days)).sorted())
    }

    /// A stored value, or weekly when there is none (meetings saved before recurrence existed).
    public static func resolved(_ stored: MeetingRecurrence?) -> MeetingRecurrence { stored ?? .weekly }

    /// True when the class meets on `day`'s week (weekly, every 2 weeks) or on `day` itself (dates).
    public func includes(_ day: Date, calendar: Calendar) -> Bool {
        switch self {
        case .weekly:
            return true
        case .everyTwoWeeks(let anchor):
            guard let anchorDate = anchor.date(in: calendar) else { return true }
            let a = Scoring.weekInterval(containing: anchorDate, calendar: calendar).start
            let b = Scoring.weekInterval(containing: day, calendar: calendar).start
            // Whole calendar days between the two Mondays: DST weeks are 167 or 169 hours.
            let days = calendar.dateComponents([.day], from: a, to: b).day ?? 0
            let weeks = Int((Double(days) / 7).rounded())
            return weeks % 2 == 0
        case .dates(let days):
            return days.contains(CalendarDay(day, calendar: calendar))
        }
    }

    /// For `dates`: the weekdays they fall on (one meeting per weekday). Nil otherwise.
    public func dateWeekdays(calendar: Calendar) -> Set<Int>? {
        guard case .dates(let days) = self else { return nil }
        return Set(days.compactMap { $0.weekday(in: calendar) })
    }
}

/// `{"kind": "weekly"}`, `{"kind": "everyTwoWeeks", "anchor": {…}}`, `{"kind": "dates", "dates": […]}`.
/// A kind written by a newer app, or damaged details, decodes as weekly: the class is kept and one
/// bad value never makes the whole saved schedule unreadable.
extension MeetingRecurrence: Codable {
    enum CodingKeys: String, CodingKey { case kind, anchor, dates }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decodeIfPresent(String.self, forKey: .kind) {
        case "everyTwoWeeks":
            self = (try? c.decode(CalendarDay.self, forKey: .anchor)).map { .everyTwoWeeks(anchor: $0) } ?? .weekly
        case "dates":
            self = (try? c.decode([CalendarDay].self, forKey: .dates)).map { .exactDates($0) } ?? .weekly
        default:
            self = .weekly
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .weekly:
            try c.encode("weekly", forKey: .kind)
        case .everyTwoWeeks(let anchor):
            try c.encode("everyTwoWeeks", forKey: .kind)
            try c.encode(anchor, forKey: .anchor)
        case .dates(let days):
            try c.encode("dates", forKey: .kind)
            try c.encode(days, forKey: .dates)
        }
    }
}

// MARK: - Not on this week

/// Why marking or undoing "Not on this week" was refused. `message` is ready to show.
public enum NotOnThisWeekError: Error, LocalizedError, Sendable, Hashable {
    /// The class is over: what happened is settled (a photo, Unsure, Missed…).
    case classEnded
    /// It has a photo or another result: it can't be both.
    case hasResult

    public var message: String {
        switch self {
        case .classEnded: return "That class is over, so it can't be changed now."
        case .hasResult: return "That class has a result already, so it can't be off."
        }
    }

    public var errorDescription: String? { message }
}

/// The classes I marked "Not on this week" (docs/PRODUCT.md, "How a class counts"): one occurrence
/// that doesn't count for or against me. Kept on my phone; my summary for it carries
/// `SessionSummary.notOnThisWeek` to every Crew, which excludes it like a cancellation, without
/// a vote or a challenge.
///
/// - Mark: any class that hasn't ended yet (usually an upcoming one).
/// - Undo: also only until the class ends. After that the mark stays.
/// - A marked class gets no reminder and no Unsure or Missed result.
public struct NotOnThisWeek: Codable, Sendable, Hashable {
    /// One marked class.
    public struct Entry: Codable, Sendable, Hashable, Identifiable {
        /// The occurrence id (`meetingID:yyyyMMdd`, the summary's id).
        public var id: String
        public var meetingID: String
        public var scheduledStart: Date
        public var scheduledEnd: Date
        public var markedAt: Date
        /// The break that took it off (`ClassBreak`); nil: I marked it myself, and every mark from before breaks.
        public var breakID: String?

        public init(id: String, meetingID: String, scheduledStart: Date, scheduledEnd: Date, markedAt: Date,
                    breakID: String? = nil) {
            self.id = id
            self.meetingID = meetingID
            self.scheduledStart = scheduledStart
            self.scheduledEnd = scheduledEnd
            self.markedAt = markedAt
            self.breakID = breakID
        }

        /// What my Crews get for a marked class with no result of its own: Unverified, 0 minutes,
        /// flagged, so it is excluded from every score and never asks "Were you there?".
        public func summary(memberID: String, classID: String, classLabel: String,
                            isTest: Bool = false) -> SessionSummary {
            SessionSummary(id: id, memberID: memberID, classID: classID, classLabel: classLabel,
                           scheduledStart: scheduledStart, scheduledEnd: scheduledEnd, minutesPresent: 0,
                           status: .unverified, isTest: isTest, notOnThisWeek: true)
        }
    }

    /// Oldest class first.
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries.sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    public var occurrenceIDs: Set<String> { Set(entries.map(\.id)) }
    public var isEmpty: Bool { entries.isEmpty }

    public func contains(_ occurrenceID: String) -> Bool { entries.contains { $0.id == occurrenceID } }
    public func entry(_ occurrenceID: String) -> Entry? { entries.first { $0.id == occurrenceID } }

    /// A class can be marked, or the mark undone, until it ends.
    public static func canChange(_ scheduledEnd: Date, at now: Date) -> Bool { now < scheduledEnd }

    /// True when undoing a mark at `undoneAt` leaves part of the class unwatched: the tracker ignores
    /// a marked class, so once it has started only the minutes after the undo are measured. Such a
    /// class ends Unsure, never Missed (`LocationVerdict`).
    public static func undoLeavesGap(scheduledStart: Date, undoneAt: Date) -> Bool { undoneAt > scheduledStart }

    /// Marks a class. Already marked: nothing changes.
    public mutating func mark(_ occurrence: TimetableOccurrence, at now: Date, breakID: String? = nil) throws {
        guard Self.canChange(occurrence.scheduledEnd, at: now) else { throw NotOnThisWeekError.classEnded }
        guard !contains(occurrence.id) else { return }
        entries.append(Entry(id: occurrence.id, meetingID: occurrence.meetingID,
                             scheduledStart: occurrence.scheduledStart, scheduledEnd: occurrence.scheduledEnd,
                             markedAt: now, breakID: breakID))
        entries.sort { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    /// Undoes a mark. Not marked: nothing changes.
    public mutating func undo(_ occurrenceID: String, at now: Date) throws {
        guard let e = entry(occurrenceID) else { return }
        guard Self.canChange(e.scheduledEnd, at: now) else { throw NotOnThisWeekError.classEnded }
        entries.removeAll { $0.id == occurrenceID }
    }

    /// Undoes a break: its classes that haven't ended are on again, except those another break takes over
    /// (`otherBreak`: its id), also one that's running. Returns both.
    public mutating func undo(breakID: String, at now: Date,
                              otherBreak: (Entry) -> String? = { _ in nil }) -> (back: [Entry], stillOff: [Entry]) {
        var back: [Entry] = [], stillOff: [Entry] = []
        entries = entries.compactMap { entry -> Entry? in
            guard entry.breakID == breakID, Self.canChange(entry.scheduledEnd, at: now) else { return entry }
            guard let other = otherBreak(entry) else {
                back.append(entry)
                return nil
            }
            var kept = entry
            kept.breakID = other
            stillOff.append(kept)
            return kept
        }
        return (back, stillOff)
    }
}

/// One of my classes on one date, past or upcoming, from my real timetable or from the fake data: what
/// the week calendar and "It's not on this week" work with (the app's `NotOnThisWeekStore`).
public struct PlannedClass: Sendable, Hashable, Identifiable {
    /// The occurrence id, the same as the summary's (`SessionSummary.id`).
    public var id: String
    public var classID: String
    public var classLabel: String
    public var scheduledStart: Date
    public var scheduledEnd: Date
    public var isTest: Bool
    /// Marked "Not on this week".
    public var notOnThisWeek: Bool

    public init(id: String, classID: String, classLabel: String, scheduledStart: Date, scheduledEnd: Date,
                isTest: Bool = false, notOnThisWeek: Bool = false) {
        self.id = id
        self.classID = classID
        self.classLabel = classLabel
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.isTest = isTest
        self.notOnThisWeek = notOnThisWeek
    }

    /// It can be marked, or the mark undone, until it ends.
    public func canChangeNotOn(at now: Date) -> Bool { NotOnThisWeek.canChange(scheduledEnd, at: now) }

    /// What my Crews get when I mark it.
    public func notOnSummary(memberID: String, at now: Date) -> SessionSummary {
        NotOnThisWeek.Entry(id: id, meetingID: classID, scheduledStart: scheduledStart, scheduledEnd: scheduledEnd,
                            markedAt: now)
            .summary(memberID: memberID, classID: classID, classLabel: classLabel, isTest: isTest)
    }
}
