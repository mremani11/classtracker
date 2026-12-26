import Foundation

/// A stretch of days on which a class has one set of days, times, rhythm and place (`What` says which).
public struct ClassPeriod<What: Hashable & Sendable>: Hashable, Sendable {
    public var from: CalendarDay
    /// Included.
    public var to: CalendarDay
    public var what: What

    public init(from: CalendarDay, to: CalendarDay, what: What) {
        self.from = from
        self.to = to
        self.what = what
    }
}

/// What a class looks like after an import, when "Change mine" is chosen. One rule:
///
/// 1. **Up to the last day that was looked at, the calendar wins**, also when it has nothing there.
/// 2. **A saved period that would only start after that day stays.** Only a series that says itself until when it
///    goes on can push it back.
/// 3. In between, the class goes on as the calendar had it. So a time that changed next week doesn't change back
///    because only two weeks were looked at.
///
/// Before the first class that was found, the saved ones stay: the calendar doesn't say why they aren't there, so
/// those days are asked about one by one ("Not in your calendar on …"). Neighbours that are the same become one.
public enum PeriodMerge {
    /// Found in the calendar. `to` is its own last day, or the end of the term when it doesn't say.
    public struct Found<What: Hashable & Sendable>: Hashable, Sendable {
        public var period: ClassPeriod<What>
        public var saysEnd: Bool

        public init(_ period: ClassPeriod<What>, saysEnd: Bool) {
            self.period = period
            self.saysEnd = saysEnd
        }
    }

    /// - Parameters:
    ///   - saved: the periods from today on, first to last, no day in two of them.
    ///   - found: at least one.
    ///   - lookedUntil: the last day that was looked at. For a picture: today.
    ///   - days: the days a class like this meets, both ends included.
    public static func merge<What>(saved: [ClassPeriod<What>], found: [Found<What>], lookedUntil: CalendarDay, calendar: Calendar,
                                   days: (What, CalendarDay, CalendarDay) -> [CalendarDay]) -> [ClassPeriod<What>] {
        let found = found.sorted { $0.period.from < $1.period.from }
        guard let first = found.first, let last = found.last else { return saved }
        let looked = max(lookedUntil, last.period.from)
        // Not reached: its first class is after the last day that was looked at.
        let later = saved.filter { p in days(p.what, p.from, p.to).first.map { $0 > looked } ?? false }

        var out: [ClassPeriod<What>] = saved.compactMap { p in
            var p = p
            p.to = min(p.to, shifted(first.period.from, by: -1, calendar))
            return p.from <= p.to ? p : nil
        }
        for (n, one) in found.enumerated() {
            var p = one.period
            if n + 1 < found.count { p.to = min(p.to, shifted(found[n + 1].period.from, by: -1, calendar)) }
            if !one.saysEnd, let next = later.first(where: { $0.to >= p.from }) { p.to = min(p.to, max(looked, shifted(next.from, by: -1, calendar))) }
            if p.from <= p.to { out.append(p) }
        }
        for var p in later {
            if let end = out.last?.to { p.from = max(p.from, shifted(end, by: 1, calendar)) }
            if p.from <= p.to { out.append(p) }
        }
        return tidied(out, calendar: calendar, days: days)
    }

    /// Neighbours that are the same are one. Where only a few days without class are between two periods, the later
    /// one starts right after the earlier one: what is left between two periods is a time without class. A period
    /// without a single class says nothing.
    public static func tidied<What>(_ periods: [ClassPeriod<What>], calendar: Calendar,
                             days: (What, CalendarDay, CalendarDay) -> [CalendarDay]) -> [ClassPeriod<What>] {
        var out: [ClassPeriod<What>] = []
        for var p in periods where !days(p.what, p.from, p.to).isEmpty {
            guard let before = out.last else {
                out.append(p)
                continue
            }
            let gap = (from: shifted(before.to, by: 1, calendar), to: shifted(p.from, by: -1, calendar))
            let isFree = gap.from > gap.to || days(p.what, gap.from, gap.to).isEmpty
            if isFree, before.what == p.what {
                out[out.count - 1].to = p.to
            } else {
                if isFree { p.from = gap.from }
                out.append(p)
            }
        }
        return out
    }

    /// Every class with its period, to compare two of these.
    public static func classes<What>(_ periods: [ClassPeriod<What>], days: (What, CalendarDay, CalendarDay) -> [CalendarDay]) -> [CalendarDay: What] {
        var out: [CalendarDay: What] = [:]
        for p in periods { for day in days(p.what, p.from, p.to) { out[day] = p.what } }
        return out
    }

    private static func shifted(_ day: CalendarDay, by days: Int, _ calendar: Calendar) -> CalendarDay {
        day.date(in: calendar).flatMap { calendar.date(byAdding: .day, value: days, to: $0) }.map { CalendarDay($0, calendar: calendar) } ?? day
    }
}
