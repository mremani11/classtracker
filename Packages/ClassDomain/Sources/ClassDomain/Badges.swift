import Foundation

public enum BadgeKind: String, Codable, Sendable, Hashable, CaseIterable {
    /// 10 consecutive attended sessions of one class.
    case tenStreak
    /// Every counted session of one class in a finished Mon–Sun week attended (≥ 1 session).
    case perfectWeek
    /// Every counted session of one class in a finished term attended (≥ 1 session).
    case fullTerm
}

/// An earned, earnest, per-class badge.
public struct Badge: Codable, Sendable, Hashable, Identifiable {
    public var kind: BadgeKind
    public var classID: String
    public var classLabel: String
    /// When it was earned: end of the 10th session, end of the week, or end of the term.
    public var earnedAt: Date
    /// Start of what earned it: first session of the run, the week start, or the term start.
    public var periodStart: Date
    /// The term, for `fullTerm`.
    public var termID: String?

    public init(kind: BadgeKind, classID: String, classLabel: String, earnedAt: Date,
                periodStart: Date, termID: String? = nil) {
        self.kind = kind
        self.classID = classID
        self.classLabel = classLabel
        self.earnedAt = earnedAt
        self.periodStart = periodStart
        self.termID = termID
    }

    public var id: String {
        "\(kind.rawValue)|\(classID)|\(termID ?? "")|\(Int(periodStart.timeIntervalSince1970))"
    }
}

/// Pure badge rules. Badges are recomputed from summaries every time, so they can change if a
/// pending session later turns Missed (perfect week and full term wait for pending sessions
/// in their period to settle; ten-streak does not, like streaks).
public enum Badges {
    public static let streakLength = 10

    /// Every badge `memberID` has earned by `now`, oldest first.
    public static func earned(
        by memberID: String,
        sessions: [SessionSummary],
        terms: [TermRange],
        calendar: Calendar,
        at now: Date
    ) -> [Badge] {
        let mine = sessions
            .filter { $0.memberID == memberID }
            .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
        let byClass = Dictionary(grouping: mine, by: \.classID)

        var badges: [Badge] = []
        for (classID, classSessions) in byClass {
            badges += tenStreaks(classID: classID, sessions: classSessions, at: now)
            badges += perfectWeeks(classID: classID, sessions: classSessions, calendar: calendar, at: now)
            badges += fullTerms(classID: classID, sessions: classSessions, terms: terms, at: now)
        }
        return badges.sorted { ($0.earnedAt, $0.kind.rawValue, $0.classID) < ($1.earnedAt, $1.kind.rawValue, $1.classID) }
    }

    /// One badge per run that reaches 10 attended sessions (a run of 25 earns one, not two).
    static func tenStreaks(classID: String, sessions: [SessionSummary], at now: Date) -> [Badge] {
        var badges: [Badge] = []
        var runStart: SessionSummary?
        var length = 0
        for s in sessions {
            let state = s.scoringState(at: now)
            guard state.isCounted else { continue }
            if state.isAttended {
                if length == 0 { runStart = s }
                length += 1
                if length == streakLength, let first = runStart {
                    badges.append(Badge(kind: .tenStreak, classID: classID, classLabel: s.classLabel,
                                        earnedAt: s.scheduledEnd, periodStart: first.scheduledStart))
                }
            } else {
                length = 0
                runStart = nil
            }
        }
        return badges
    }

    static func perfectWeeks(classID: String, sessions: [SessionSummary], calendar: Calendar, at now: Date) -> [Badge] {
        let byWeek = Dictionary(grouping: sessions) {
            Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar)
        }
        return byWeek.compactMap { week, weekSessions in
            guard week.end <= now,
                  let label = settledPerfect(weekSessions, at: now) else { return nil }
            return Badge(kind: .perfectWeek, classID: classID, classLabel: label,
                         earnedAt: week.end, periodStart: week.start)
        }
    }

    static func fullTerms(classID: String, sessions: [SessionSummary], terms: [TermRange], at now: Date) -> [Badge] {
        terms.compactMap { term in
            guard term.classID == nil || term.classID == classID, term.end <= now else { return nil }
            let inTerm = sessions.filter { term.contains($0.scheduledStart) }
            guard let label = settledPerfect(inTerm, at: now) else { return nil }
            return Badge(kind: .fullTerm, classID: classID, classLabel: label,
                         earnedAt: term.end, periodStart: term.start, termID: term.id)
        }
    }

    /// The class label if: no session is pending, at least one is counted, and every counted
    /// one was attended. Otherwise nil.
    static func settledPerfect(_ sessions: [SessionSummary], at now: Date) -> String? {
        var counted = 0
        for s in sessions {
            switch s.scoringState(at: now) {
            case .pending: return nil
            case .counted(let attended):
                guard attended else { return nil }
                counted += 1
            case .cancelled, .test: continue
            }
        }
        return counted > 0 ? sessions.last(where: { $0.scoringState(at: now).isCounted })?.classLabel : nil
    }
}
