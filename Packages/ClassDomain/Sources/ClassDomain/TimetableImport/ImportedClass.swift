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
    /// Nil = we have to ask "How often is …?" (a lab, "Week A", a class seen only once).
    public var recurrence: MeetingRecurrence?
    /// Days a repeating class is not in the calendar although it should be: a cancelled class or a break.
    public var daysOff: [CalendarDay]
    /// Last day of the class, when the calendar says so.
    public var lastDay: CalendarDay?
    /// A day it was seen on: the week to suggest when it turns out to be every two weeks.
    public var seenOn: CalendarDay?
    public var notes: [ImportNote]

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

    /// What the user has to fill in before this can be saved.
    public var missing: [ImportGap] {
        var out: [ImportGap] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.name) }
        if weekdays.isEmpty && recurrence?.isExactDates != true { out.append(.day) }
        if startMinute == nil { out.append(.start) }
        if endMinute == nil { out.append(.end) }
        if recurrence == nil { out.append(.howOften) }
        return out
    }

    public mutating func add(_ note: ImportNote) {
        if !notes.contains(note) { notes.append(note) }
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
    case name, day, start, end, howOften

    /// Ready to show.
    public var message: String {
        switch self {
        case .name: return "We couldn't read the name"
        case .day: return "We couldn't see which day"
        case .start: return "We couldn't see when it starts"
        case .end: return "We couldn't see when it ends"
        case .howOften: return "We need to know how often it is"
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

    /// Ready to show.
    public var message: String {
        switch self {
        case .amOrPm: return "It didn't say AM or PM. Check the time"
        case .timeFromPosition: return "We read the time from its place in the grid. Check it"
        case .hardToRead: return "This was hard to read. Check it"
        case .checkName: return "Check the name"
        case .checkDays: return "Check the days"
        case .tookAsRoom(let text): return "We took \u{201C}\(text)\u{201D} as the room"
        case .sameTime(let other): return "Same time as \(other)"
        case .joinedRows: return "We joined several rows into one class. Check the end"
        case .everyOtherWeek: return "It's every other week. Tell us which week is next"
        case .seenOnce: return "We only saw it once"
        case .irregular: return "No regular pattern, so we took the exact days"
        case .onlyChosenDates: return "We only took the days in the dates you chose"
        case .twoWeeksApart: return "We saw it twice, two weeks apart"
        case .movedOnce: return "Your calendar moved this one to another time"
        }
    }
}

/// What an import found.
public struct TimetableImportResult: Sendable, Hashable {
    public var classes: [ImportedClass]
    /// Course names we saw but couldn't find a day or time for: shown, never dropped silently.
    public var unplaced: [String]

    public init(classes: [ImportedClass] = [], unplaced: [String] = []) {
        self.classes = classes
        self.unplaced = unplaced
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
    public var recurrence: MeetingRecurrence

    public init(id: String, name: String, weekdays: Set<Int>, startMinute: Int, endMinute: Int,
                recurrence: MeetingRecurrence = .weekly) {
        self.id = id
        self.name = name
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.recurrence = recurrence
    }
}

/// How an imported class relates to the timetable.
public enum ImportMatch: Sendable, Hashable {
    /// Nothing like it yet.
    case new
    /// It's already there: same name, days and times. Not added again.
    case duplicate(existingID: String)
    /// A class with this name is there, but its days or times differ: the user must say what to do.
    case differs(existingID: String)
}

public enum TimetableImport {
    /// Compares an imported class with the timetable. Never decides to replace anything: `differs` means
    /// "ask".
    public static func match(_ imported: ImportedClass, against existing: [ExistingClass],
                             calendar: Calendar) -> ImportMatch {
        let key = nameKey(imported.name)
        guard !key.isEmpty else { return .new }
        let sameName = existing.filter { nameKey($0.name) == key }
        let days = imported.recurrence?.dateWeekdays(calendar: calendar) ?? imported.weekdays
        if let same = sameName.first(where: { e in
            let existingDays = e.recurrence.dateWeekdays(calendar: calendar) ?? e.weekdays
            return e.startMinute == imported.startMinute
                && (imported.endMinute == nil || e.endMinute == imported.endMinute)
                && !days.isEmpty && days == existingDays
                && sameRhythm(imported.recurrence, e.recurrence, calendar: calendar)
        }) {
            return .duplicate(existingID: same.id)
        }
        // Prefer the one it overlaps with: that is the class whose time was changed.
        let closest = sameName.max { overlap($0, days, imported) < overlap($1, days, imported) }
        return closest.map { .differs(existingID: $0.id) } ?? .new
    }

    private static func overlap(_ e: ExistingClass, _ days: Set<Int>, _ i: ImportedClass) -> Int {
        e.weekdays.intersection(days).count * 2 + (e.startMinute == i.startMinute ? 1 : 0)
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
        guard let s1 = a.startMinute, let s2 = b.startMinute, !a.weekdays.isDisjoint(with: b.weekdays),
              a.recurrence?.isExactDates != true, b.recurrence?.isExactDates != true else { return false }
        let e1 = a.endMinute ?? s1 + 1, e2 = b.endMinute ?? s2 + 1
        return s1 < e2 && s2 < e1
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
