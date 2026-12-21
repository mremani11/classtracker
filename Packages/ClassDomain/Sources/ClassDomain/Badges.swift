import Foundation

public enum BadgeKind: String, Codable, Sendable, Hashable, CaseIterable {
    /// 10 consecutive attended sessions of one class.
    case tenStreak
    /// Every counted session of one class in a finished Mon–Sun week attended (≥ 1 session).
    case perfectWeek
    /// Every counted session of one class in a finished term attended (≥ 1 session).
    case fullTerm
    /// Crew-wide: a finished week with every counted class attended (at least
    /// `comebackMinimumSessions`), right after a week under 50 %.
    case comeback
    /// Crew-wide: the biggest jump in weekly attendance in the Crew, at least
    /// `gettingBetterMinimumPoints` points up on the week before (ties share it).
    case gettingBetter
    /// Crew-wide: every early class (starting before 9:00) of a finished calendar month attended,
    /// at least `warriorMinimumSessions` of them.
    case eightAMWarrior
    /// Teasing, crew-wide: missed at least `sleepInMinimumMisses` early classes in one finished week.
    case sleepInSpecialist

    /// Light teasing badges ("Sleep-in Specialist"): shown in the Crew like the others, styled as
    /// a joke, never announced as a miss.
    public var isTeasing: Bool { self == .sleepInSpecialist }

    /// Per-class badges carry a class; the others are about the whole week or month.
    public var isPerClass: Bool {
        switch self {
        case .tenStreak, .perfectWeek, .fullTerm: return true
        case .comeback, .gettingBetter, .eightAMWarrior, .sleepInSpecialist: return false
        }
    }
}

/// An earned badge. Per-class badges carry the class; week- and month-wide ones (comeback,
/// getting better, 8 a.m. warrior, sleep-in specialist) have an empty `classID` and `classLabel`.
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
/// pending session later turns Missed (week, month and term badges wait for pending sessions
/// in their period to settle; ten-streak does not, like streaks).
///
/// Badges are meant to be rare: each needs a whole finished week, month or term, or a run of ten.
public enum Badges {
    public static let streakLength = 10
    /// Comeback: the comeback week needs at least this many counted classes, all attended.
    public static let comebackMinimumSessions = 2
    /// Comeback: the week before must be under this attendance %.
    public static let comebackPreviousBelowPercent = 50.0
    /// Getting Better: at least this many percentage points up on the previous week.
    public static let gettingBetterMinimumPoints = 25.0
    /// Early class: starts before this local hour (so 8:00, 8:30, 7:45 … count; 9:00 does not).
    public static let earlyClassBeforeHour = 9
    /// 8 a.m. Warrior: at least this many early classes in the month, all attended.
    public static let warriorMinimumSessions = 6
    /// Sleep-in Specialist: at least this many early classes missed in one week.
    public static let sleepInMinimumMisses = 3

