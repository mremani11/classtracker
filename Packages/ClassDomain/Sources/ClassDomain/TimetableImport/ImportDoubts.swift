import Foundation

/// Why the check after an import asks how often a class is.
public enum HowOftenDoubt: Sendable, Hashable {
    /// The timetable says every other week, but not which week is next.
    case saysEveryOther
    /// It says something about weeks that we can't use.
    case saysSomeWeeks
    /// On the calendar this often in this month, all of which was looked at.
    case thisMonth(times: Int)
    /// On the calendar on these days, as far as was looked.
    case seen([CalendarDay])
    /// A picture of one week.
    case notSaid
}

extension ImportNote {
    /// "Is this right?": it was read or taken like this, but it could be wrong. The others are asked about in another
    /// way: how often it is, its last day, or whether it is a class at all.
    public var needsCheck: Bool {
        switch self {
        case .amOrPm, .timeFromPosition, .hardToRead, .checkName, .checkDays, .tookAsRoom, .joinedRows, .ownDates, .irregular, .onlyChosenDates,
             .movedOnce, .seriesNotSeen, .otherNames:
            return true
        case .sameTime, .everyOtherWeek, .someWeeks, .seenOnce, .twoWeeksApart, .stopsAfter, .maybeNotAClass, .cancelled, .notAClass:
            return false
        }
    }
}

extension TimetableImport {
    /// What to say with "Is … every week?". "Twice this month" only when that is the whole truth: every day this
    /// month that the class could have been on was looked at.
    public static func howOftenDoubt(_ c: ImportedClass, lookedAt: ClosedRange<CalendarDay>?, today: CalendarDay, calendar: Calendar) -> HowOftenDoubt {
        if c.notes.contains(.everyOtherWeek) { return .saysEveryOther }
        if c.notes.contains(.someWeeks) { return .saysSomeWeeks }
        let seen = c.seenDays.sorted()
        guard !seen.isEmpty else { return .notSaid }
        guard seen.count > 1, let lookedAt, seen.allSatisfy({ $0.year == today.year && $0.month == today.month }) else { return .seen(seen) }
        let usual = Set(seen.compactMap { $0.weekday(in: calendar) })
        // The 30th of February comes back as a day in March: not one of this month.
        let all = (1...31).map { CalendarDay(year: today.year, month: today.month, day: $0) }
            .filter { day in day.date(in: calendar).map { CalendarDay($0, calendar: calendar) } == day }
        let isWhole = all.allSatisfy { day in lookedAt.contains(day) || !(day.weekday(in: calendar).map(usual.contains) ?? false) }
        return isWhole ? .thisMonth(times: seen.count) : .seen(seen)
    }
}
