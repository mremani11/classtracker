import Foundation

/// A class read from a screenshot or the phone's calendars, before the user has checked it
/// (docs/PRODUCT.md, "Timetable"). Nothing here is saved: the check screen shows it, the user fixes
/// what's missing, and only then it becomes a timetable class.
///
/// What couldn't be read is nil or empty (`missing`) and must be filled in before saving. What was read
/// but could be wrong has a note (`notes`), which the check screen shows. Nothing is guessed silently.
public struct ImportedClass: Sendable, Hashable, Identifiable {
    /// Only unique within one import.
    public var id: String
    /// "BIO 201", "BIO 201 lab". Empty = not found.
    public var name: String
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    public var weekdays: Set<Int>
    /// Minutes after local midnight.
    public var startMinute: Int?
    public var endMinute: Int?
    public var room: String?
    /// Weekdays with another time or room.
    public var dayTimes: [Int: DayTime] = [:]
    /// Nil = we have to ask "How often is …?" (a lab, "Week A", a class seen only once).
    public var recurrence: MeetingRecurrence?
    /// Days a repeating class is not in the calendar although it should be: a break, or a deleted class.
    /// The calendar doesn't say why.
    public var daysOff: [CalendarDay]
    /// Days the calendar says it's cancelled.
    public var cancelledDays: [CalendarDay] = []
    /// Classes the calendar moved to another day or time.
    public var moves: [ImportedMove] = []
    /// First day of the class in the dates that were looked at. Nil = not known: the term's first day.
    public var firstDay: CalendarDay?
    /// Last day of the class, when the calendar says so. Nil = the term's last day, or `asksLastDay`.
    public var lastDay: CalendarDay?
    /// It ends before the term does, but the calendar doesn't say when.
    public var asksLastDay = false
    /// The days it was seen on, cancelled ones left out.
    public var seenDays: [CalendarDay] = []
    /// Weekdays on which the calendar lists each class by itself, without a rule: it doesn't say if there are more.
    public var listedDays: Set<Int> = []
    /// The last day of each weekday, where a repeating event gives one. Two of them can end in the same week.
    public var weekdayEnds: [Int: CalendarDay] = [:]
    /// Days off that are certain: one repeating event had ended and the next one hadn't begun.
    public var pausedDays: [CalendarDay] = []
    /// A class seen only on the day it was moved to: the day it was moved from.
    public var replaces: CalendarDay?
    /// Two course codes that could both be the class, the other one its room: the user picks (`name` is
    /// empty until then).
    public var nameChoices: [String] = []
    public var notes: [ImportNote]
    /// The classes this one was made of, when it was found at several times (`TimetableImport.joinedByDay`).
    public var parts: [ImportedClass] = []

    /// A day it was seen on: the week to suggest when it turns out to be every two weeks.
    public var seenOn: CalendarDay? { seenDays.min() }

    public init(id: String = "", name: String, weekdays: Set<Int>, startMinute: Int?, endMinute: Int?,
                room: String? = nil, recurrence: MeetingRecurrence? = .weekly, daysOff: [CalendarDay] = [],
                notes: [ImportNote] = []) {
        self.id = id
        self.name = name
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.room = room
        self.recurrence = recurrence
        self.daysOff = daysOff
        self.notes = notes
    }

    public var times: WeekTimes { WeekTimes(startMinute: startMinute, endMinute: endMinute, days: dayTimes) }

    /// What the user has to fill in before this can be saved.
    public var missing: [ImportGap] {
        var out: [ImportGap] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.name) }
        if weekdays.isEmpty && recurrence?.isExactDates != true { out.append(.day) }
        if startMinute == nil { out.append(.start) }
        if endMinute == nil || times.missesEnd(for: weekdays) { out.append(.end) }
        if recurrence == nil { out.append(.howOften) }
        if asksLastDay && lastDay == nil { out.append(.lastDay) }
        return out
    }

    /// Not offered as a class: cancelled, an exam or office hours. The notes say which.
    var isLeftOut: Bool { notes.contains(.cancelled) || notes.contains(.notAClass) }

    public mutating func add(_ note: ImportNote) {
        if !notes.contains(note) { notes.append(note) }
    }
}

/// One class of a series that the calendar moved.
public struct ImportedMove: Sendable, Hashable {
    /// The day it would have been on.
    public var from: CalendarDay
    public var to: CalendarDay
    public var startMinute: Int
    public var endMinute: Int?
    public var room: String?

