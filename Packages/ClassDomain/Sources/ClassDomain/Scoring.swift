import Foundation

/// One member's score over a period.
public struct ScoreLine: Codable, Sendable, Hashable {
    public var memberID: String
    /// Counted sessions attended (numerator).
    public var attendedCount: Int
    /// Counted sessions (denominator): not cancelled, not test, not pending.
    public var countedCount: Int
    /// Unverified sessions still inside their 24 h window (shown, not scored).
    public var pendingCount: Int
    /// Minutes present across all counted sessions. Only location measures them, so they rank nobody (they
    /// broke ties until `ScoringRules.oldRulesEnd`).
    public var minutesPresent: Int

    public init(memberID: String, attendedCount: Int = 0, countedCount: Int = 0,
                pendingCount: Int = 0, minutesPresent: Int = 0) {
        self.memberID = memberID
        self.attendedCount = attendedCount
        self.countedCount = countedCount
        self.pendingCount = pendingCount
        self.minutesPresent = minutesPresent
    }

    /// Attendance in percent (0–100), or nil when nothing counted yet.
    public var attendancePercent: Double? {
        countedCount == 0 ? nil : Double(attendedCount) / Double(countedCount) * 100
    }

    public var hours: Double { Double(minutesPresent) / 60 }
}

public struct LeaderboardEntry: Codable, Sendable, Hashable {
    /// Gap to the person directly above (the nearest entry with a better rank).
    public struct Gap: Codable, Sendable, Hashable {
        /// Attendance points behind (≥ 0). Members with nothing counted are treated as 0 %.
        public var percentPoints: Double
        /// Old rules only: minutes behind, given when tied on attendance % (hours decided the order).
        public var minutes: Int?

        public init(percentPoints: Double, minutes: Int? = nil) {
            self.percentPoints = percentPoints
            self.minutes = minutes
        }

        public var hours: Double? { minutes.map { Double($0) / 60 } }
    }

    /// Competition ranking: the same % shares a rank (1, 1, 3). Someone who sits out (`sitsOut`) comes
    /// after everyone else; show no number for them.
    public var rank: Int
    public var score: ScoreLine
    /// nil for rank 1.
    public var gapToAbove: Gap?

    public init(rank: Int, score: ScoreLine, gapToAbove: Gap? = nil) {
        self.rank = rank
        self.score = score
        self.gapToAbove = gapToAbove
    }

    public var memberID: String { score.memberID }

    /// Nothing counted: they sit this one out. Not last, just not in it.
    public var sitsOut: Bool { score.countedCount == 0 }
}

/// Which rules a period is scored by. Recaps are worked out again on every open, so a finished period keeps
/// the rules it was played by: its winner and its bet never change afterwards.
public enum ScoringRules: Sendable, Hashable {
    /// Up to and including the week of 21 December 2026: hours break ties, somebody without a class can be on
    /// the hook, and so can everyone after a perfect week.
    case hoursBreakTies
    /// The owner's rules of 28 December 2026: the same % is the same rank, no classes means sitting out, and
    /// a perfect week for everyone in the bet puts nobody on the hook.
    case fair

    /// The latest moment, anywhere on Earth, at which that last week ended (Monday 28 December, 00:00 in UTC-12).
    /// The week after it ends six days later at the earliest, so every time zone agrees.
    static let oldRulesEnd = Date(timeIntervalSince1970: 1_798_459_200)

    /// By the end of the period: what was over by then stays as it was, what still ran is scored fairly.
    public static func rules(for period: DateInterval) -> ScoringRules {
        period.end <= oldRulesEnd ? .hoursBreakTies : .fair
    }
}

