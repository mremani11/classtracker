import Foundation

public enum BadgeKind: String, Codable, Sendable, Hashable, CaseIterable {
    /// 10 consecutive attended sessions of one class, and again for each further full 10.
    case tenStreak
    /// A finished Mon–Sun week with every counted class attended, all courses together (≥ 1 class).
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
    /// A finished Mon–Sun week with every early class (starting before 9:00) attended, at least
    /// `earlyBirdMinimumSessions` of them. (8 a.m. Warrior is the same over a whole month.)
    case earlyBird
    /// A finished calendar month with every counted class attended, at least
    /// `fullMonthMinimumSessions` of them (all courses together).
    case fullMonth
    /// `photoStreakLength` counted classes in a row, each attended with an in-class photo, and again
    /// for each further full `photoStreakLength`.
    case photoStreak
    /// Crew-scoped: a finished day on which at least `fullHouseMinimumMembers` Crew members had a
    /// class and every one of them attended all of theirs. Each of them earns it for that day.
    case fullHouse

    /// Light teasing badges ("Sleep-in Specialist"): shown in the Crew like the others, styled as
    /// a joke, never announced as a miss.
    public var isTeasing: Bool { self == .sleepInSpecialist }

    /// Per-class badges carry a class; the others are about the whole week or month.
    public var isPerClass: Bool {
        switch self {
        case .tenStreak, .fullTerm: return true
        case .perfectWeek, .comeback, .gettingBetter, .eightAMWarrior, .sleepInSpecialist,
             .earlyBird, .fullMonth, .photoStreak, .fullHouse: return false
        }
    }
}

/// An earned badge. Per-class badges carry the class; the others (perfect week, comeback, getting better,
/// 8 a.m. warrior, sleep-in specialist, early bird, full month, photo streak, full house) have an
/// empty `classID` and `classLabel`.
public struct Badge: Codable, Sendable, Hashable, Identifiable {
    public var kind: BadgeKind
    public var classID: String
    public var classLabel: String
    /// When it was earned: end of the 10th (20th, 30th …) session, end of the week, day, month or term.
    public var earnedAt: Date
    /// Start of what earned it: first session of the run, the week, day, month or term start.
    public var periodStart: Date
    /// The term, for `fullTerm`.
    public var termID: String?
    /// Which full ten of the same run: 2 for the 20th class in a row, 3 for the 30th. Nil for the first
    /// ten and for every other badge.
    public var round: Int?

    public init(kind: BadgeKind, classID: String, classLabel: String, earnedAt: Date,
                periodStart: Date, termID: String? = nil, round: Int? = nil) {
        self.kind = kind
        self.classID = classID
        self.classLabel = classLabel
        self.earnedAt = earnedAt
        self.periodStart = periodStart
        self.termID = termID
        self.round = round
    }

    /// Kept on the phone to know which badges were seen (`BadgeShelf.newOnes`): never change it.
    public var id: String {
        idStem + "\(Int(periodStart.timeIntervalSince1970))" + (round.map { "|\($0)" } ?? "")
    }

    /// The id without when.
    var idStem: String { "\(kind.rawValue)|\(classID)|\(termID ?? "")|" }
}

/// A kind and how often someone has it.
public struct BadgeTally: Sendable, Hashable, Identifiable {
    public var kind: BadgeKind
    /// 0: not known, or not earned here (`BadgeShelf.Earned.times`).
    public var times: Int

    public init(kind: BadgeKind, times: Int) {
        self.kind = kind
        self.times = times
    }

    public var id: BadgeKind { kind }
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
    /// Early bird: at least this many early classes in the week, all attended.
    public static let earlyBirdMinimumSessions = 2
    /// Full month: at least this many counted classes in the month, all attended.
    public static let fullMonthMinimumSessions = 8
    /// Photo streak: this many counted classes in a row attended with an in-class photo.
    public static let photoStreakLength = 10
    /// Full house: at least this many Crew members had a class that day.
    public static let fullHouseMinimumMembers = 3

