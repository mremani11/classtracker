import Foundation

/// Events with one name, for "Pick which events are classes".
public struct CalendarCandidate: Sendable, Hashable, Identifiable {
    public var id: String
    /// The name it will be saved under.
    public var name: String
    /// What its events are called in the calendar, the most common first. Always shown: the name can hide what
    /// they are ("BIO 201" for "BIO 201 study").
    public var titles: [String] = []
    /// One per time of day.
    public var classes: [ImportedClass]
    /// Ticked at first: only events whose title starts with a course code ("BIO 201", "Lecture BIO 201"). Class
    /// names go to the Crews, so a weekly "Therapy" or "Counseling - SSB 210" must be ticked by hand, and so
    /// must exams, office hours, studying and courses that are cancelled.
    public var looksLikeClass: Bool
    /// Every event of it is cancelled.
    public var isCancelled: Bool
}

/// Finds classes among calendar events: which events are the same class, whether it is every week, every
/// two weeks or on certain days, and from when to when. It uses the calendar's own rule when there is one,
/// else the days it saw. What the chosen dates can't tell (an event seen once) is asked, not guessed.
public enum CalendarRepetition {
    public static func candidates(_ events: [CalendarEvent], in range: DateInterval, calendar: Calendar) -> [CalendarCandidate] {
        func isInside(_ date: Date) -> Bool { date >= range.start && date < range.end }
        let usable = events.filter {
            !$0.isAllDay && !$0.title.trimmingCharacters(in: .whitespaces).isEmpty
                // One that was moved out of these dates still says that it isn't on in them.
                && (isInside($0.start) || ($0.isDetached && $0.originalStart.map(isInside) == true))
                && ClockText.plausibleMinutes.contains($0.minutes(calendar: calendar))
        }
        var out: [CalendarCandidate] = []
        for group in groups(usable, calendar) {
            let classes = TimetableImport.ordered(classes(group.name, group.events, range, calendar))
            guard !classes.isEmpty else { continue }
            let isCancelled = classes.allSatisfy { $0.seenDays.isEmpty && $0.moves.isEmpty }
            let repeats = classes.contains { $0.recurrence != nil && $0.recurrence?.isExactDates == false }
            let isClass = group.isCourse && !group.isActivity && !(group.mayBeActivity && !repeats)
            out.append(CalendarCandidate(id: group.id, name: group.name, titles: titles(group.events), classes: classes,
                                         looksLikeClass: isClass && !isCancelled, isCancelled: isCancelled))
        }
        return out.sorted { a, b in
            a.looksLikeClass != b.looksLikeClass ? a.looksLikeClass : a.name.lowercased() < b.name.lowercased()
        }
    }

