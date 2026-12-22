import Foundation

/// The badge shelf (stage 8): what's on it, what's still to get and how close, what may be worn, and
/// which new badges get their moment. Pure; the rules for earning them stay in `Badges`.
public struct BadgeShelf: Sendable, Hashable {
    public struct Earned: Sendable, Hashable, Identifiable {
        public var kind: BadgeKind
        /// How often: weeks for Perfect week (it's earned per class), otherwise badges. 0: worn, but not
        /// earned here (in another Crew, or it doesn't count any more).
        public var times: Int
        public var latest: Badge?

        public init(kind: BadgeKind, times: Int, latest: Badge?) {
            self.kind = kind
            self.times = times
            self.latest = latest
        }

        public var id: BadgeKind { kind }
    }

    public enum Progress: Sendable, Hashable {
        /// `done` of `of` classes.
        case classes(done: Int, of: Int)
        /// The same, in one class.
        case inClass(label: String, done: Int, of: Int)
        /// Not possible any more this month; the next one is open.
        case nextMonth
    }

    public struct Goal: Sendable, Hashable, Identifiable {
        public var kind: BadgeKind
        /// Nil: nothing to count, say what it's for.
        public var progress: Progress?

        public init(kind: BadgeKind, progress: Progress?) {
            self.kind = kind
            self.progress = progress
        }

        public var id: BadgeKind { kind }
    }

    public var earned: [Earned]
    public var stillToGet: [Goal]

    /// The order on the shelf, as drawn; kinds that aren't drawn come after the drawn ones.
    public static let order: [BadgeKind] = [.perfectWeek, .earlyBird, .comeback, .gettingBetter, .fullMonth, .photoStreak,
                                            .fullHouse, .tenStreak, .eightAMWarrior, .fullTerm, .sleepInSpecialist]

    /// - Parameters:
    ///   - badges: mine (`Badges.earned`).
    ///   - worn: what I wear now. A kind that isn't in `badges` (earned in another Crew) stays on the
    ///     shelf, so it can be taken off.
    ///   - sessions: at least all of mine.
    ///   - comingThisMonth: my classes this month that haven't got a summary yet.
    public static func build(badges: [Badge], worn: [BadgeKind], memberID: String, sessions: [SessionSummary],
                             comingThisMonth: Int, calendar: Calendar, at now: Date) -> BadgeShelf {
        let byKind = Dictionary(grouping: badges, by: \.kind)
        let earned = order.filter { byKind[$0] != nil || worn.contains($0) }.map { kind -> Earned in
            let all = byKind[kind] ?? []
            let times = kind == .perfectWeek ? Set(all.map(\.periodStart)).count : all.count
            return Earned(kind: kind, times: times, latest: all.max { ($0.earnedAt, $0.id) < ($1.earnedAt, $1.id) })
        }
        let have = Set(earned.map(\.kind))
        // Nobody should aim for a teasing badge.
        let goals = order.filter { !have.contains($0) && !$0.isTeasing }.map { kind in
            Goal(kind: kind, progress: progress(kind, memberID: memberID, sessions: sessions,
                                                comingThisMonth: comingThisMonth, calendar: calendar, at: now))
        }
        return BadgeShelf(earned: earned, stillToGet: goals)
    }

    static func progress(_ kind: BadgeKind, memberID: String, sessions: [SessionSummary], comingThisMonth: Int,
                         calendar: Calendar, at now: Date) -> Progress? {
        let counted = Streaks.counted(for: memberID, sessions: sessions, at: now)
        switch kind {
        case .fullMonth:
            let month = Scoring.monthInterval(containing: now, calendar: calendar)
            let score = Scoring.score(for: memberID, sessions: sessions, in: month, at: now)
            guard score.attendedCount == score.countedCount else { return .nextMonth }
            let total = score.countedCount + score.pendingCount + max(0, comingThisMonth)
            return .classes(done: score.attendedCount, of: max(total, Badges.fullMonthMinimumSessions))
        case .photoStreak:
            let run = counted.reversed().prefix { $0.attended && $0.session.hasClassPhoto }.count
            return .classes(done: min(run, Badges.photoStreakLength), of: Badges.photoStreakLength)
        case .tenStreak:
            let runs = Dictionary(grouping: counted, by: { $0.session.classID }).values.compactMap { items -> (label: String, run: Int)? in
                items.last.map { ($0.session.classLabel, Streaks.run(items.map(\.attended)).current) }
            }
            guard let best = runs.max(by: { ($0.run, $1.label) < ($1.run, $0.label) }), best.run > 0 else { return nil }
            return .inClass(label: best.label, done: min(best.run, Badges.streakLength), of: Badges.streakLength)
        default:
            return nil
        }
    }

