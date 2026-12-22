import Foundation

/// The days a class falls on, before it is saved.
public enum ClassDays {
    /// The next `limit` days (from `from`'s day on, at most a year ahead) a class meets.
    public static func next(_ limit: Int, weekdays: Set<Int>, recurrence: MeetingRecurrence, from: Date,
                            calendar: Calendar) -> [CalendarDay] {
        let first = CalendarDay(from, calendar: calendar)
        if case .dates(let days) = recurrence { return Array(days.filter { $0 >= first }.prefix(limit)) }
        guard !weekdays.isEmpty else { return [] }
        var out: [CalendarDay] = []
        let today = calendar.startOfDay(for: from)
        for offset in 0..<371 where out.count < limit {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            if weekdays.contains(calendar.component(.weekday, from: day)), recurrence.includes(day, calendar: calendar) {
                out.append(CalendarDay(day, calendar: calendar))
            }
        }
        return out
    }

    /// Every day a class meets from `from` to `to`, both included (two years at most).
    public static func all(weekdays: Set<Int>, recurrence: MeetingRecurrence, from: CalendarDay, to: CalendarDay,
                           calendar: Calendar) -> [CalendarDay] {
        if case .dates(let days) = recurrence { return days.filter { from <= $0 && $0 <= to } }
        guard from <= to, !weekdays.isEmpty, let first = from.date(in: calendar), let last = to.date(in: calendar) else { return [] }
        var out: [CalendarDay] = []
        for offset in 0..<731 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: first), day <= last else { break }
            if weekdays.contains(calendar.component(.weekday, from: day)), recurrence.includes(day, calendar: calendar) {
                out.append(CalendarDay(day, calendar: calendar))
            }
        }
        return out
    }
}

/// One month as a calendar page, Monday first (weeks run Monday to Sunday everywhere in the app).
public struct MonthGrid: Sendable, Hashable, Comparable {
    public var year: Int
    /// 1…12.
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(containing day: CalendarDay) { self.init(year: day.year, month: day.month) }

    public var next: MonthGrid { month == 12 ? MonthGrid(year: year + 1, month: 1) : MonthGrid(year: year, month: month + 1) }
    public var previous: MonthGrid { month == 1 ? MonthGrid(year: year - 1, month: 12) : MonthGrid(year: year, month: month - 1) }

    public static func < (a: MonthGrid, b: MonthGrid) -> Bool { (a.year, a.month) < (b.year, b.month) }

    /// The page's cells in rows of seven, nil before the 1st and after the last day.
    public func cells(calendar: Calendar) -> [CalendarDay?] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        guard let first = gregorian.date(from: DateComponents(year: year, month: month, day: 1)),
              let count = gregorian.range(of: .day, in: .month, for: first)?.count else { return [] }
        let blanks = (gregorian.component(.weekday, from: first) + 5) % 7
        var out: [CalendarDay?] = Array(repeating: nil, count: blanks)
        for day in 1...count { out.append(CalendarDay(year: year, month: month, day: day)) }
        while out.count % 7 != 0 { out.append(nil) }
        return out
    }
}