    public init(from: CalendarDay, to: CalendarDay, startMinute: Int, endMinute: Int?, room: String? = nil) {
        self.from = from
        self.to = to
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.room = room
    }
}

extension MeetingRecurrence {
    public var isExactDates: Bool {
        if case .dates = self { return true }
        return false
    }
}

/// Something an imported class still needs.
public enum ImportGap: Sendable, Hashable {
    case name, day, start, end, howOften, lastDay

    /// Ready to show.
    public var message: String {
        switch self {
        case .name: return "We couldn't read the name"
        case .day: return "We couldn't see which day"
        case .start: return "We couldn't see when it starts"
        case .end: return "We couldn't see when it ends"
        case .howOften: return "We need to know how often it is"
        case .lastDay: return "We couldn't see when its last class is"
        }
    }
}

/// Something we read but aren't sure of.
public enum ImportNote: Sendable, Hashable {
    /// No AM or PM in the picture, and both are possible.
    case amOrPm
    /// The time comes from where the class sits next to the hours, not from text on it.
    case timeFromPosition
    case hardToRead
    case checkName
    case checkDays
    /// Text that looks like a course code but was taken as the room.
    case tookAsRoom(String)
    /// Another class in this import has the same day and time.
    case sameTime(String)
    /// It filled several rows of the timetable, read as one long class.
    case joinedRows
    /// The timetable says every other week, but not which week is next.
    case everyOtherWeek
    /// It says something about weeks ("Weeks 1, 3, 5"), but not in a way we can use.
    case someWeeks
    /// The timetable gives this class dates of its own.
    case ownDates
    /// Seen only once in the dates that were looked at.
    case seenOnce
    /// It has no regular pattern in the calendar, so we took the exact days.
    case irregular
    /// A pattern longer than two weeks: only the days in the chosen dates are known.
    case onlyChosenDates
    /// Seen twice, two weeks apart: every two weeks, or one was cancelled.
    case twoWeeksApart
    /// Moved to another time once.
    case movedOnce
    /// Only the moved one is in the chosen dates, not the weekly class it belongs to.
    case seriesNotSeen
    /// The calendar has no more of them after this day, inside the dates that were looked at.
    case stopsAfter(CalendarDay)
    /// The names of its events differ, so it may be more than one thing.
    case otherNames
    /// "Maths test", "Chess club".
    case maybeNotAClass
    /// It says it's cancelled, or that you dropped it.
    case cancelled
    /// An exam, office hours, a deadline…
    case notAClass

    /// Ready to show.
    public var message: String {
        switch self {
        case .amOrPm: return "It didn't say AM or PM. Check the time"
        case .timeFromPosition: return "We guessed the time from its place in your picture. Check it"
        case .hardToRead: return "This was hard to read. Check it"
        case .checkName: return "Check the name"
        case .checkDays: return "Check the days"
        case .tookAsRoom(let text): return "We took \u{201C}\(text)\u{201D} as the room"
        case .sameTime(let other): return "Same time as \(other)"
        case .joinedRows: return "It fills several rows in your picture. Check when it ends"
        case .everyOtherWeek: return "It's every other week. Tell us which week is next"
        case .ownDates: return "It has dates of its own. Check its first and last day"
        case .seenOnce: return "We only saw it once"
        case .irregular: return "It isn't on the same days every week, so we took the exact days"
        case .onlyChosenDates: return "We only took the days in the dates you chose"
        case .twoWeeksApart: return "We saw it twice, two weeks apart"
        case .someWeeks: return "It's only in some weeks. Tell us which"
        case .movedOnce: return "Your calendar moved this one to another time"
        case .seriesNotSeen: return "The weekly class itself isn't in the dates you chose. To get it, look at more weeks"
        case .stopsAfter: return "It stops in your calendar. Check its last day"
        case .otherNames: return "The names in your calendar differ. Check it"
        case .maybeNotAClass: return "Is this a class? Remove it if it isn't"
        case .cancelled: return "It says it's cancelled or dropped"
        case .notAClass: return "It looks like an exam or office hours"
        }
    }
}

/// What an import found.
public struct TimetableImportResult: Sendable, Hashable {
    public var classes: [ImportedClass]
    /// Course names we saw but couldn't find a day or time for: shown, never dropped silently.
    public var unplaced: [String]
    /// What we saw but don't take for a class (cancelled, an exam, office hours), with a note that says
    /// why. The user can still add it.
    public var leftOut: [ImportedClass]
    /// The dates that were looked at in a calendar, both included. Nil for a screenshot.
    public var lookedAt: ClosedRange<CalendarDay>?

