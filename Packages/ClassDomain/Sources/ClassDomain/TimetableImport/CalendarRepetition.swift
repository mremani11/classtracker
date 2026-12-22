import Foundation

/// One event from the phone's calendars, as a plain value.
public struct CalendarEvent: Sendable, Hashable {
    /// How the event repeats, when the calendar says so.
    public enum Rule: Sendable, Hashable {
        /// Every `n` weeks. A daily event is `.weekly(1)` on each of its days.
        case weekly(Int)
        case other
    }

    public var title: String
    public var location: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var isCancelled: Bool
    /// This one was changed apart from its series (moved to another time).
    public var isDetached: Bool
    /// Nil = the calendar has no rule for it: a single event, or a school calendar that lists each class.
    public var rule: Rule?
    /// Last day of the series, when it has one.
    public var seriesEnd: Date?
    /// The series ends after a number of times: we don't know the day.
    public var endsAfterCount: Bool

    public init(title: String, location: String? = nil, start: Date, end: Date, isAllDay: Bool = false,
                isCancelled: Bool = false, isDetached: Bool = false, rule: Rule? = nil, seriesEnd: Date? = nil,
                endsAfterCount: Bool = false) {
        self.title = title
        self.location = location
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.isCancelled = isCancelled
        self.isDetached = isDetached
        self.rule = rule
        self.seriesEnd = seriesEnd
        self.endsAfterCount = endsAfterCount
    }
}

/// Events with one name, for "Pick which events are classes".
public struct CalendarCandidate: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// One per time of day.
    public var classes: [ImportedClass]
    /// Ticked at first: it repeats, or its name says it's a class.
    public var looksLikeClass: Bool
}

/// Finds classes among calendar events: which events are the same class, and whether it is every week,
/// every two weeks or on certain days. It uses the calendar's own rule when there is one, else the days
/// it saw. What the chosen dates can't tell (an event seen once) is asked, not guessed.
public enum CalendarRepetition {
    public static func candidates(_ events: [CalendarEvent], in range: DateInterval, calendar: Calendar) -> [CalendarCandidate] {
        let usable = events.filter {
            !$0.isAllDay && $0.start >= range.start && $0.start < range.end
                && !$0.title.trimmingCharacters(in: .whitespaces).isEmpty
                && ClockText.plausibleMinutes.contains(Int($0.end.timeIntervalSince($0.start) / 60))
        }
        let byName = Dictionary(grouping: usable) { TimetableImport.nameKey(name(of: $0.title)) }
        var out: [CalendarCandidate] = []
        for (key, events) in byName where !key.isEmpty {
            guard let first = events.min(by: { $0.start < $1.start }) else { continue }
            let classes = TimetableImport.ordered(classes(name(of: first.title), events, range, calendar))
            guard !classes.isEmpty else { continue }
            let titled = events.contains { e in
                !CourseText.codes(in: e.title).isEmpty || CourseText.component(in: e.title) != nil || CourseText.isLecture(e.title)
            }
            let repeats = classes.contains { $0.recurrence != nil && $0.recurrence?.isExactDates == false }
            out.append(CalendarCandidate(id: key, name: classes[0].name, classes: classes, looksLikeClass: titled || repeats))
        }
        return out.sorted { a, b in
            a.looksLikeClass != b.looksLikeClass ? a.looksLikeClass : a.name.lowercased() < b.name.lowercased()
        }
    }

