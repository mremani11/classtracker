import Foundation

/// The time of a class on one weekday. No end: it couldn't be read.
public struct ClassSlot: Hashable, Sendable {
    public var start: Int
    public var end: Int?

    public init(start: Int, end: Int?) {
        self.start = start
        self.end = end
    }
}

/// The coming days as numbers, 0 = today, so a rule about days doesn't ask the calendar each time.
public struct DayLine: Hashable, Sendable {
    public let days: [CalendarDay]
    private let index: [CalendarDay: Int]
    /// The weekday of today, Monday = 0.
    private let first: Int

    public init(from today: CalendarDay, count: Int = 731, calendar: Calendar) {
        let start = today.date(in: calendar)
        days = [today] + (1..<max(count, 1)).compactMap { n in
            start.flatMap { calendar.date(byAdding: .day, value: n, to: $0) }.map { CalendarDay($0, calendar: calendar) }
        }
        index = Dictionary(days.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        first = ((today.weekday(in: calendar) ?? 2) + 5) % 7
    }

    /// Calendar weekday, 1 = Sunday.
    public func weekday(_ n: Int) -> Int { ((first + n) % 7 + 1) % 7 + 1 }
    /// The week it is in, Monday to Sunday. This week = 0.
    public func week(_ n: Int) -> Int { (first + n) / 7 }
    /// Nearest number: 0 for a day that has been, the last one for a day too far ahead.
    public func number(_ day: CalendarDay) -> Int { index[day] ?? (day < days[0] ? 0 : days.count - 1) }
    /// Nil for a day that isn't on the line.
    public func exactNumber(_ day: CalendarDay) -> Int? { index[day] }
}

/// What a class looks like after an import, when "Change mine" is chosen. Decided **for each weekday apart**, because
/// a calendar can have a class on two weekdays as two series, seen on different days and changed on different days:
///
/// 1. A class that was seen is on, at its time.
/// 2. After the last day that says something about a weekday, it goes on as the calendar had it, until the saved
///    timetable changes that weekday. Such a change wasn't looked at, so it stays.
/// 3. A series that says itself when it ends is over then, and pushes a saved change that would start sooner back.
/// 4. A weekday the calendar has nothing for is over. One missing class says nothing yet (a holiday), unless the class
///    has a new weekday since. Days like that are asked about one by one.
///
/// Before the first class seen on a weekday, the saved ones stay, for the same reason.
public enum TimetableMerge {
    /// The class on the days of a `DayLine`, by number.
    public typealias Days = [Int: ClassSlot]

    /// Days on which a class has the same week.
    public struct Stretch: Hashable, Sendable {
        public var from: Int
        /// Included.
        public var to: Int
        /// By weekday, 1 = Sunday.
        public var week: [Int: ClassSlot]

        public init(from: Int, to: Int, week: [Int: ClassSlot]) {
            self.from = from
            self.to = to
            self.week = week
        }
    }

    /// One series in the calendar, or a picture.
    public struct Series: Sendable {
        public var week: [Int: ClassSlot]
        public var from: Int
        /// Its own last day. Nil: it doesn't say.
        public var last: Int?
        /// The days it was seen on, also the cancelled ones. None: a picture, which shows this week.
        public var seen: Set<Int>
        /// Weekdays on which the calendar lists each class by itself: nothing is known after the last one.
        public var listed: Set<Int>

        public init(week: [Int: ClassSlot], from: Int, last: Int?, seen: Set<Int>, listed: Set<Int> = []) {
            self.week = week
            self.from = from
            self.last = last
            self.seen = seen
            self.listed = listed
        }

        fileprivate func lastSeen(_ weekday: Int, until day: Int, _ line: DayLine) -> Int? {
            seen.filter { $0 <= day && line.weekday($0) == weekday }.max()
        }
    }