    /// What these events are called, the most common first. "Canceled: …" only when all of them are.
    private static func titles(_ events: [CalendarEvent]) -> [String] {
        let on = events.filter { !$0.isCancelled }
        let byTitle = Dictionary(grouping: on.isEmpty ? events : on) { $0.title.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return byTitle.sorted { a, b in (-a.value.count, a.key) < (-b.value.count, b.key) }.map(\.key)
    }

    // MARK: Which events are the same class

    private struct Group {
        var id: String
        var name: String
        var isCourse: Bool
        var isActivity = false
        var mayBeActivity = false
        var events: [CalendarEvent]
    }

    /// By name. Within a course, events that say something else ("BIO 201 Office hours") are apart, unless
    /// they are in the course's own slot (a topic, or its full title in another calendar).
    private static func groups(_ events: [CalendarEvent], _ calendar: Calendar) -> [Group] {
        struct Titled { var title: EventTitle; var event: CalendarEvent }
        let titled = events.map { e -> Titled in
            let title = EventTitle(e.title)
            var event = e
            event.isCancelled = e.isCancelled || title.isCancelled
            // Moved and then cancelled: it's off on the day it was meant for.
            if event.isCancelled, let original = e.originalStart {
                event.start = original
                event.end = original.addingTimeInterval(e.end.timeIntervalSince(e.start))
            }
            return Titled(title: title, event: event)
        }
        var out: [Group] = []
        for (key, all) in Dictionary(grouping: titled, by: { TimetableImport.nameKey($0.title.name) }) where !key.isEmpty {
            guard let first = all.min(by: { $0.event.start < $1.event.start }) else { continue }
            guard first.title.course != nil else {
                out.append(Group(id: key, name: first.title.name, isCourse: false, isActivity: first.title.isActivity, events: all.map(\.event)))
                continue
            }
            func slot(_ e: CalendarEvent) -> [Int] {
                let at = e.isDetached ? e.originalStart ?? e.start : e.start
                return [calendar.component(.weekday, from: at), ClassTime.minute(of: at, calendar: calendar)]
            }
            // What the events say besides the code, the most common first; nothing at all is the plain class.
            let byRest = Dictionary(grouping: all) { TimetableImport.nameKey($0.title.rest) }
                .map { (key: $0.key, events: $0.value.sorted { $0.event.start < $1.event.start }) }
                .sorted { a, b in
                    let (x, y) = (a.events[0].title.isActivity ? 1 : 0, b.events[0].title.isActivity ? 1 : 0)
                    if x != y { return x < y }
                    if a.key.isEmpty != b.key.isEmpty { return a.key.isEmpty }
                    return (-a.events.count, a.key) < (-b.events.count, b.key)
                }
            var main = byRest[0].events
            var others = Array(byRest.dropFirst())
            if !main[0].title.isActivity {
                var slots = Set(main.map { slot($0.event) })
                var grew = true
                while grew {
                    grew = false
                    // Every event with a topic of its own ("BIO 201: Cells"): then a topic on another weekday, at
                    // the same time, is this class too.
                    let hasTopics = Set(main.map(\.title.rest)).count > 1 && main.allSatisfy { !$0.title.rest.isEmpty }
                    let times = Set(slots.map { Array($0.dropFirst()) })
                    for (i, other) in others.enumerated() where !other.events[0].title.isActivity
                        && other.events.contains(where: { slots.contains(slot($0.event)) || (hasTopics && times.contains(Array(slot($0.event).dropFirst()))) }) {
                        main += other.events
                        slots.formUnion(other.events.map { slot($0.event) })
                        others.remove(at: i)
                        grew = true
                        break
                    }
                }
            }
            let title = first.title.name
            let isActivity = main[0].title.isActivity
            out.append(Group(id: key, name: isActivity ? main[0].title.full : title, isCourse: main.allSatisfy(\.title.startsWithCourse), isActivity: isActivity,
                             mayBeActivity: main.contains { $0.title.mayBeActivity }, events: main.map(\.event)))
            for other in others {
                out.append(Group(id: key + "|" + other.key, name: other.events[0].title.full, isCourse: false,
                                 isActivity: true, events: other.events.map(\.event)))
            }
        }
        return out
    }

    // MARK: One name

    private struct Slot: Hashable {
        var weekday: Int
        var start: Int
        var length: Int

        init(_ start: Date, minutes: Int, _ calendar: Calendar) {
            weekday = calendar.component(.weekday, from: start)
            self.start = ClassTime.minute(of: start, calendar: calendar)
            length = minutes
        }

        var end: Int? { start + length < 24 * 60 ? start + length : nil }
    }

    private static func classes(_ name: String, _ all: [CalendarEvent], _ range: DateInterval, _ calendar: Calendar) -> [ImportedClass] {
        // Changed apart from its series and at another time now.
        let usual = Set(all.filter { !$0.isDetached }.map { Slot($0.start, minutes: $0.minutes(calendar: calendar), calendar) })
        func isMoved(_ e: CalendarEvent) -> Bool {
            guard e.isDetached, !e.isCancelled else { return false }
            return e.originalStart.map { $0 != e.start } ?? (!usual.isEmpty && !usual.contains(Slot(e.start, minutes: e.minutes(calendar: calendar), calendar)))
        }
        let moved = all.filter(isMoved)
        let slots = withNextWeekday(Dictionary(grouping: all.filter { !isMoved($0) }) { Slot($0.start, minutes: $0.minutes(calendar: calendar), calendar) }, range, calendar)
            .sorted { ($0.key.start, $0.key.weekday) < ($1.key.start, $1.key.weekday) }
        let movedFrom = Set(moved.compactMap { e in e.originalStart.map { CalendarDay($0, calendar: calendar) } })

        // The same time on several days is one class when the rhythm and the dates are the same.
        var out: [ImportedClass] = []
        for (slot, events) in slots {
            guard let c = one(name, slot, events, movedFrom: movedFrom, range, calendar) else { continue }
            guard let i = out.firstIndex(where: { sameClass($0, c, calendar) }) else {
                out.append(c)
                continue
            }
            out[i].weekdays.formUnion(c.weekdays)
            out[i].listedDays.formUnion(c.listedDays)
            out[i].weekdayEnds.merge(c.weekdayEnds) { max($0, $1) }
            out[i].pausedDays = union(out[i].pausedDays, c.pausedDays)
            out[i].daysOff = union(out[i].daysOff, c.daysOff)
            out[i].cancelledDays = union(out[i].cancelledDays, c.cancelledDays)
            out[i].seenDays = union(out[i].seenDays, c.seenDays)
            out[i].room = out[i].room ?? c.room
            out[i].firstDay = [out[i].firstDay, c.firstDay].compactMap { $0 }.min()
            out[i].lastDay = [out[i].lastDay, c.lastDay].compactMap { $0 }.max()
            if case .dates(let a)? = out[i].recurrence, case .dates(let b)? = c.recurrence { out[i].recurrence = .exactDates(a + b) }
            for note in c.notes { out[i].add(note) }
        }

        // A moved class belongs to its series; on its own, it's a class on that day only.
        for e in moved.sorted(by: { $0.start < $1.start }) {
            let from = e.originalStart.map { CalendarDay($0, calendar: calendar) }, to = CalendarDay(e.start, calendar: calendar)
            let old = e.originalStart.map { Slot($0, minutes: e.minutes(calendar: calendar), calendar) }, new = Slot(e.start, minutes: e.minutes(calendar: calendar), calendar)
            if let from, let old, let i = out.firstIndex(where: { $0.weekdays.contains(old.weekday) && $0.startMinute == old.start && $0.seenDays != [to] && !$0.notes.contains(.movedOnce) }) {
                let move = ImportedMove(from: from, to: to, startMinute: new.start, endMinute: new.end, room: room(e.location))
                if !out[i].moves.contains(move) { out[i].moves.append(move) }
            } else if e.start >= range.start && e.start < range.end {
                var c = ImportedClass(name: name, weekdays: [new.weekday], startMinute: new.start, endMinute: new.end, room: room(e.location),
                                      recurrence: .exactDates([to]), notes: from == nil ? [.movedOnce] : [.movedOnce, .seriesNotSeen])
                c.replaces = from
                c.seenDays = [to]
                out.append(c)
            }
        }
        return out
    }

    /// A repeating event says on which weekdays it is. One that starts in the last days that were looked at has some of
    /// them only after that: "Mondays and Wednesdays", and the dates end on Tuesday. Those are added as the event they
    /// will be, unless that weekday was there already at this time.
    private static func withNextWeekday(_ slots: [Slot: [CalendarEvent]], _ range: DateInterval, _ calendar: Calendar) -> [Slot: [CalendarEvent]] {
        var out = slots
        for event in slots.values.joined() where event.rule == .weekly(1) && !event.isDetached && event.ruleWeekdays.count > 1 {
            let end = event.lastDay(calendar: calendar)
            guard end != .unknown, let weekBefore = calendar.date(byAdding: .day, value: -6, to: event.start) else { continue }
            for days in 1...6 {
                guard let start = calendar.date(byAdding: .day, value: days, to: event.start), start >= range.end,
                      event.ruleWeekdays.contains(calendar.component(.weekday, from: start)) else { continue }
                if case .on(let last) = end, CalendarDay(start, calendar: calendar) > last { continue }
                let slot = Slot(start, minutes: event.minutes(calendar: calendar), calendar)
                guard !(out[slot] ?? []).contains(where: { $0.start >= weekBefore }) else { continue }
                var next = event
                next.start = start
                next.end = start.addingTimeInterval(event.end.timeIntervalSince(event.start))
                next.isCancelled = false
                out[slot, default: []].append(next)
            }
        }
        return out
    }

    private static func union(_ a: [CalendarDay], _ b: [CalendarDay]) -> [CalendarDay] { Array(Set(a + b)).sorted() }

    private static func sameClass(_ a: ImportedClass, _ b: ImportedClass, _ calendar: Calendar) -> Bool {
        a.startMinute == b.startMinute && a.endMinute == b.endMinute && sameRhythmAndDates(a, b, calendar)
    }

    static func sameRhythmAndDates(_ a: ImportedClass, _ b: ImportedClass, _ calendar: Calendar) -> Bool {
        guard let ra = a.recurrence, let rb = b.recurrence else {
            // One question for both, if they were seen in the same week.
            guard a.recurrence == nil, b.recurrence == nil, a.notes == b.notes, a.lastDay == b.lastDay,
                  let x = a.firstDay?.date(in: calendar), let y = b.firstDay?.date(in: calendar) else { return false }
            return Scoring.weekInterval(containing: x, calendar: calendar) == Scoring.weekInterval(containing: y, calendar: calendar)
        }
        switch (ra, rb) {
        case (.dates, .dates): return true
        case (.weekly, .weekly): break
        case (.everyTwoWeeks(let x), .everyTwoWeeks):
            guard x.date(in: calendar).map({ rb.includes($0, calendar: calendar) }) == true else { return false }
        default: return false
        }
        // Together they'd run from the first day of the one to the last day of the other: neither may get
        // days that way that it doesn't have.
        guard a.asksLastDay == b.asksLastDay, (a.lastDay == nil) == (b.lastDay == nil),
              let firstA = a.firstDay, let firstB = b.firstDay else { return false }
        func gains(_ c: ImportedClass, _ rhythm: MeetingRecurrence, _ from: CalendarDay, _ to: CalendarDay, _ isGain: (CalendarDay) -> Bool) -> Bool {
            ClassDays.all(weekdays: c.weekdays, recurrence: rhythm, from: from, to: to, calendar: calendar).contains(where: isGain)
        }
        if gains(b, rb, firstA, firstB, { $0 < firstB }) || gains(a, ra, firstB, firstA, { $0 < firstA }) { return false }
        guard let lastA = a.lastDay, let lastB = b.lastDay else { return true }
        return !gains(b, rb, lastB, lastA, { $0 > lastB }) && !gains(a, ra, lastA, lastB, { $0 > lastA })
    }

    /// The class at one weekday and time.
    private static func one(_ name: String, _ slot: Slot, _ all: [CalendarEvent], movedFrom: Set<CalendarDay>, _ range: DateInterval,
                            _ calendar: Calendar) -> ImportedClass? {
        func days(_ events: [CalendarEvent]) -> Set<CalendarDay> { Set(events.map { CalendarDay($0.start, calendar: calendar) }) }
        let seen = days(all.filter { !$0.isCancelled })
        // In two calendars, on in one of them: it's on.
        let cancelled = days(all.filter(\.isCancelled)).subtracting(seen)
        let known = seen.union(cancelled)
        guard let first = known.min(), let firstDate = first.date(in: calendar) else { return nil }
        var c = ImportedClass(name: name, weekdays: [slot.weekday], startMinute: slot.start, endMinute: slot.end,
                              room: all.compactMap { room($0.location) }.first)
        c.firstDay = first
        c.seenDays = seen.sorted()
        c.cancelledDays = cancelled.sorted()

        // This weekday in the chosen dates, from the first class on.
        var weeks: [CalendarDay] = []
        var day = firstDate
        while day < range.end {
            weeks.append(CalendarDay(day, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 7, to: day) else { break }
            day = next
        }
        let everyOther = weeks.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        /// Days it should be on and isn't, without a word about why. A moved class has its own question.
        func missing(_ expected: [CalendarDay], until: CalendarDay) -> [CalendarDay] {
            expected.filter { !known.contains($0) && !movedFrom.contains($0) && $0 <= until }
        }

        let rules = Set(all.compactMap(\.rule))
        if rules.count == 1, let rule = rules.first,
           // Two series that take turns aren't every two weeks together.
           rule != .weekly(2) || known.isSubset(of: everyOther) {
            var until = weeks.last ?? first
            let ends = Set(all.filter { $0.rule != nil }.map { $0.lastDay(calendar: calendar) })
            if ends.contains(.never) {
                c.lastDay = nil
            } else if ends.contains(.unknown) {
                c.asksLastDay = true
                until = known.max() ?? first
            } else {
                c.lastDay = (ends.compactMap { if case .on(let day) = $0 { return day } else { return nil } } + known).max()
                until = min(until, c.lastDay ?? until)
            }
            switch rule {
            case .weekly(1):
                c.daysOff = missing(weeks, until: until)
            case .weekly(2):
                c.recurrence = .everyTwoWeeks(anchor: first)
                c.daysOff = missing(everyOther, until: until)
            default:
                c.recurrence = .exactDates(known.sorted())
                c.notes = [.onlyChosenDates]
                c.lastDay = nil
                c.asksLastDay = false
            }
            if let last = c.lastDay { c.weekdayEnds = [slot.weekday: last] }
            c.pausedDays = c.daysOff.filter { day in
                all.filter { CalendarDay($0.start, calendar: calendar) < day }.allSatisfy { event in
                    if event.rule != nil, case .on(let end) = event.lastDay(calendar: calendar) { return end < day }
                    return false
                }
            }
            return c
        }

        // No rule, or several: only the days themselves.
        c.listedDays = c.weekdays
        let present = known.union(movedFrom.intersection(weeks)).sorted()
        let last = present.last ?? first
        let steps = present.compactMap { weeks.firstIndex(of: $0) }
        let gaps = zip(steps, steps.dropFirst()).map { $1 - $0 }
        let inside = weeks.filter { $0 <= last }
        /// Its rhythm goes on, but the calendar has no more of them: the last one, or a break.
        func stops(_ expected: [CalendarDay]) {
            guard expected.contains(where: { $0 > last }) else { return }
            c.asksLastDay = true
            c.add(.stopsAfter(last))
        }
        if present.count == 1 {
            c.recurrence = nil
            c.notes = [.seenOnce]
        } else if gaps == [2] {
            c.recurrence = nil
            c.notes = [.twoWeeksApart]
        } else if present.count >= 3, gaps.contains(2), gaps.allSatisfy({ $0 % 2 == 0 }) {
            c.recurrence = .everyTwoWeeks(anchor: first)
            c.daysOff = missing(everyOther, until: last)
            stops(everyOther)
        } else if Double(present.count) / Double(inside.count) > 0.6 {
            c.daysOff = missing(inside, until: last)
            stops(weeks)
        } else {
            c.recurrence = .exactDates(known.sorted())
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