    public init(classes: [ImportedClass] = [], unplaced: [String] = [], leftOut: [ImportedClass] = [],
                lookedAt: ClosedRange<CalendarDay>? = nil) {
        self.classes = classes
        self.unplaced = unplaced
        self.leftOut = leftOut
        self.lookedAt = lookedAt
    }
}

// MARK: - Classes already in the timetable

/// A class already in the timetable, for finding duplicates.
public struct ExistingClass: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var weekdays: Set<Int>
    public var startMinute: Int
    public var endMinute: Int
    /// Weekdays with another time.
    public var dayTimes: [Int: DayTime]
    public var recurrence: MeetingRecurrence
    /// Its term.
    public var firstDay: CalendarDay
    public var lastDay: CalendarDay

    public init(id: String, name: String, weekdays: Set<Int>, startMinute: Int, endMinute: Int, dayTimes: [Int: DayTime] = [:],
                recurrence: MeetingRecurrence = .weekly, firstDay: CalendarDay, lastDay: CalendarDay) {
        self.id = id
        self.name = name
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.dayTimes = dayTimes
        self.recurrence = recurrence
        self.firstDay = firstDay
        self.lastDay = lastDay
    }

    public var times: WeekTimes { WeekTimes(startMinute: startMinute, endMinute: endMinute, days: dayTimes) }

    /// The days it meets from `from` to `to`, both included.
    public func days(from: CalendarDay, to: CalendarDay, calendar: Calendar) -> [CalendarDay] {
        ClassDays.all(weekdays: weekdays, recurrence: recurrence, from: max(from, firstDay), to: min(to, lastDay), calendar: calendar)
    }
}

/// How an imported class relates to the timetable.
public enum ImportMatch: Sendable, Hashable {
    /// Nothing like it yet.
    case new
    /// It's already there: same name, days, times and dates. Not added again.
    case duplicate(existingID: String)
    /// It's there, but it starts later or ends sooner or later than what was found: ask to change that.
    case otherDates(existingID: String)
    /// A class with this name is there, but its days or times differ: the user must say what to do.
    case differs(existingID: String)
}

public enum TimetableImport {
    /// Compares an imported class with the timetable. Never decides to replace anything: `otherDates` and
    /// `differs` mean "ask".
    ///
    /// Only classes whose term reaches the imported one count: the same class in an earlier term is
    /// history, and this one is new.
    ///
    /// - Parameters:
    ///   - knowsFirstDay: `firstDay` comes from the calendar, not from the term we assume.
    ///   - knowsLastDay: the same for `lastDay`.
    public static func match(_ imported: ImportedClass, against existing: [ExistingClass], knowsFirstDay: Bool = true,
                             knowsLastDay: Bool = false, calendar: Calendar) -> ImportMatch {
        let key = nameKey(imported.name)
        guard !key.isEmpty else { return .new }
        let sameName = existing.filter { nameKey($0.name) == key && shareTime($0, imported) }
        let days = imported.recurrence?.dateWeekdays(calendar: calendar) ?? imported.weekdays
        let sameSlot = sameName.filter { sameTimes(imported, $0, calendar: calendar) }
        if let same = sameSlot.first(where: { sameDates(imported, $0, knowsFirstDay: knowsFirstDay, knowsLastDay: knowsLastDay, calendar: calendar) }) {
            return .duplicate(existingID: same.id)
        }
        if let same = sameSlot.first { return .otherDates(existingID: same.id) }
        // Prefer the one it overlaps with: that is the class whose time was changed.
        let closest = sameName.max { overlap($0, days, imported) < overlap($1, days, imported) }
        return closest.map { .differs(existingID: $0.id) } ?? .new
    }

    /// The same days, times and rhythm, whatever their names and dates are.
    public static func sameTimes(_ imported: ImportedClass, _ e: ExistingClass, calendar: Calendar) -> Bool {
        let days = imported.recurrence?.dateWeekdays(calendar: calendar) ?? imported.weekdays
        return !days.isEmpty && days == (e.recurrence.dateWeekdays(calendar: calendar) ?? e.weekdays)
            && days.allSatisfy { sameTime(imported.times, e.times, on: $0) }
            && sameRhythm(imported.recurrence, e.recurrence, calendar: calendar)
    }