    /// - Parameters:
    ///   - weekdays: those the saved class has at any time from today on.
    ///   - looked: the last day that was looked at. A picture: today.
    ///   - until: the last day to think about.
    ///   - isOn: the class can meet in this week (every two weeks).
    public static func after(saved: Days, weekdays: Set<Int>, found: [Series], looked: Int, until: Int, line: DayLine,
                             isOn: (Int) -> Bool = { _ in true }) -> Days {
        guard !found.isEmpty else { return saved }
        var seen: Days = [:]
        for series in found { for day in series.seen { seen[day] = series.week[line.weekday(day)] } }
        let isPicture = seen.isEmpty
        var firstSeen: [Int: Int] = [:], lastSeen: [Int: Int] = [:]
        for day in seen.keys {
            let weekday = line.weekday(day)
            firstSeen[weekday] = min(firstSeen[weekday] ?? day, day)
            lastSeen[weekday] = max(lastSeen[weekday] ?? day, day)
        }
        /// Since when the class is on a weekday it never had.
        let fresh = firstSeen.filter { !weekdays.contains($0.key) }.map(\.value)

        var out = seen
        for weekday in 1...7 {
            let dates = (0...max(until, 0)).filter { line.weekday($0) == weekday && isOn($0) }
            let changes = zip(dates, dates.dropFirst()).filter { saved[$0] != saved[$1] }.map(\.1)
            /// The saved timetable changed this weekday after `day`, and that has started by `date`.
            func changed(after day: Int, by date: Int) -> Bool { changes.contains { $0 > day && $0 <= date } }
            let mine = found.filter { $0.week[weekday] != nil }

            if isPicture {
                for day in dates { out[day] = changed(after: 0, by: day) ? saved[day] : mine.last?.week[weekday] }
                continue
            }
            guard let first = firstSeen[weekday], let last = lastSeen[weekday] else {
                let expected = dates.filter { $0 <= looked && saved[$0] != nil }.count
                let isGone = expected > 1 || (expected == 1 && !fresh.isEmpty)
                for day in dates { out[day] = isGone && !changed(after: looked, by: day) ? nil : saved[day] }
                continue
            }
            let missing = dates.filter { $0 > last && $0 <= looked }.count
            let stopped = missing > 1 || (missing == 1 && fresh.contains { $0 > last })
            for day in dates where seen[day] == nil {
                guard day > first else {
                    out[day] = saved[day]
                    continue
                }
                let active = mine.compactMap { series -> (series: Series, seen: Int)? in
                    guard series.from <= day, series.last ?? day >= day, let last = series.lastSeen(weekday, until: day, line) else { return nil }
                    // Listed, and another one came after it: it doesn't come back by itself.
                    let isOver = series.last == nil && series.listed.contains(weekday)
                        && mine.contains { ($0.lastSeen(weekday, until: day, line) ?? -1) > last }
                    return isOver ? nil : (series, last)
                }.max { $0.seen < $1.seen }?.series
                guard let active else {
                    // Its series has ended. A saved change after that stays, but not as these very times again.
                    let ended = mine.max { ($0.lastSeen(weekday, until: day, line) ?? -1) < ($1.lastSeen(weekday, until: day, line) ?? -1) }
                    let stays = day > looked && changed(after: looked, by: day) && saved[day] != ended?.week[weekday]
                    out[day] = stays ? saved[day] : nil
                    continue
                }
                let time = active.week[weekday], isListed = active.listed.contains(weekday)
                if active.last != nil {
                    out[day] = time
                } else if isListed, day > last, stopped {
                    out[day] = changed(after: looked, by: day) ? saved[day] : nil
                } else {
                    out[day] = changed(after: isListed ? last : looked, by: day) ? saved[day] : time
                }
            }
        }
        return out
    }

    /// The fewest stretches with these days, first to last. Days without class for longer are between two of them.
    ///
    /// - Parameter ends: last days that the calendar gave: the class's own last day, when it's one of these.
    public static func stretches(_ days: Days, until: Int, line: DayLine, ends: [Int] = [], isOn: (Int) -> Bool = { _ in true }) -> [Stretch] {
        var out: [Stretch] = [], from = 0, week: [Int: ClassSlot?] = [:]
        func close(_ to: Int) {
            let times = week.compactMapValues { $0 }
            if !times.isEmpty { out.append(Stretch(from: from, to: to, week: times)) }
        }
        for day in 0...max(until, 0) where isOn(day) {
            let weekday = line.weekday(day), slot = days[day]
            if let before = week[weekday], before != slot {
                close(day - 1)
                (from, week) = (day, [:])
            }
            week.updateValue(slot, forKey: weekday)
        }
        close(max(until, 0))
        if let last = days.keys.max(), let end = ends.filter({ $0 >= last && $0 < out.last?.to ?? 0 }).max() { out[out.count - 1].to = end }
        return out
    }

    public static func days(_ stretches: [Stretch], line: DayLine, isOn: (Int) -> Bool = { _ in true }) -> Days {
        var out: Days = [:]
        for stretch in stretches where stretch.from <= stretch.to {
            for day in stretch.from...stretch.to where isOn(day) {
                if let slot = stretch.week[line.weekday(day)] { out[day] = slot }
            }
        }
        return out
    }
}