    // MARK: - Wearing

    /// What I wear after tapping `kind`: taken off, or put on last. Throws `SocialError.badgeNotEarned`
    /// or, with `WornBadges.maxWorn` on already, `.tooManyWornBadges`. Taking one off always works.
    public static func toggling(_ kind: BadgeKind, worn: [BadgeKind], earned: [Badge]) throws -> [BadgeKind] {
        if worn.contains(kind) { return worn.filter { $0 != kind } }
        guard earned.contains(where: { $0.kind == kind }) else { throw SocialError.badgeNotEarned }
        // The ones on already were checked when they went on, maybe on another Crew's shelf.
        return try WornBadges.validate(worn + [kind])
    }

    // MARK: - The new-badge moment

    /// Kinds that can come every week: only the first one gets a moment.
    static let routine: Set<BadgeKind> = [.perfectWeek, .earlyBird, .fullHouse]
    /// Older badges never get a moment (a new phone, or a Crew I just switched to).
    static let freshFor: TimeInterval = 14 * 86_400
    static let mostAtOnce = 3

    /// The badges to celebrate now, newest first, one per kind. Never a teasing one: nothing celebrates
    /// a miss. `seen`: the ids of all badges this was asked with before; nil the first time ever, when
    /// only the newest is celebrated.
    public static func toCelebrate(_ earned: [Badge], seen: Set<String>?, at now: Date) -> [Badge] {
        var kinds = Set<BadgeKind>()
        let fresh = earned
            .sorted { ($0.earnedAt, $0.id) > ($1.earnedAt, $1.id) }
            .filter { badge in
                guard !badge.kind.isTeasing, badge.earnedAt <= now, now.timeIntervalSince(badge.earnedAt) <= freshFor,
                      seen?.contains(badge.id) != true else { return false }
                if routine.contains(badge.kind),
                   earned.contains(where: { $0.kind == badge.kind && $0.periodStart < badge.periodStart }) { return false }
                return kinds.insert(badge.kind).inserted
            }
        return Array(fresh.prefix(seen == nil ? 1 : mostAtOnce))
    }

    /// Who in the Crew has this kind, in `memberIDs` order.
    public static func holders(of kind: BadgeKind, memberIDs: [String], sessions: [SessionSummary], terms: [TermRange] = [],
                               calendar: Calendar, at now: Date) -> [String] {
        memberIDs.filter { id in
            Badges.earned(by: id, sessions: sessions, terms: terms, calendar: calendar, at: now, crew: memberIDs)
                .contains { $0.kind == kind }
        }
    }

    /// My photo post that earned a badge: the latest one taken in what it was earned for (its period, and
    /// its class or the early classes). Nil: none, or it left the feed.
    public static func photo(for badge: Badge, by memberID: String, posts: [FeedItem], sessions: [SessionSummary],
                             calendar: Calendar) -> FeedItem? {
        posts.filter { item in
            guard item.memberID == memberID, case .photo(_, let sessionID, _) = item.kind,
                  badge.periodStart <= item.createdAt.addingTimeInterval(Attendance.photoWindowBefore),
                  item.createdAt <= badge.earnedAt.addingTimeInterval(Attendance.photoWindowAfter) else { return false }
            let session = sessions.first { $0.memberID == memberID && $0.id == sessionID }
            if badge.kind.isPerClass { return session?.classID == badge.classID }
            if badge.kind == .earlyBird || badge.kind == .eightAMWarrior {
                return session.map { Badges.isEarlyClass($0, calendar: calendar) } ?? false
            }
            return true
        }
        .max { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }
}