    /// An end that couldn't be read is the one we have.
    private static func sameTime(_ found: WeekTimes, _ saved: WeekTimes, on weekday: Int) -> Bool {
        let end = found.end(on: weekday)
        return found.start(on: weekday) == saved.start(on: weekday) && (end == nil || end == saved.end(on: weekday))
    }

    /// Do they overlap on this weekday? One whose end isn't known is there for a minute.
    private static func overlap(_ a: WeekTimes, _ b: WeekTimes, on weekday: Int?) -> Bool {
        guard let startA = a.start(on: weekday), let startB = b.start(on: weekday) else { return false }
        return startA < max(b.end(on: weekday) ?? 0, startB + 1) && startB < max(a.end(on: weekday) ?? 0, startA + 1)
    }

    /// Classes in the timetable that are on at the same time as this one, whatever they're called: the same
    /// class under another name, or two classes at once.
    public static func clashes(_ imported: ImportedClass, with existing: [ExistingClass], calendar: Calendar) -> [ExistingClass] {
        existing.filter { e in
            // Most classes are at other times: no need to go through their days.
            guard (1...7).contains(where: { overlap(imported.times, e.times, on: $0) }) else { return false }
            let from = max(imported.firstDay ?? e.firstDay, e.firstDay)
            // A term is long enough to meet once in every rhythm; exact days can be further away.
            let to = min(imported.lastDay ?? e.lastDay, e.lastDay)
            let theirs = Set(e.days(from: from, to: to, calendar: calendar))
            return ClassDays.all(weekdays: imported.weekdays, recurrence: imported.recurrence ?? .weekly, from: from, to: to, calendar: calendar)
                .contains { theirs.contains($0) && overlap(imported.times, e.times, on: $0.weekday(in: calendar)) }
        }
    }

    /// Are two imported classes ever on at the same time? One that isn't known to stop goes on.
    public static func meetTogether(_ a: ImportedClass, _ b: ImportedClass, calendar: Calendar) -> Bool {
        guard (1...7).contains(where: { overlap(a.times, b.times, on: $0) }),
              let from = [a.firstDay, b.firstDay].compactMap({ $0 }).max(), let first = from.date(in: calendar) else { return false }
        // Long enough for every rhythm.
        let later = calendar.date(byAdding: .day, value: 366, to: first).map { CalendarDay($0, calendar: calendar) } ?? from
        let to = [a.lastDay, b.lastDay].compactMap { $0 }.min() ?? later
        func days(_ c: ImportedClass) -> [CalendarDay] {
            ClassDays.all(weekdays: c.weekdays, recurrence: c.recurrence ?? .weekly, from: from, to: to, calendar: calendar)
        }
        let both = Set(days(a)).intersection(days(b))
        return Set(both.compactMap { $0.weekday(in: calendar) }).contains { overlap(a.times, b.times, on: $0) }
    }

    /// Do their terms have a day in common?
    private static func shareTime(_ e: ExistingClass, _ i: ImportedClass) -> Bool {
        e.lastDay >= (i.firstDay ?? e.lastDay) && e.firstDay <= (i.lastDay ?? e.firstDay)
    }

    /// No class of the one falls outside the term of the other. An existing class that goes on longer is
    /// only a difference when the calendar says that it stops.
    private static func sameDates(_ i: ImportedClass, _ e: ExistingClass, knowsFirstDay: Bool, knowsLastDay: Bool,
                                  calendar: Calendar) -> Bool {
        func found(_ from: CalendarDay, _ to: CalendarDay) -> [CalendarDay] {
            ClassDays.all(weekdays: i.weekdays, recurrence: i.recurrence ?? .weekly, from: from, to: to, calendar: calendar)
        }
        // Saved for single days, and seen on some of those: it's that one, however often it is.
        if i.recurrence == nil, !i.seenDays.isEmpty, case .dates(let days) = e.recurrence { return Set(i.seenDays).isSubset(of: days) }
        if knowsFirstDay, let first = i.firstDay, first < e.firstDay, found(first, e.firstDay).contains(where: { $0 < e.firstDay }) { return false }
        guard let last = i.lastDay, i.recurrence?.isExactDates != true else { return true }
        if last > e.lastDay, found(e.lastDay, last).contains(where: { $0 > e.lastDay }) { return false }
        return !knowsLastDay || last >= e.lastDay || !e.days(from: last, to: e.lastDay, calendar: calendar).contains { $0 > last }
    }

