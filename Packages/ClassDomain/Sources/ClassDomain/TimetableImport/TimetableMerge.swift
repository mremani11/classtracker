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
/// 1. Days before the first one that was looked at stay as they are.
/// 2. A class that was seen is on, at its time. A cancelled or moved one was there too: that is marked, not changed.
/// 3. A saved class that wasn't seen stays, and is asked about by itself ("Not in your calendar on ..."). Unless the
///    series said that it ended before that day, or, where the calendar lists each class, two in a row are missing.
/// 4. After the last day that was looked at, the class goes on as the calendar had it, until the saved timetable
///    changes that weekday. Such a change wasn't looked at, so it stays.
/// 5. The last day of a series counts only when a day after it was looked at on which the class would have been
///    (`hasEnded`): until then nobody knows what comes next, and the class goes on. It does push a saved change back
///    that would start sooner. Once it counts, a saved change after the days that were looked at stays when it still is
///    a change then; if it only has the class go on as before, the series was right that it ends.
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
    public struct Series: Hashable, Sendable {
        public var week: [Int: ClassSlot]
        public var from: Int
        /// Its own last day. Nil: it doesn't say.
        public var last: Int?
        /// The days the calendar has it on, also cancelled ones and ones that were moved away.
        public var seen: Set<Int>
        /// Weekdays on which the calendar lists each class by itself: nothing is known after the last one.
        public var listed: Set<Int>
        /// Days on which it is certainly not on: between two repeating events.
        public var paused: Set<Int>
        /// The user gave its last day, so that is one whatever was looked at.
        public var isEndGiven: Bool

        public init(week: [Int: ClassSlot], from: Int, last: Int?, seen: Set<Int>, listed: Set<Int> = [], paused: Set<Int> = [],
                    isEndGiven: Bool = false) {
            self.week = week
            self.from = from
            self.last = last
            self.seen = seen
            self.listed = listed
            self.paused = paused
            self.isEndGiven = isEndGiven
        }

        fileprivate func lastSeen(_ weekday: Int, until day: Int, _ line: DayLine) -> Int? {
            seen.filter { $0 <= day && line.weekday($0) == weekday }.max()
        }
    }

    /// The class was looked at after the last day of this series, and it wasn't on: on this weekday, or on another one
    /// that had ended too, with nothing else of the class after it.
    public static func hasEnded(_ series: Series, on weekday: Int, found: [Series], looked: ClosedRange<Int>, line: DayLine,
                                isOn: (Int) -> Bool = { _ in true }) -> Bool {
        guard let end = series.last else { return false }
        if series.isEndGiven { return true }
        guard end < looked.upperBound else { return false }
        let after = (max(end + 1, 0)...looked.upperBound).filter(isOn)
        if after.contains(where: { line.weekday($0) == weekday }) { return true }
        guard !found.contains(where: { $0.seen.contains { $0 > end } }) else { return false }
        return after.contains { day in
            found.contains { other in other.week[line.weekday(day)] != nil && other.last.map { $0 < day } == true }
        }
    }

    /// - Parameters:
    ///   - current: the week of the class as it is today, to know what is a change.
    ///   - looked: the first and the last day that were looked at. Nil: a picture, which speaks for this week.
    ///   - until: the last day to think about.
    ///   - isOn: the class can meet in this week (every two weeks).
    public static func after(saved: Days, current: [Int: ClassSlot], found: [Series], looked: ClosedRange<Int>?, until: Int, line: DayLine,
                             isOn: (Int) -> Bool = { _ in true }) -> Days {
        guard !found.isEmpty else { return saved }
        var out: Days = [:]
        for weekday in 1...7 {
            let dates = (0...max(until, 0)).filter { line.weekday($0) == weekday && isOn($0) }
            guard !dates.isEmpty else { continue }
            let before = [current[weekday]] + dates.map { saved[$0] }
            let changes = dates.enumerated().filter { before[$0.offset] != saved[$0.element] }.map(\.element)
            /// This time, until the saved timetable changes the weekday after `day`.
            func goesOn(_ time: ClassSlot?, after day: Int, on date: Int) -> ClassSlot? {
                changes.contains { $0 > day && $0 <= date } ? saved[date] : time
            }
            let mine = found.filter { $0.week[weekday] != nil }
            guard let looked else {
                for day in dates { out[day] = goesOn(mine.last?.week[weekday], after: -1, on: day) }
                continue
            }

            var seen: Days = [:]
            for series in mine { for day in series.seen where line.weekday(day) == weekday { seen[day] = series.week[weekday] } }
            guard let first = seen.keys.min(), let last = seen.keys.max() else {
                let isGone = dates.filter { looked.contains($0) && saved[$0] != nil }.count > 1
                for day in dates { out[day] = isGone && day >= looked.lowerBound ? goesOn(nil, after: looked.upperBound, on: day) : saved[day] }
                continue
            }

            // What says how it goes on: a repeating event that isn't over, else what was seen last.
            func latest(_ all: [Series], until day: Int) -> Series? {
                all.compactMap { series in series.lastSeen(weekday, until: day, line).map { (series: series, day: $0) } }.max { $0.day < $1.day }?.series
            }
            // One class at another time while a repeating event runs is only that: nothing goes on like it.
            let lasting = mine.filter { series in
                guard series.listed.contains(weekday), let day = series.lastSeen(weekday, until: last, line) else { return true }
                return !mine.contains { !$0.listed.contains(weekday) && $0.from <= day && $0.last ?? .max >= day }
            }
            let repeating = mine.filter { !$0.listed.contains(weekday) && $0.last ?? .max > last }
            guard let going = latest(repeating, until: last) ?? latest(lasting, until: last) else { continue }
            let time = going.week[weekday], isListed = going.listed.contains(weekday)
            // Listed one by one: after the last one, a saved change can be right too.
            let knownUntil = isListed ? last : max(looked.upperBound, last)
            let isOver = hasEnded(going, on: weekday, found: found, looked: looked, line: line, isOn: isOn)
            let isGone = isListed && going.last == nil
                && dates.filter { $0 > last && looked.contains($0) && goesOn(time, after: last, on: $0) != nil }.count > 1

            for (n, day) in dates.enumerated() {
                if let slot = seen[day] {
                    out[day] = slot
                } else if day < first {
                    out[day] = saved[day]
                } else if day < last {
                    // A day off in between: like the last one before it, or a repeating event that still runs.
                    func runs(_ series: Series) -> Bool { series.last ?? .max >= day && !series.paused.contains(day) }
                    let before = latest(lasting, until: day)
                    let on = before.map(runs) == true ? before : latest(lasting.filter { !$0.listed.contains(weekday) && runs($0) }, until: day)
                    out[day] = on?.week[weekday]
                } else if let end = going.last {
                    if day <= end {
                        out[day] = time
                    } else if !isOver {
                        out[day] = saved[day] == seen[last] ? saved[day] : goesOn(time, after: knownUntil, on: day)
                    } else if day > looked.upperBound, let change = changes.last(where: { $0 <= day }), change > looked.upperBound {
                        // The first day it can start: its own, or the one after the end.
                        let start = dates[...n].firstIndex { $0 >= change && $0 > end } ?? n
                        let previous = start == 0 ? current[weekday] : out[dates[start - 1]]
                        out[day] = saved[day] == previous ? nil : saved[day]
                    }
                } else {
                    out[day] = isGone ? goesOn(nil, after: looked.upperBound, on: day) : goesOn(time, after: knownUntil, on: day)
                }
            }
        }
        // Classes in a week it isn't on: the caller sees that they don't fit.
        for series in found { for day in series.seen where !isOn(day) { out[day] = series.week[line.weekday(day)] } }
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
