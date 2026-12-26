import Foundation

/// The badge shelf (stage 8): what's on it, what's still to get and how close, what may be worn, and
/// which new badges get their moment. Pure; the rules for earning them stay in `Badges`.
public struct BadgeShelf: Sendable, Hashable {
    public struct Earned: Sendable, Hashable, Identifiable {
        public var kind: BadgeKind
        /// How often. 0: worn, but not earned here (in another Crew, or it doesn't count any more).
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

    /// A badge's place in the collection.
    public enum Place: Sendable, Hashable, Identifiable {
        case earned(Earned)
        case toGet(Goal)

        public var id: BadgeKind {
            switch self {
            case .earned(let row): return row.kind
            case .toGet(let goal): return goal.kind
            }
        }
    }

    public var earned: [Earned]
    public var stillToGet: [Goal]

    /// The whole set in its fixed order: earning one fills its place and moves nothing. The teasing one is
    /// last, and only there once earned.
    public var collection: [Place] {
        Self.order.compactMap { kind in
            earned.first { $0.kind == kind }.map(Place.earned) ?? stillToGet.first { $0.kind == kind }.map(Place.toGet)
        }
    }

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
            return Earned(kind: kind, times: all.count, latest: all.max { ($0.earnedAt, $0.id) < ($1.earnedAt, $1.id) })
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

    /// Older badges never get a moment (a new phone, or a Crew I just switched to).
    static let freshFor: TimeInterval = 14 * 86_400
    static let mostAtOnce = 3

    /// One I had already, earned again.
    public struct Again: Sendable, Hashable, Identifiable {
        /// The new one.
        public var badge: Badge
        /// How often I have it now, as on the shelf.
        public var times: Int

        public init(badge: Badge, times: Int) {
            self.badge = badge
            self.times = times
        }

        public var id: String { badge.id }
    }

    public struct NewOnes: Sendable, Hashable {
        /// The first of their kind, newest first: a full screen each, at most `mostAtOnce`.
        public var first: [Badge]
        /// Kinds I had already, newest first, each kind once: one small moment for all of them together.
        public var again: [Again]

        public init(first: [Badge] = [], again: [Again] = []) {
            self.first = first
            self.again = again
        }
    }

    /// The badges to celebrate now. Never a teasing one: nothing celebrates a miss.
    ///
    /// - Parameters:
    ///   - seen: the ids of all badges this was asked with before; nil the first time ever, when only the
    ///     newest first-time badge is celebrated.
    ///   - noticesAgain: false the first time this phone's app knows repeats: the ones on the shelf by then
    ///     are old news, also those a rule change has just added.
    public static func newOnes(_ earned: [Badge], seen: Set<String>?, noticesAgain: Bool = true, at now: Date) -> NewOnes {
        var first: [Badge] = [], again: [Again] = []
        for (kind, all) in Dictionary(grouping: earned.filter { $0.earnedAt <= now }, by: \.kind) where !kind.isTeasing {
            let new = all.filter { now.timeIntervalSince($0.earnedAt) <= freshFor && !isSeen($0, in: seen ?? []) }
            guard let newest = new.max(by: { ($0.earnedAt, $0.id) < ($1.earnedAt, $1.id) }) else { continue }
            if new.count == all.count {
                first.append(newest)
            } else if seen != nil, noticesAgain {
                again.append(Again(badge: newest, times: all.count))
            }
        }
        first.sort { ($0.earnedAt, $0.id) > ($1.earnedAt, $1.id) }
        again.sort { ($0.badge.earnedAt, $0.id) > ($1.badge.earnedAt, $1.id) }
        return NewOnes(first: Array(first.prefix(seen == nil ? 1 : mostAtOnce)), again: again)
    }

    /// Weeks, months and days start at another moment in another time zone: the same week seen at home is
    /// still seen after a flight.
    static func isSeen(_ badge: Badge, in seen: Set<String>) -> Bool {
        if seen.contains(badge.id) { return true }
        guard badge.kind != .tenStreak, badge.kind != .photoStreak else { return false }
        let stem = badge.idStem
        return seen.contains { id in
            guard id.hasPrefix(stem), let start = TimeInterval(id.dropFirst(stem.count)) else { return false }
            return abs(start - badge.periodStart.timeIntervalSince1970) < 12 * 3600
        }
    }

    /// Who in the Crew has this kind, in `memberIDs` order.
    public static func holders(of kind: BadgeKind, memberIDs: [String], sessions: [SessionSummary], terms: [TermRange] = [],
                               joined: [String: Date] = [:], calendar: Calendar, at now: Date) -> [String] {
        memberIDs.filter { id in
            Badges.earned(by: id, sessions: sessions, terms: terms, calendar: calendar, at: now, crew: memberIDs,
                          joined: joined)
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