    private static func overlap(_ e: ExistingClass, _ days: Set<Int>, _ i: ImportedClass) -> Int {
        let common = e.weekdays.intersection(days)
        let sameStart = e.startMinute == i.startMinute || common.contains { e.times.start(on: $0) == i.times.start(on: $0) }
        return common.count * 2 + (sameStart ? 1 : 0)
    }

    /// A class whose rhythm we still have to ask about matches any rhythm.
    private static func sameRhythm(_ a: MeetingRecurrence?, _ b: MeetingRecurrence, calendar: Calendar) -> Bool {
        guard let a else { return true }
        switch (a, b) {
        case (.weekly, .weekly): return true
        case (.everyTwoWeeks, .everyTwoWeeks(let anchor)):
            return anchor.date(in: calendar).map { a.includes($0, calendar: calendar) } ?? false
        case (.dates(let x), .dates(let y)): return Set(x).isSubset(of: Set(y))
        default: return false
        }
    }

    /// A name for comparing: no case, spaces or punctuation, and the letters and digits that text
    /// recognition mixes up (0/O, 1/I/L) folded together.
    public static func nameKey(_ name: String) -> String {
        String(name.uppercased().compactMap { c -> Character? in
            switch c {
            case "O": return "0"
            case "I", "L", "|": return "1"
            default: return c.isLetter || c.isNumber ? c : nil
            }
        })
    }

    /// Notes on classes in this import that share a day and time ("Same time as CHEM 110").
    public static func markSameTimes(_ classes: [ImportedClass]) -> [ImportedClass] {
        var out = classes
        for i in out.indices {
            out[i].notes.removeAll { if case .sameTime = $0 { return true } else { return false } }
        }
        for i in out.indices {
            for j in out.indices where i != j && clash(classes[i], classes[j]) {
                out[i].add(.sameTime(classes[j].name))
            }
        }
        return out
    }

    static func clash(_ a: ImportedClass, _ b: ImportedClass) -> Bool {
        guard a.recurrence?.isExactDates != true, b.recurrence?.isExactDates != true,
              // One stops before the other starts: a class that got another time during the term.
              !isOver(a, before: b), !isOver(b, before: a) else { return false }
        return a.weekdays.intersection(b.weekdays).contains { overlap(a.times, b.times, on: $0) }
    }

    private static func isOver(_ a: ImportedClass, before b: ImportedClass) -> Bool {
        guard let last = a.lastDay, let first = b.firstDay else { return false }
        return last < first
    }

    /// Classes with the same name and times on different days are one class, in timetable order.
    static func merged(_ raw: [ImportedClass]) -> [ImportedClass] {
        var out: [ImportedClass] = []
        // Known end times first, so a day whose end couldn't be read joins the others.
        for c in raw.filter({ $0.endMinute != nil }) + raw.filter({ $0.endMinute == nil }) {
            let key = nameKey(c.name)
            if let i = out.firstIndex(where: {
                !key.isEmpty && nameKey($0.name) == key && $0.startMinute == c.startMinute
                    && ($0.endMinute == c.endMinute || (c.endMinute == nil && c.startMinute != nil))
                    && $0.recurrence == c.recurrence
                    // A day we couldn't see stays a question of its own.
                    && $0.weekdays.isEmpty == c.weekdays.isEmpty
            }) {
                if out[i].endMinute != c.endMinute { out[i].add(.hardToRead) }
                out[i].weekdays.formUnion(c.weekdays)
                out[i].room = out[i].room ?? c.room
                out[i].daysOff = Array(Set(out[i].daysOff + c.daysOff)).sorted()
                c.notes.forEach { out[i].add($0) }
            } else {
                out.append(c)
            }
        }
        return ordered(out)
    }

    /// Sorted like a timetable (Monday first, then by time), numbered, with "same time" notes.
    public static func ordered(_ classes: [ImportedClass]) -> [ImportedClass] {
        var out = classes.sorted { sortKey($0) < sortKey($1) }
        for i in out.indices { out[i].id = "\(i + 1)" }
        return markSameTimes(out)
    }

    private static func sortKey(_ c: ImportedClass) -> (Int, Int, String) {
        (c.weekdays.map { ($0 + 5) % 7 }.min() ?? 7, c.startMinute ?? 24 * 60, c.name)
    }
}
