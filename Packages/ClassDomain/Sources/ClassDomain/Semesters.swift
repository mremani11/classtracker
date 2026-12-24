import Foundation

/// The stretch of classes that gets one yearbook.
public struct Semester: Codable, Sendable, Hashable, Identifiable {
    /// The Monday of its first week, "2026-09-07" (`WeekPages.weekID`).
    public var id: String
    public var start: Date
    /// Exclusive: midnight after the last day.
    public var end: Date
    /// From here on it's over and every class has its result.
    public var readyAt: Date

    public init(id: String, start: Date, end: Date, readyAt: Date) {
        self.id = id
        self.start = start
        self.end = end
        self.readyAt = readyAt
    }

    public func isOver(at now: Date) -> Bool { readyAt <= now }

    /// `[start, end)`.
    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }

    public func contains(_ date: Date) -> Bool { start <= date && date < end }
}

/// Finds the semesters, in this order:
///
/// 1. **The Crew's seasons**: dates everyone agreed on.
/// 2. **The terms in my timetable.** Classes whose terms overlap are one semester, and so are two blocks less
///    than `blockGap` apart, as long as the whole is no longer than `longest`.
/// 3. **Classes with no such dates**: weeks with classes, until there has been no class for
///    `WeekPages.breakWeeks` weeks. That is also when it counts as over.
///
/// With dates it's over a day after the last one: a class nobody answered for is missed only then.
public enum Semesters {
    static let day: TimeInterval = 86_400
    public static let blockGap: TimeInterval = 14 * day
    public static let longest: TimeInterval = 26 * 7 * day

    /// - Parameters:
    ///   - seasons: the Crew's, the one in force last first. One that overlaps an earlier one in the list is an
    ///     older version of it and is left out.
    ///   - terms: first day to midnight after the last day of each class in the timetable, in any order.
    ///   - sessions: whose classes say when there was school, for the third way.
    public static func find(seasons: [Season], terms: [DateInterval], sessions: [SessionSummary],
                            calendar: Calendar, at now: Date) -> [Semester] {
        var found: [Semester] = []
        func add(_ start: Date, _ end: Date, readyAt: Date) {
            guard start < end, !found.contains(where: { $0.start < end && start < $0.end }) else { return }
            let monday = Scoring.weekInterval(containing: start, calendar: calendar).start
            found.append(Semester(id: WeekPages.weekID(monday, calendar: calendar), start: start, end: end, readyAt: readyAt))
        }
        for season in seasons where season.isValid {
            add(season.start, season.end, readyAt: season.end.addingTimeInterval(Attendance.unverifiedDeadline))
        }
        for block in merged(terms) {
            add(block.start, block.end, readyAt: block.end.addingTimeInterval(Attendance.unverifiedDeadline))
        }
        // A few days before or after a semester with dates belong to nobody: they don't make one of their own.
        let dated = found
        let loose = sessions.filter { s in
            s.scoringState(at: now).isCounted && !dated.contains {
                $0.start.addingTimeInterval(-blockGap) <= s.scheduledStart && s.scheduledStart < $0.end.addingTimeInterval(blockGap)
            }
        }
        for run in weeksInARow(loose, calendar: calendar) {
            let pause = calendar.date(byAdding: .day, value: 7 * WeekPages.breakWeeks, to: run.end) ?? run.end
            add(run.start, run.end, readyAt: pause)
        }
        return found.sorted { $0.start < $1.start }
    }

    static func merged(_ terms: [DateInterval]) -> [DateInterval] {
        var out: [DateInterval] = []
        for term in terms.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) where term.duration > 0 {
            guard let last = out.last else {
                out.append(term)
                continue
            }
            let whole = DateInterval(start: last.start, end: max(last.end, term.end))
            let overlaps = term.start < last.end
            let isNextBlock = term.start.timeIntervalSince(last.end) < blockGap && whole.duration <= longest
            if overlaps || isNextBlock { out[out.count - 1] = whole } else { out.append(term) }
        }
        return out
    }

    /// Whole weeks with classes, each stretch until the next break.
    private static func weeksInARow(_ sessions: [SessionSummary], calendar: Calendar) -> [DateInterval] {
        let weeks = Set(sessions.map { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) })
            .sorted { $0.start < $1.start }
        var out: [DateInterval] = []
        for week in weeks {
            if let last = out.last {
                let days = calendar.dateComponents([.day], from: last.end, to: week.start).day ?? 0
                if Int((Double(days) / 7).rounded()) < WeekPages.breakWeeks {
                    out[out.count - 1] = DateInterval(start: last.start, end: week.end)
                    continue
                }
            }
            out.append(week)
        }
        return out
    }
}