    /// Every badge `memberID` has earned by `now`, oldest first.
    ///
    /// - Parameters:
    ///   - crew: every member's id, for Getting Better (the biggest improver in the Crew) and Full
    ///     house. Pass `sessions` for the whole Crew then. Empty: neither is computed.
    ///   - joined: when members joined the Crew, as far as known. A phone sends its whole history when
    ///     it joins; what happened before that never takes a Getting Better or Full house from the others.
    public static func earned(
        by memberID: String,
        sessions: [SessionSummary],
        terms: [TermRange],
        calendar: Calendar,
        at now: Date,
        crew: [String] = [],
        joined: [String: Date] = [:]
    ) -> [Badge] {
        let mine = sessions
            .filter { $0.memberID == memberID }
            .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
        let byClass = Dictionary(grouping: mine, by: \.classID)
        // Each could be of any class: until its phone says which, no class is known to have been perfect all term.
        let unnamed = mine.filter(\.isUnreported)

        var badges: [Badge] = []
        for (classID, classSessions) in byClass {
            badges += tenStreaks(classID: classID, sessions: classSessions, at: now)
            badges += fullTerms(classID: classID, sessions: classSessions + unnamed, terms: terms, at: now)
        }
        badges += perfectWeeks(mine, calendar: calendar, at: now)
        badges += comebacks(mine, calendar: calendar, at: now)
        badges += earlyClassBadges(mine, calendar: calendar, at: now)
        badges += fullMonths(mine, calendar: calendar, at: now)
        badges += photoStreaks(mine, at: now)
        if crew.contains(memberID) {
            badges += gettingBetter(memberID, crew: crew, joined: joined, sessions: sessions, calendar: calendar, at: now)
            badges += fullHouses(memberID, crew: crew, joined: joined, sessions: sessions, calendar: calendar, at: now)
        }
        return badges.sorted { ($0.earnedAt, $0.kind.rawValue, $0.classID) < ($1.earnedAt, $1.kind.rawValue, $1.classID) }
    }

    /// A class of this period has lost its result, so the period earns nothing any more (`afterLoss`).
    static func hasLost(_ lost: [SessionSummary], in period: DateInterval, at now: Date) -> Bool {
        lost.contains { s in
            guard period.start <= s.scheduledStart, s.scheduledStart < period.end else { return false }
            switch s.scoringState(at: now) {
            case .pending, .counted: return true
            case .cancelled, .test: return false
            }
        }
    }

    /// My badges when results were lost. What is left of a period can look perfect, or better than the one before,
    /// so nothing is newly earned for a period with a lost class in it. What I had already stays, also when what
    /// earned it is lost. (Runs of ten aren't about a period: a class without a result never ended one.)
    ///
    /// - Parameters:
    ///   - badges: from what is left (`earned`).
    ///   - lost: my classes whose result is lost. Cancelled ones and tests don't matter.
    ///   - had: the ids of the badges I had (`BadgeShelf.newOnes(seen:)`).
    public static func afterLoss(_ badges: [Badge], lost: [SessionSummary], had: Set<String>, terms: [TermRange],
                                 calendar: Calendar, at now: Date) -> [Badge] {
        let lost = lost.filter {
            switch $0.scoringState(at: now) {
            case .pending, .counted: return true
            case .cancelled, .test: return false
            }
        }
        guard !lost.isEmpty else { return badges }

        func hasLostClass(_ badge: Badge) -> Bool {
            var start = badge.periodStart
            switch badge.kind {
            case .tenStreak, .photoStreak, .sleepInSpecialist: return false
            case .comeback, .gettingBetter:
                start = previousWeek(DateInterval(start: start, end: max(start, badge.earnedAt)), calendar: calendar).start
            case .perfectWeek, .fullTerm, .eightAMWarrior, .earlyBird, .fullMonth, .fullHouse: break
            }
            let onlyEarly = badge.kind == .earlyBird || badge.kind == .eightAMWarrior
            return lost.contains { s in
                start <= s.scheduledStart && s.scheduledStart < badge.earnedAt
                    && (!badge.kind.isPerClass || s.classID == badge.classID)
                    && (!onlyEarly || isEarlyClass(s, calendar: calendar))
            }
        }
        var out = badges.filter { !hasLostClass($0) || BadgeShelf.isSeen($0, in: had) }

        // The ones that can't be worked out any more.
        var gone = Set<Badge>()
        for s in lost {
            let week = Scoring.weekInterval(containing: s.scheduledStart, calendar: calendar)
            let next = Scoring.weekInterval(containing: week.end, calendar: calendar)
            let month = Scoring.monthInterval(containing: s.scheduledStart, calendar: calendar)
            let periods: [(BadgeKind, DateInterval)] = [(.perfectWeek, week), (.earlyBird, week), (.comeback, week), (.comeback, next),
                                                        (.fullMonth, month), (.eightAMWarrior, month)]
            for (kind, period) in periods {
                gone.insert(Badge(kind: kind, classID: "", classLabel: "", earnedAt: period.end, periodStart: period.start))
            }
            for term in terms where (term.classID == nil || term.classID == s.classID) && term.contains(s.scheduledStart) {
                gone.insert(Badge(kind: .fullTerm, classID: s.classID, classLabel: s.classLabel, earnedAt: term.end,
                                  periodStart: term.start, termID: term.id))
            }
        }
        for badge in gone where badge.earnedAt <= now && BadgeShelf.isSeen(badge, in: had) {
            if !out.contains(where: { BadgeShelf.isSeen(badge, in: [$0.id]) }) { out.append(badge) }
        }
        return out.sorted { ($0.earnedAt, $0.kind.rawValue, $0.classID) < ($1.earnedAt, $1.kind.rawValue, $1.classID) }
    }