    /// "BIO 201 - Introduction to Biology (Lab)" → "BIO 201 lab"; a title without a code stays as it is.
    static func name(of title: String) -> String {
        guard let code = CourseText.codes(in: title).first else {
            return title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return code.name + (CourseText.component(in: title).map { " " + $0 } ?? "")
    }

    // MARK: One name

    private struct Slot: Hashable {
        var weekday: Int
        var start: Int
        var length: Int
    }

    private static func classes(_ name: String, _ events: [CalendarEvent], _ range: DateInterval,
                                _ calendar: Calendar) -> [ImportedClass] {
        let slots = Dictionary(grouping: events) { e -> Slot in
            // Clock time, not seconds: 9:00 stays 9:00 when the clocks change.
            let c = calendar.dateComponents([.weekday, .hour, .minute], from: e.start)
            return Slot(weekday: c.weekday ?? 1, start: (c.hour ?? 0) * 60 + (c.minute ?? 0),
                        length: Int(e.end.timeIntervalSince(e.start) / 60))
        }
        let sorted = slots.sorted { ($0.key.start, $0.key.weekday) < ($1.key.start, $1.key.weekday) }
        // The same time on several days is one class when the rhythm is the same.
        var out: [ImportedClass] = []
        for (slot, events) in sorted {
            let moved = events.allSatisfy(\.isDetached) && slots.count > 1
            guard let c = one(name, slot, events, moved: moved, range, calendar) else { continue }
            guard let i = out.firstIndex(where: { sameClass($0, c, calendar) }) else {
                out.append(c)
                continue
            }
            out[i].weekdays.formUnion(c.weekdays)
            out[i].daysOff = Array(Set(out[i].daysOff + c.daysOff)).sorted()
            out[i].room = out[i].room ?? c.room
            out[i].lastDay = [out[i].lastDay, c.lastDay].compactMap { $0 }.max()
            out[i].seenOn = [out[i].seenOn, c.seenOn].compactMap { $0 }.min()
            if case .dates(let a)? = out[i].recurrence, case .dates(let b)? = c.recurrence { out[i].recurrence = .exactDates(a + b) }
            for note in c.notes { out[i].add(note) }
        }
        return out
    }

    private static func sameClass(_ a: ImportedClass, _ b: ImportedClass, _ calendar: Calendar) -> Bool {
        guard a.startMinute == b.startMinute, a.endMinute == b.endMinute else { return false }
        guard let ra = a.recurrence, let rb = b.recurrence else {
            // One question for both, if they were seen in the same week.
            guard a.recurrence == nil, b.recurrence == nil, a.notes == b.notes,
                  let x = a.seenOn?.date(in: calendar), let y = b.seenOn?.date(in: calendar) else { return false }
            return Scoring.weekInterval(containing: x, calendar: calendar) == Scoring.weekInterval(containing: y, calendar: calendar)
        }
        switch (ra, rb) {
        case (.weekly, .weekly), (.dates, .dates): return true
        case (.everyTwoWeeks(let x), .everyTwoWeeks): return x.date(in: calendar).map { rb.includes($0, calendar: calendar) } ?? false
        default: return false
        }
    }

    /// The class at one weekday and time.
    private static func one(_ name: String, _ slot: Slot, _ all: [CalendarEvent], moved: Bool, _ range: DateInterval,
                            _ calendar: Calendar) -> ImportedClass? {
        let events = all.filter { !$0.isCancelled }
        let days = Array(Set(events.map { CalendarDay($0.start, calendar: calendar) })).sorted()
        guard let first = days.first, let last = days.last, let firstDate = first.date(in: calendar) else { return nil }
        let end = slot.start + slot.length
        var c = ImportedClass(name: name, weekdays: [slot.weekday], startMinute: slot.start, endMinute: end < 24 * 60 ? end : nil,
                              room: events.compactMap { room($0.location) }.first)
        c.seenOn = first
        if moved {
            // A class moved once is on that day only.
            c.recurrence = .exactDates(days)
            c.notes = [.movedOnce]
            return c
        }

        // This weekday in the chosen dates, from the first class on.
        var weeks: [CalendarDay] = []
        var day = firstDate
        while day < range.end {
            weeks.append(CalendarDay(day, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 7, to: day) else { break }
            day = next
        }
        let everyOther = weeks.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        let seen = Set(days)

        if let rule = events.compactMap(\.rule).first {
            c.lastDay = events.compactMap(\.seriesEnd).max().map { CalendarDay($0, calendar: calendar) }
            // Missing days are days off up to the end of the series (or the last class seen, if we don't know it).
            let until = c.lastDay ?? (events.contains(where: \.endsAfterCount) ? last : weeks.last ?? last)
            switch rule {
            case .weekly(1):
                c.daysOff = weeks.filter { !seen.contains($0) && $0 <= until }
            case .weekly(2):
                c.recurrence = .everyTwoWeeks(anchor: first)
                c.daysOff = everyOther.filter { !seen.contains($0) && $0 <= until }
            default:
                c.recurrence = .exactDates(days)
                c.notes = [.onlyChosenDates]
            }
            return c
        }

        // No rule: only the days themselves.
        let steps = days.compactMap { weeks.firstIndex(of: $0) }
        let gaps = zip(steps, steps.dropFirst()).map { $1 - $0 }
        let inside = weeks.filter { $0 <= last }
        if days.count == 1 {
            c.recurrence = nil
            c.notes = [.seenOnce]
        } else if gaps == [2] {
            c.recurrence = nil
            c.notes = [.twoWeeksApart]
        } else if days.count >= 3, gaps.contains(2), gaps.allSatisfy({ $0 % 2 == 0 }) {
            c.recurrence = .everyTwoWeeks(anchor: first)
            c.daysOff = everyOther.filter { !seen.contains($0) && $0 <= last }
        } else if Double(days.count) / Double(inside.count) > 0.6 {
            c.daysOff = inside.filter { !seen.contains($0) }
        } else {
            c.recurrence = .exactDates(days)
            c.notes = [.irregular]
        }
        return c
    }

    /// The first line of a location, unless it's a link.
    private static func room(_ location: String?) -> String? {
        guard let line = location?.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces),
              !line.isEmpty, !line.contains("://") else { return nil }
        return line
    }
}
