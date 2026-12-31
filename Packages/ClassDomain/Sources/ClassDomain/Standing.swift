import Foundation

/// Where one person stands next to another, in classes: "1 behind Jo", "2 ahead".
public enum ClassGap: Sendable, Hashable {
    case behind(Int)
    case ahead(Int)
    /// The same attendance %.
    case level
}

/// My place in a Crew this week, for the race in words.
public struct CrewStanding: Sendable, Hashable {
    public var rank: Int
    /// The person right above me; when I'm on top, the one right below. Nil: nobody else in the Crew.
    public var neighbor: ScoreLine?
    public var mine: ScoreLine
    /// From my side. Nil: nobody else, or nobody has a class counted yet.
    public var gap: ClassGap?

    public init(rank: Int, neighbor: ScoreLine?, mine: ScoreLine, gap: ClassGap?) {
        self.rank = rank
        self.neighbor = neighbor
        self.mine = mine
        self.gap = gap
    }
}

/// Reading a board for the screens. Nothing here changes how scoring works (`Scoring`).
public enum Standings {
    /// Above this many, "classes to draw level" stops meaning anything (9 behind with 2 classes left):
    /// the gap is then how many more classes were missed.
    static let longestCatchUp = 5

    /// How far `a` is from `b`, seen from `a`.
    public static func gap(_ a: ScoreLine, _ b: ScoreLine) -> ClassGap? {
        guard a.countedCount > 0 || b.countedCount > 0 else { return nil }
        if Scoring.samePercent(a, b) { return .level }
        return Scoring.compare(a, b) > 0 ? .behind(distance(a, b)) : .ahead(distance(b, a))
    }

    /// Classes the lower one is behind: what `Motivation.classesBehind` says, or how many more classes
    /// they missed when no realistic number would catch up (the other one hasn't missed any).
    private static func distance(_ lower: ScoreLine, _ upper: ScoreLine) -> Int {
        let moreMissed = max(1, (lower.countedCount - lower.attendedCount) - (upper.countedCount - upper.attendedCount))
        guard let n = Motivation.classesBehind(lower, upper), n > 0, n <= longestCatchUp else { return moreMissed }
        return n
    }

    /// How long a week's board made from these sessions at `now` stays right without anything new coming
    /// in: until an unsure class turns into a miss, or the week is over.
    public static func goodUntil(_ sessions: [SessionSummary], at now: Date, calendar: Calendar) -> Date {
        let weekEnd = Scoring.weekInterval(containing: now, calendar: calendar).end
        return sessions.reduce(weekEnd) {
            if $1.isUnreported, now < $1.scheduledStart { return min($0, $1.scheduledStart) }   // then it's pending
            return $1.isPending(at: now) ? min($0, $1.unverifiedDeadline) : $0
        }
    }

    /// Nil when `memberID` isn't on the board.
    public static func standing(of memberID: String, in board: [LeaderboardEntry]) -> CrewStanding? {
        guard let i = board.firstIndex(where: { $0.memberID == memberID }) else { return nil }
        let mine = board[i]
        // Someone tied with me may be drawn above or below me: next to me either way.
        let neighbor = Motivation.entryAbove(memberID, in: board)
            ?? board.first { $0.memberID != memberID && $0.rank == mine.rank }
            ?? (i + 1 < board.count ? board[i + 1] : nil)
        return CrewStanding(rank: mine.rank, neighbor: neighbor?.score, mine: mine.score,
                            gap: neighbor.flatMap { gap(mine.score, $0.score) })
    }

    /// Weeks in a row, up to now, in which `memberID` went to at least half their classes. A week with
    /// no class counted (a break) is skipped; the running week adds one but never ends the streak.
    public static func weekStreak(for memberID: String, sessions: [SessionSummary], calendar: Calendar,
                                  at now: Date) -> Int {
        let mine = sessions.filter { $0.memberID == memberID }
        let current = Scoring.weekInterval(containing: now, calendar: calendar).start
        let byWeek = Dictionary(grouping: mine) { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar).start }
        var streak = 0
        for (start, list) in byWeek.sorted(by: { $0.key > $1.key }) where start <= current {
            let line = Scoring.score(for: memberID, sessions: list,
                                     in: Scoring.weekInterval(containing: start, calendar: calendar), at: now)
            guard line.countedCount > 0 else { continue }
            if line.attendedCount * 2 >= line.countedCount {
                streak += 1
            } else if start != current {
                break
            }
        }
        return streak
    }

    /// Finished weeks `memberID` won (ties share the win), over the history in `sessions`.
    public static func weeksWon(by memberID: String, memberIDs: [String], sessions: [SessionSummary],
                                calendar: Calendar, at now: Date) -> Int {
        let byWeek = Dictionary(grouping: sessions) { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) }
        return byWeek.filter { week, list in
            week.end <= now && Scoring.titleHolders(
                Scoring.leaderboard(memberIDs: memberIDs, sessions: list, in: week, at: now)).contains(memberID)
        }.count
    }
}

/// The cancelled-class card on Home: "Was PHYS cancelled?".
public struct CancellationAsk: Sendable, Hashable, Identifiable {
    public var cancellation: Cancellation
    /// Nobody has doubted it yet: "No" starts the vote (a challenge counts as a vote).
    public var startsVote: Bool
    /// How many have voted so far, and how many can. Never which way.
    public var voted: Int
    public var eligible: Int
    public var iVoted: Bool

    public var id: String { cancellation.id }

    /// How things stand for `memberID`: nil for the poster, a stranger, and once it's decided.
    public init?(_ c: Cancellation, for memberID: String, memberIDs: [String], at now: Date) {
        guard memberIDs.contains(memberID), c.posterID != memberID else { return nil }
        cancellation = c
        switch Cancellations.status(of: c, memberIDs: memberIDs, at: now) {
        case .stands, .overturned:
            return nil
        case .challengeable:
            startsVote = true
            voted = 0
            eligible = memberIDs.count - 1
            iVoted = false
        case .voting(let tally):
            startsVote = false
            voted = tally.keep + tally.overturn
            eligible = tally.eligible
            iVoted = c.challenge?.votes.contains { $0.memberID == memberID } ?? false
        }
    }

    /// The ones still waiting for my answer, oldest first.
    public static func waiting(for memberID: String, in cancellations: [Cancellation], memberIDs: [String],
                               at now: Date) -> [CancellationAsk] {
        cancellations.compactMap { CancellationAsk($0, for: memberID, memberIDs: memberIDs, at: now) }
            .filter { !$0.iVoted }
            .sorted { ($0.cancellation.postedAt, $0.id) < ($1.cancellation.postedAt, $1.id) }
    }
}