    /// Every badge `memberID` has earned by `now`, oldest first.
    ///
    /// - Parameter crew: every member's id, for Getting Better (the biggest improver in the Crew).
    ///   Pass `sessions` for the whole Crew then. Empty: no Getting Better badges.
    public static func earned(
        by memberID: String,
        sessions: [SessionSummary],
        terms: [TermRange],
        calendar: Calendar,
        at now: Date,
        crew: [String] = []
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
        badges += comebacks(mine, calendar: calendar, at: now)
        badges += earlyClassBadges(mine, calendar: calendar, at: now)
        if crew.contains(memberID) {
            badges += gettingBetter(memberID, crew: crew, sessions: sessions, calendar: calendar, at: now)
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

    // MARK: - Week- and month-wide badges

    /// True for a class starting before `earlyClassBeforeHour` local time.
    public static func isEarlyClass(_ s: SessionSummary, calendar: Calendar) -> Bool {
        calendar.component(.hour, from: s.scheduledStart) < earlyClassBeforeHour
    }

    /// A member's score per finished week, only for weeks with no pending session (settled).
    static func settledWeeks(_ mine: [SessionSummary], memberID: String, calendar: Calendar,
                             at now: Date) -> [(week: DateInterval, score: ScoreLine)] {
        let weeks = Set(mine.map { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) })
        return weeks.filter { $0.end <= now }.sorted { $0.start < $1.start }.compactMap { week in
            let line = Scoring.score(for: memberID, sessions: mine, in: week, at: now)
            return line.pendingCount == 0 ? (week, line) : nil
        }
    }

    static func comebacks(_ mine: [SessionSummary], calendar: Calendar, at now: Date) -> [Badge] {
        guard let memberID = mine.first?.memberID else { return [] }
        let byStart = Dictionary(settledWeeks(mine, memberID: memberID, calendar: calendar, at: now)
            .map { ($0.week.start, $0) }, uniquingKeysWith: { a, _ in a })
        return byStart.values.compactMap { week, line in
            guard line.countedCount >= comebackMinimumSessions, line.attendedCount == line.countedCount,
                  let previousStart = calendar.date(byAdding: .day, value: -7, to: week.start),
                  let previous = byStart[Scoring.weekInterval(containing: previousStart, calendar: calendar).start],
                  let percent = previous.score.attendancePercent, percent < comebackPreviousBelowPercent
            else { return nil }
            return Badge(kind: .comeback, classID: "", classLabel: "", earnedAt: week.end, periodStart: week.start)
        }
    }

    static func earlyClassBadges(_ mine: [SessionSummary], calendar: Calendar, at now: Date) -> [Badge] {
        let early = mine.filter { isEarlyClass($0, calendar: calendar) }
        var badges: [Badge] = []
        // 8 a.m. Warrior: a finished month with every early class attended.
        let byMonth = Dictionary(grouping: early) { Scoring.monthInterval(containing: $0.scheduledStart, calendar: calendar) }
        for (month, sessions) in byMonth where month.end <= now {
            var counted = 0, attended = 0, pending = false
            for s in sessions {
                switch s.scoringState(at: now) {
                case .pending: pending = true
                case .counted(let a): counted += 1; if a { attended += 1 }
                case .cancelled, .test: continue
                }
            }
            if !pending, counted >= warriorMinimumSessions, attended == counted {
                badges.append(Badge(kind: .eightAMWarrior, classID: "", classLabel: "",
                                    earnedAt: month.end, periodStart: month.start))
            }
        }
        // Sleep-in Specialist: a finished week with enough early classes missed.
        let byWeek = Dictionary(grouping: early) { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) }
        for (week, sessions) in byWeek where week.end <= now {
            let missed = sessions.filter { $0.scoringState(at: now) == .counted(attended: false) }.count
            if missed >= sleepInMinimumMisses {
                badges.append(Badge(kind: .sleepInSpecialist, classID: "", classLabel: "",
                                    earnedAt: week.end, periodStart: week.start))
            }
        }
        return badges
    }

    /// Getting Better: per finished week, the Crew's biggest gain on the week before (both weeks
    /// counted and settled), if at least `gettingBetterMinimumPoints`.
    static func gettingBetter(_ memberID: String, crew: [String], sessions: [SessionSummary],
                              calendar: Calendar, at now: Date) -> [Badge] {
        let mine = sessions.filter { $0.memberID == memberID }
        let weeks = Set(mine.map { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) })
            .filter { $0.end <= now }
        var badges: [Badge] = []
        for week in weeks {
            let gains = improvements(crew: crew, sessions: sessions, period: week,
                                     previous: previousWeek(week, calendar: calendar), at: now)
            guard let best = gains.first, best.points >= gettingBetterMinimumPoints,
                  gains.contains(where: { $0.memberID == memberID && $0.points == best.points }) else { continue }
            badges.append(Badge(kind: .gettingBetter, classID: "", classLabel: "", earnedAt: week.end,
                                periodStart: week.start))
        }
        return badges
    }

    /// The Mon–Sun week before `week`.
    public static func previousWeek(_ week: DateInterval, calendar: Calendar) -> DateInterval {
        Scoring.weekInterval(containing: week.start.addingTimeInterval(-3600), calendar: calendar)
    }

    /// Attendance gains from `previous` to `period`, biggest first (ties by member id). Only
    /// members counted and settled (nothing pending) in both periods, with a gain above 0.
    public static func improvements(crew: [String], sessions: [SessionSummary], period: DateInterval,
                                    previous: DateInterval, at now: Date) -> [Improvement] {
        crew.compactMap { id -> Improvement? in
            let before = Scoring.score(for: id, sessions: sessions, in: previous, at: now)
            let after = Scoring.score(for: id, sessions: sessions, in: period, at: now)
            guard before.pendingCount == 0, after.pendingCount == 0,
                  let from = before.attendancePercent, let to = after.attendancePercent, to > from else { return nil }
            return Improvement(memberID: id, fromPercent: from, toPercent: to)
        }
        .sorted { ($0.points, $1.memberID) > ($1.points, $0.memberID) }
    }
}

/// One member's attendance gain between two periods.
public struct Improvement: Codable, Sendable, Hashable {
    public var memberID: String
    public var fromPercent: Double
    public var toPercent: Double

    public init(memberID: String, fromPercent: Double, toPercent: Double) {
        self.memberID = memberID
        self.fromPercent = fromPercent
        self.toPercent = toPercent
    }

    /// Percentage points gained.
    public var points: Double { toPercent - fromPercent }
}
