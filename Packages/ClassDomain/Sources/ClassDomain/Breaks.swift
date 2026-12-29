import Foundation

/// Why a break was refused. `message` is ready to show.
public enum ClassBreakError: Error, LocalizedError, Sendable, Hashable {
    /// It would start before today: what has been is settled.
    case startsInThePast
    case endsBeforeItStarts
    case tooLong
    /// The saved breaks (or the timetable) are there but can't be read: nothing may replace them.
    case unreadable

    public var message: String {
        switch self {
        case .startsInThePast: return "A break can't start before today."
        case .endsBeforeItStarts: return "The last day is before the first one."
        case .tooLong: return "A break can be at most \(ClassBreaks.maxDays) days."
        case .unreadable: return "Your breaks can't be read right now, so nothing was changed. Try again in a moment."
        }
    }

    public var errorDescription: String? { message }
}

/// "No classes from … to …": reading week, holidays. Every class that starts on these days is marked
/// "Not on this week" (`NotOnThisWeek.Entry.breakID`), so it counts neither way, gets no reminder and no
/// miss, and streaks pause. The days themselves are kept too, so that a class added or moved later, or a
/// timetable imported again, has the break as well.
public struct ClassBreak: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var first: CalendarDay
    /// The last day without classes.
    public var last: CalendarDay
    /// Single classes that are on after all (`ClassBreaks.putBackOn`).
    var backOn: Set<BackOn> = []

    struct BackOn: Codable, Sendable, Hashable {
        var classID: String
        var day: CalendarDay
    }

    public init(id: String, first: CalendarDay, last: CalendarDay) {
        self.id = id
        self.first = first
        self.last = last
    }

    public func contains(_ day: CalendarDay) -> Bool { first <= day && day <= last }

    /// Whether the break takes this class off on this day.
    public func covers(classID: String, on day: CalendarDay) -> Bool {
        contains(day) && !backOn.contains(BackOn(classID: classID, day: day))
    }

    /// Whether it can take a class off that starts then. Never one that has started: a break is no way to
    /// erase a class already missed. (Nor one that has a result: a photo can be taken 5 minutes early.)
    public static func canTakeOff(_ scheduledStart: Date, at now: Date) -> Bool { scheduledStart > now }
}

/// My breaks, first to last. They may overlap: a class is off as long as one covers it.
public struct ClassBreaks: Codable, Sendable, Hashable {
    /// Long enough for the winter holidays. Each class in a break is sent to every Crew.
    public static let maxDays = 60

    public private(set) var list: [ClassBreak]

    public init(_ list: [ClassBreak] = []) {
        self.list = list.sorted { ($0.first, $0.last, $0.id) < ($1.first, $1.last, $1.id) }
    }

    @discardableResult
    public mutating func add(from first: CalendarDay, to last: CalendarDay, id: String = UUID().uuidString,
                             now: Date, calendar: Calendar) throws -> ClassBreak {
        if let problem = Self.problem(from: first, to: last, now: now, calendar: calendar) { throw problem }
        let new = ClassBreak(id: id, first: first, last: last)
        self = ClassBreaks(list + [new])
        return new
    }

    public static func problem(from first: CalendarDay, to last: CalendarDay, now: Date, calendar: Calendar) -> ClassBreakError? {
        if first < CalendarDay(now, calendar: calendar) { return .startsInThePast }
        if last < first { return .endsBeforeItStarts }
        guard let a = first.date(in: calendar), let b = last.date(in: calendar),
              let days = calendar.dateComponents([.day], from: a, to: b).day, days < maxDays else { return .tooLong }
        return nil
    }

    /// Undoes a break from now on. The days that have been stay as they were.
    public mutating func undo(_ id: String, now: Date, calendar: Calendar) {
        guard let i = list.firstIndex(where: { $0.id == id }),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
                  .map({ CalendarDay($0, calendar: calendar) }) else { return }
        list[i].last = min(list[i].last, yesterday)
        if list[i].last < list[i].first { list.remove(at: i) }
    }

    /// The break that takes this class off, other than `id`.
    public func other(than id: String, covering classID: String, on day: CalendarDay) -> ClassBreak? {
        list.first { $0.id != id && $0.covers(classID: classID, on: day) }
    }

    /// One class in a break is on after all.
    public mutating func putBackOn(classID: String, on day: CalendarDay) {
        for i in list.indices where list[i].contains(day) { list[i].backOn.insert(.init(classID: classID, day: day)) }
    }

    /// The ones not over yet.
    public func coming(now: Date, calendar: Calendar) -> [ClassBreak] {
        let today = CalendarDay(now, calendar: calendar)
        return list.filter { $0.last >= today }
    }
}
