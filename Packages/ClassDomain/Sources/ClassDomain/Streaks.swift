import Foundation

public struct Streak: Codable, Sendable, Hashable {
    /// The run that is still alive (ends at the latest counted item).
    public var current: Int
    /// The longest run ever.
    public var best: Int

    public init(current: Int = 0, best: Int = 0) {
        self.current = current
        self.best = best
    }
}

/// Per-class session streaks and the overall day streak.
///
/// Only counted sessions take part: cancelled, test and pending (unresolved Unverified within
/// 24 h) sessions are skipped and neither extend nor break a streak. Because everything is
/// recomputed from summaries, a pending session that later turns Missed breaks the streak
/// retroactively.
public enum Streaks {
    /// Consecutive attended sessions of one class for one member.
    public static func classStreak(
        for memberID: String,
        classID: String,
        sessions: [SessionSummary],
        at now: Date
    ) -> Streak {
        run(counted(for: memberID, sessions: sessions, at: now)
            .filter { $0.session.classID == classID }
            .map(\.attended))
    }

    /// Streaks for every class the member has counted sessions in, keyed by class id.
    public static func classStreaks(
        for memberID: String,
        sessions: [SessionSummary],
        at now: Date
    ) -> [String: Streak] {
        let items = counted(for: memberID, sessions: sessions, at: now)
        return Dictionary(grouping: items, by: { $0.session.classID })
            .mapValues { run($0.map(\.attended)) }
    }

    /// Consecutive days (in `calendar`) with at least one counted session where every counted
    /// session was attended. Days without counted sessions are skipped.
    public static func dayStreak(
        for memberID: String,
        sessions: [SessionSummary],
        calendar: Calendar,
        at now: Date
    ) -> Streak {
        let items = counted(for: memberID, sessions: sessions, at: now)
        let byDay = Dictionary(grouping: items, by: { calendar.startOfDay(for: $0.session.scheduledStart) })
        let days = byDay.keys.sorted().map { day in byDay[day]!.allSatisfy(\.attended) }
        return run(days)
    }

    // MARK: - Helpers

    struct Item {
        var session: SessionSummary
        var attended: Bool
    }

    /// Counted sessions of one member, oldest first.
    static func counted(for memberID: String, sessions: [SessionSummary], at now: Date) -> [Item] {
        sessions
            .filter { $0.memberID == memberID }
            .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
            .compactMap { s in
                let state = s.scoringState(at: now)
                return state.isCounted ? Item(session: s, attended: state.isAttended) : nil
            }
    }

    static func run(_ outcomes: [Bool]) -> Streak {
        var streak = Streak()
        for attended in outcomes {
            streak.current = attended ? streak.current + 1 : 0
            streak.best = max(streak.best, streak.current)
        }
        return streak
    }
}