    /// Each kind in `badges` with how often it's there, the latest earned first.
    public static func tallies(_ badges: [Badge]) -> [BadgeTally] {
        Dictionary(grouping: badges, by: \.kind)
            .map { kind, all in (tally: BadgeTally(kind: kind, times: all.count), latest: all.map(\.earnedAt).max() ?? .distantPast) }
            .sorted { ($0.latest, $0.tally.kind.rawValue) > ($1.latest, $1.tally.kind.rawValue) }
            .map { $0.tally }
    }

    /// When each of them joined the Crew, as far as known (`earned(by:…joined:)`).
    public static func joined(_ members: [Member]) -> [String: Date] {
        Dictionary(members.compactMap { m in m.joinedAt.map { (m.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Who was in the Crew by `start` (not known when: always).
    static func crew(_ crew: [String], by start: Date, joined: [String: Date]) -> [String] {
        crew.filter { (joined[$0] ?? .distantPast) <= start }
    }

    /// Whoever was in the Crew for the whole period from `start`, when that isn't everybody and `memberID`
    /// was; else nil.
    private static func crewSince(_ start: Date, _ memberID: String, crew: [String], joined: [String: Date]) -> [String]? {
        let then = Self.crew(crew, by: start, joined: joined)
        return then.count < crew.count && then.contains(memberID) ? then : nil
    }

    /// One badge for each full 10 attended sessions of a run (a run of 25 earns two).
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
                if length.isMultiple(of: streakLength), let first = runStart {
                    badges.append(Badge(kind: .tenStreak, classID: classID, classLabel: s.classLabel,
                                        earnedAt: s.scheduledEnd, periodStart: first.scheduledStart,
                                        round: length == streakLength ? nil : length / streakLength))
                }
            } else {
                length = 0
                runStart = nil
            }
        }
        return badges
    }

    /// All classes together: one miss in any of them and the week isn't perfect.
    static func perfectWeeks(_ mine: [SessionSummary], calendar: Calendar, at now: Date) -> [Badge] {
        let byWeek = Dictionary(grouping: mine) {
            Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar)
        }
        return byWeek.compactMap { week, sessions in
            guard week.end <= now, settledPerfect(sessions, at: now) != nil else { return nil }
            return Badge(kind: .perfectWeek, classID: "", classLabel: "", earnedAt: week.end, periodStart: week.start)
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
        !s.isUnreported && calendar.component(.hour, from: s.scheduledStart) < earlyClassBeforeHour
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

    /// How many sessions are counted, and whether every counted one was attended and none is
    /// pending (`allAttended` is false when something is pending).
    static func tally(_ sessions: [SessionSummary], at now: Date) -> (counted: Int, allAttended: Bool) {
        var counted = 0, attended = 0, pending = false
        for s in sessions {
            switch s.scoringState(at: now) {
            case .pending: pending = true
            case .counted(let a): counted += 1; if a { attended += 1 }
            case .cancelled, .test: continue
            }
        }
        return (counted, !pending && attended == counted)
    }

    static func earlyClassBadges(_ mine: [SessionSummary], calendar: Calendar, at now: Date) -> [Badge] {
        let early = mine.filter { isEarlyClass($0, calendar: calendar) }
        var badges: [Badge] = []
        // 8 a.m. Warrior: a finished month with every early class attended.
        let byMonth = Dictionary(grouping: early) { Scoring.monthInterval(containing: $0.scheduledStart, calendar: calendar) }
        for (month, sessions) in byMonth where month.end <= now {
            let t = tally(sessions, at: now)
            if t.counted >= warriorMinimumSessions, t.allAttended {
                badges.append(Badge(kind: .eightAMWarrior, classID: "", classLabel: "",
                                    earnedAt: month.end, periodStart: month.start))
            }
        }
        let byWeek = Dictionary(grouping: early) { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) }
        for (week, sessions) in byWeek where week.end <= now {
            // Sleep-in Specialist: a finished week with enough early classes missed.
            let missed = sessions.filter { $0.scoringState(at: now) == .counted(attended: false) }.count
            if missed >= sleepInMinimumMisses {
                badges.append(Badge(kind: .sleepInSpecialist, classID: "", classLabel: "",
                                    earnedAt: week.end, periodStart: week.start))
            }
            // Early bird: a finished week with every early class attended.
            let t = tally(sessions, at: now)
            if t.counted >= earlyBirdMinimumSessions, t.allAttended {
                badges.append(Badge(kind: .earlyBird, classID: "", classLabel: "",
                                    earnedAt: week.end, periodStart: week.start))
            }
        }
        return badges
    }

    /// Full month: a finished calendar month with every counted class attended (all courses).
    static func fullMonths(_ mine: [SessionSummary], calendar: Calendar, at now: Date) -> [Badge] {
        let byMonth = Dictionary(grouping: mine) { Scoring.monthInterval(containing: $0.scheduledStart, calendar: calendar) }
        return byMonth.compactMap { month, sessions in
            let t = tally(sessions, at: now)
            guard month.end <= now, t.counted >= fullMonthMinimumSessions, t.allAttended else { return nil }
            return Badge(kind: .fullMonth, classID: "", classLabel: "", earnedAt: month.end, periodStart: month.start)
        }
    }

    /// Photo streak: one badge for each full `photoStreakLength` counted classes in a run (all courses, in
    /// order), each attended with an in-class photo (`hasClassPhoto`, so a "went" fact from a Crew
    /// that didn't get the photo counts too). A counted class without one ends the run; cancelled,
    /// test and pending classes are skipped.
    static func photoStreaks(_ mine: [SessionSummary], at now: Date) -> [Badge] {
        var badges: [Badge] = []
        var runStart: SessionSummary?
        var length = 0
        for s in mine {
            guard case .counted(let attended) = s.scoringState(at: now) else { continue }
            if attended && s.hasClassPhoto {
                if length == 0 { runStart = s }
                length += 1
                if length.isMultiple(of: photoStreakLength), let first = runStart {
                    badges.append(Badge(kind: .photoStreak, classID: "", classLabel: "",
                                        earnedAt: s.scheduledEnd, periodStart: first.scheduledStart,
                                        round: length == photoStreakLength ? nil : length / photoStreakLength))
                }
            } else {
                length = 0
                runStart = nil
            }
        }
        return badges
    }

    /// Full house: each finished day (local calendar day of the class start) on which `memberID`
    /// and at least `fullHouseMinimumMembers` members of `crew` in all had a counted class, and
    /// nobody in `crew` missed one or has one pending. Members with no counted class that day (day
    /// off, cancelled, "Not on this week") neither earn it nor block it, and neither does someone
    /// who joined during that day or later, so someone joining later never takes away a badge.
    static func fullHouses(_ memberID: String, crew: [String], joined: [String: Date] = [:], sessions: [SessionSummary],
                           calendar: Calendar, at now: Date) -> [Badge] {
        let members = Set(crew)
        let byDay = Dictionary(grouping: sessions.filter { members.contains($0.memberID) }) {
            calendar.startOfDay(for: $0.scheduledStart)
        }
        var badges: [Badge] = []
        for (day, daySessions) in byDay {
            guard let end = calendar.date(byAdding: .day, value: 1, to: day), end <= now,
                  daySessions.contains(where: { $0.memberID == memberID }) else { continue }
            let tallies = Dictionary(grouping: daySessions, by: \.memberID).mapValues { tally($0, at: now) }
            func isFull(_ ids: [String]) -> Bool {
                let present = ids.compactMap { tallies[$0] }
                return present.allSatisfy(\.allAttended) && present.filter { $0.counted > 0 }.count >= fullHouseMinimumMembers
            }
            if (tallies[memberID]?.counted ?? 0) > 0,
               isFull(crew) || crewSince(day, memberID, crew: crew, joined: joined).map(isFull) == true {
                badges.append(Badge(kind: .fullHouse, classID: "", classLabel: "", earnedAt: end, periodStart: day))
            }
        }
        return badges
    }

    /// Getting Better: per finished week, the Crew's biggest gain on the week before (both weeks
    /// counted and settled), if at least `gettingBetterMinimumPoints`. Someone who joined during that week or
    /// later can have it too, but doesn't take it from whoever had it.
    static func gettingBetter(_ memberID: String, crew: [String], joined: [String: Date] = [:], sessions: [SessionSummary],
                              calendar: Calendar, at now: Date) -> [Badge] {
        let mine = sessions.filter { $0.memberID == memberID }
        let weeks = Set(mine.map { Scoring.weekInterval(containing: $0.scheduledStart, calendar: calendar) })
            .filter { $0.end <= now }
        var badges: [Badge] = []
        for week in weeks {
            let gains = improvements(crew: crew, sessions: sessions, period: week,
                                     previous: previousWeek(week, calendar: calendar), at: now)
            func isBest(_ ids: [String]) -> Bool {
                let theirs = gains.filter { ids.contains($0.memberID) }
                guard let best = theirs.first, best.points >= gettingBetterMinimumPoints else { return false }
                return theirs.contains { $0.memberID == memberID && $0.points == best.points }
            }
            guard isBest(crew) || crewSince(week.start, memberID, crew: crew, joined: joined).map(isBest) == true else { continue }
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

/// The badges a member wears on their picture in every Crew (stage 8): up to `maxWorn` kinds,
/// stored on their member entry (`Member.wornBadges`).
public enum WornBadges {
    public static let maxWorn = 3

    /// The kinds to wear, duplicates dropped (first kept). Throws `SocialError.tooManyWornBadges`
    /// for more than `maxWorn`, and, when `earned` is given (the phone checks its own shelf),
    /// `SocialError.badgeNotEarned` for a kind not on it. The sync layer passes no shelf: other
    /// members' sessions can't prove what someone earned, so only the count is enforced there.
    public static func validate(_ kinds: [BadgeKind], earned: [Badge]? = nil) throws -> [BadgeKind] {
        var unique: [BadgeKind] = []
        for kind in kinds where !unique.contains(kind) { unique.append(kind) }
        guard unique.count <= maxWorn else { throw SocialError.tooManyWornBadges(limit: maxWorn) }
        if let earned {
            let shelf = Set(earned.map(\.kind))
            guard unique.allSatisfy(shelf.contains) else { throw SocialError.badgeNotEarned }
        }
        return unique
    }

    /// Stored strings to kinds: unknown ones (from a newer app) skipped, duplicates dropped, at
    /// most `maxWorn`. Never throws, so a member entry always loads.
    public static func kinds(from strings: [String]) -> [BadgeKind] {
        var out: [BadgeKind] = []
        for string in strings {
            guard let kind = BadgeKind(rawValue: string), !out.contains(kind) else { continue }
            out.append(kind)
            if out.count == maxWorn { break }
        }
        return out
    }
}
