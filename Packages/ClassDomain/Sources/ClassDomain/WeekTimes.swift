import Foundation

/// What is different about a class on one weekday: another time, another room, or both.
public struct DayTime: Codable, Sendable, Hashable {
    /// Nil = the same time as the other days.
    public var startMinute: Int?
    /// With a `startMinute`: nil = not known yet (an import that couldn't read it).
    public var endMinute: Int?
    /// Nil = the same room as the other days.
    public var room: String?

    public init(startMinute: Int? = nil, endMinute: Int? = nil, room: String? = nil) {
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.room = room
    }

    public var hasOwnTime: Bool { startMinute != nil }
}

/// When a class is on: one time for all its days, and the weekdays that differ (docs/PRODUCT.md,
/// "Timetable"). Weekdays are Calendar weekdays, 1 = Sunday … 7 = Saturday; times are minutes on the clock.
public struct WeekTimes: Sendable, Hashable {
    /// For every day without a time of its own. Nil = not known yet.
    public var startMinute: Int?
    public var endMinute: Int?
    public var days: [Int: DayTime]

    public init(startMinute: Int?, endMinute: Int?, days: [Int: DayTime] = [:]) {
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.days = days
    }

    /// Weekdays at one time.
    public struct Slot: Sendable, Hashable {
        /// Monday first.
        public var weekdays: [Int]
        public var startMinute: Int?
        public var endMinute: Int?
    }

    /// Monday first.
    public static func ordered(_ weekdays: some Sequence<Int>) -> [Int] {
        Set(weekdays).sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }
    }

    // MARK: One day

    private func own(_ weekday: Int?) -> DayTime? {
        weekday.flatMap { days[$0] }.flatMap { $0.hasOwnTime ? $0 : nil }
    }

    public func start(on weekday: Int?) -> Int? { own(weekday)?.startMinute ?? startMinute }

    public func end(on weekday: Int?) -> Int? {
        if let own = own(weekday) { return own.endMinute }
        return endMinute
    }

    /// Gives one day another start. It keeps its length, so usually that's all there is to set.
    public mutating func setStart(_ minute: Int, on weekday: Int) {
        let before = (start: start(on: weekday), end: end(on: weekday))
        var day = days[weekday] ?? DayTime()
        day.startMinute = minute
        day.endMinute = before.end
        if let start = before.start, let end = before.end, end > start {
            day.endMinute = min(minute + end - start, 24 * 60 - 1)
        }
        days[weekday] = day
    }

    /// Gives one day another end.
    public mutating func setEnd(_ minute: Int, on weekday: Int) {
        guard let start = self.start(on: weekday) else { return }
        var day = days[weekday] ?? DayTime()
        day.startMinute = start
        day.endMinute = minute
        days[weekday] = day
    }

    // MARK: All days

    /// The class's weekdays by time, the week's first day first.
    public func slots(for weekdays: Set<Int>) -> [Slot] {
        var out: [Slot] = []
        for day in Self.ordered(weekdays) {
            let start = self.start(on: day), end = self.end(on: day)
            if let i = out.firstIndex(where: { $0.startMinute == start && $0.endMinute == end }) {
                out[i].weekdays.append(day)
            } else {
                out.append(Slot(weekdays: [day], startMinute: start, endMinute: end))
            }
        }
        return out
    }

    /// Without the days the class isn't on. When none is left at the shared time, the first day's time
    /// becomes the shared one.
    public func kept(for weekdays: Set<Int>) -> WeekTimes {
        var out = self
        out.days = days.filter { weekdays.contains($0.key) }
        guard let first = Self.ordered(weekdays).first, weekdays.allSatisfy({ out.days[$0]?.hasOwnTime == true }),
              var day = out.days[first] else { return out }
        out.startMinute = day.startMinute
        out.endMinute = day.endMinute
        day.startMinute = nil
        day.endMinute = nil
        out.days[first] = day.room == nil ? nil : day
        return out
    }

    /// As it is saved: a day that has the shared time again is an ordinary day.
    public func tidied(for weekdays: Set<Int>) -> WeekTimes {
        var out = kept(for: weekdays)
        for (weekday, day) in out.days {
            var day = day
            if day.startMinute == nil || (day.startMinute == out.startMinute && day.endMinute == out.endMinute) {
                day.startMinute = nil
                day.endMinute = nil
            }
            let room = day.room?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            day.room = room.isEmpty ? nil : room
            out.days[weekday] = day == DayTime() ? nil : day
        }
        return out
    }

    /// The same times on all of these days, however they are written down.
    public func isSame(as other: WeekTimes, on weekdays: Set<Int>) -> Bool {
        weekdays.allSatisfy { start(on: $0) == other.start(on: $0) && end(on: $0) == other.end(on: $0) }
    }

    /// Every time is known and ends after it starts, the shared one too.
    public func isComplete(for weekdays: Set<Int>) -> Bool {
        guard let startMinute, let endMinute, endMinute > startMinute else { return false }
        return weekdays.allSatisfy { day in (end(on: day) ?? 0) > (start(on: day) ?? 0) }
    }

    /// Something has a start but no end.
    public func missesEnd(for weekdays: Set<Int>) -> Bool {
        if weekdays.isEmpty { return startMinute != nil && endMinute == nil }
        return weekdays.contains { start(on: $0) != nil && end(on: $0) == nil }
    }

    /// Ends every class that misses its end `minutes` after its start.
    public mutating func fillEnds(length minutes: Int) {
        func end(_ start: Int) -> Int { min(start + minutes, 24 * 60 - 1) }
        if let startMinute, endMinute == nil { endMinute = end(startMinute) }
        for (weekday, day) in days {
            if let start = day.startMinute, day.endMinute == nil { days[weekday]?.endMinute = end(start) }
        }
    }
}