/// Scores and leaderboards for the three scoring periods: the Mon–Sun week, the calendar
/// month, and a user-set season. All three use the same score and ranking (attendance % alone;
/// `ScoringRules` for periods from before); only the period differs.
public enum Scoring {
    /// The Mon 00:00 – next Mon 00:00 local week containing `date`, in `calendar`'s time zone.
    /// Ignores `calendar.firstWeekday`: rounds always start on Monday. DST weeks are 167 or
    /// 169 hours long.
    public static func weekInterval(containing date: Date, calendar: Calendar) -> DateInterval {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day) // 1 = Sunday … 7 = Saturday
        let daysBack = (weekday + 5) % 7                     // Monday → 0, Sunday → 6
        let start = calendar.date(byAdding: .day, value: -daysBack, to: day) ?? day
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        return DateInterval(start: start, end: end)
    }

    /// The calendar month containing `date` (1st 00:00 – next 1st 00:00), in `calendar`'s time zone.
    public static func monthInterval(containing date: Date, calendar: Calendar) -> DateInterval {
        let parts = calendar.dateComponents([.year, .month], from: date)
        let start = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: 1))
            ?? calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start.addingTimeInterval(31 * 86_400)
        return DateInterval(start: start, end: end)
    }

    /// Score for one member over `[interval.start, interval.end)`, by scheduled start.
    public static func score(
        for memberID: String,
        sessions: [SessionSummary],
        in interval: DateInterval,
        at now: Date
    ) -> ScoreLine {
        var line = ScoreLine(memberID: memberID)
        for s in sessions where s.memberID == memberID
            && interval.start <= s.scheduledStart && s.scheduledStart < interval.end {
            switch s.scoringState(at: now) {
            case .cancelled, .test: continue
            case .pending: line.pendingCount += 1
            case .counted(let attended):
                line.countedCount += 1
                line.minutesPresent += max(0, s.minutesPresent)
                if attended { line.attendedCount += 1 }
            }
        }
        return line
    }

    /// Ranked leaderboard over any period, by attendance %. Members with nothing counted come after
    /// everyone with a percentage.
    public static func leaderboard(
        memberIDs: [String],
        sessions: [SessionSummary],
        in interval: DateInterval,
        at now: Date
    ) -> [LeaderboardEntry] {
        let lines = memberIDs.map { score(for: $0, sessions: sessions, in: interval, at: now) }
        return rank(lines, rules: .rules(for: interval))
    }

    /// The weekly round containing `date`.
    public static func weeklyLeaderboard(
        memberIDs: [String],
        sessions: [SessionSummary],
        weekContaining date: Date,
        calendar: Calendar,
        at now: Date
    ) -> [LeaderboardEntry] {
        leaderboard(memberIDs: memberIDs, sessions: sessions,
                    in: weekInterval(containing: date, calendar: calendar), at: now)
    }

    /// The monthly round containing `date` (calendar month in `calendar`'s time zone).
    public static func monthlyLeaderboard(
        memberIDs: [String],
        sessions: [SessionSummary],
        monthContaining date: Date,
        calendar: Calendar,
        at now: Date
    ) -> [LeaderboardEntry] {
        leaderboard(memberIDs: memberIDs, sessions: sessions,
                    in: monthInterval(containing: date, calendar: calendar), at: now)
    }

    /// The season's standings: only sessions scheduled to start inside `[season.start, season.end)`.
    public static func seasonLeaderboard(
        memberIDs: [String],
        sessions: [SessionSummary],
        season: Season,
        at now: Date
    ) -> [LeaderboardEntry] {
        leaderboard(memberIDs: memberIDs, sessions: sessions, in: season.interval, at: now)
    }

    /// Who holds the title (week, month or season winner): everyone at rank 1 who has at
    /// least one counted session.
    public static func titleHolders(_ entries: [LeaderboardEntry]) -> [String] {
        entries.filter { $0.rank == 1 && $0.score.countedCount > 0 }.map(\.memberID)
    }

    /// Orders and ranks score lines. Exposed for callers that build lines themselves.
    ///
    /// - Parameter notAllIn: whose results aren't all in (`ResultsIn`). They come after everyone whose are: a
    ///   class nobody has heard about must not put anyone on top.
    public static func rank(_ lines: [ScoreLine], rules: ScoringRules = .fair, notAllIn: Set<String> = []) -> [LeaderboardEntry] {
        func compare(_ a: ScoreLine, _ b: ScoreLine) -> Int {
            if a.countedCount > 0, b.countedCount > 0, notAllIn.contains(a.memberID) != notAllIn.contains(b.memberID) {
                return notAllIn.contains(a.memberID) ? 1 : -1
            }
            return Self.compare(a, b, rules: rules)
        }
        let sorted = lines.sorted { a, b in
            let c = compare(a, b)
            return c != 0 ? c < 0 : a.memberID < b.memberID
        }
        var entries: [LeaderboardEntry] = []
        var groupStart = 0 // index of the first entry of the current rank group
        for (i, line) in sorted.enumerated() {
            if i > 0 && compare(sorted[i - 1], line) != 0 { groupStart = i }
            let gap: LeaderboardEntry.Gap? = groupStart == 0 ? nil : {
                let above = sorted[groupStart - 1]
                let points = (above.attendancePercent ?? 0) - (line.attendancePercent ?? 0)
                let decidedByHours = rules == .hoursBreakTies && samePercent(above, line)
                return .init(percentPoints: points,
                             minutes: decidedByHours ? above.minutesPresent - line.minutesPresent : nil)
            }()
            entries.append(LeaderboardEntry(rank: groupStart + 1, score: line, gapToAbove: gap))
        }
        return entries
    }

    /// Exact (integer) comparison: negative when `a` ranks above `b`, 0 when tied.
    static func compare(_ a: ScoreLine, _ b: ScoreLine, rules: ScoringRules = .fair) -> Int {
        switch (a.countedCount > 0, b.countedCount > 0) {
        case (true, false): return -1
        case (false, true): return 1
        case (true, true):
            let lhs = a.attendedCount * b.countedCount, rhs = b.attendedCount * a.countedCount
            if lhs != rhs { return lhs > rhs ? -1 : 1 }
        case (false, false): break
        }
        if rules == .hoursBreakTies, a.minutesPresent != b.minutesPresent { return a.minutesPresent > b.minutesPresent ? -1 : 1 }
        return 0
    }

    static func samePercent(_ a: ScoreLine, _ b: ScoreLine) -> Bool {
        switch (a.countedCount > 0, b.countedCount > 0) {
        case (true, true): return a.attendedCount * b.countedCount == b.attendedCount * a.countedCount
        case (false, false): return true
        default: return false
        }
    }
}
