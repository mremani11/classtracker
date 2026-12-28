import Foundation

/// The period a recap covers.
public enum RecapPeriod: String, Codable, Sendable, Hashable, CaseIterable {
    case week, month, season
}

/// Everything a weekly, monthly or season recap shows. Built by `Recaps.build`, pure.
public struct Recap: Sendable, Hashable {
    /// The Agreement's stake for the period and who is on the hook.
    public struct Stake: Sendable, Hashable {
        /// The Agreement text in force at the end of the period.
        public var text: String
        /// Who was in the bet at the end of the period.
        public var inTheBet: [String]
        /// The lowest-ranked people in the bet (ties share it). See `Recaps.settle` for when it's empty.
        public var onTheHook: [String]
        /// In the bet, but without a class that counted: neither on the hook nor part of a tie.
        public var sittingOut: [String]
        /// Everyone in the bet with classes went to all of them, so nobody is on the hook.
        public var isPerfect: Bool
        /// Their missing results decide who it is, so nobody is on the hook yet.
        public var waitingFor: [String]

        public init(text: String, inTheBet: [String], onTheHook: [String], sittingOut: [String] = [],
                    isPerfect: Bool = false, waitingFor: [String] = []) {
            self.text = text
            self.inTheBet = inTheBet
            self.onTheHook = onTheHook
            self.sittingOut = sittingOut
            self.isPerfect = isPerfect
            self.waitingFor = waitingFor
        }
    }

    /// A photo post and how much the Crew engaged with it (see `Recaps.engagement`).
    public struct TopPost: Sendable, Hashable, Identifiable {
        public var item: FeedItem
        public var score: Int
        /// Reactions from people other than the author.
        public var reactionCount: Int
        /// Live comments from people other than the author.
        public var commentCount: Int
        /// Distinct people (not the author) who reacted or commented.
        public var people: Int

        public init(item: FeedItem, score: Int, reactionCount: Int, commentCount: Int, people: Int) {
            self.item = item
            self.score = score
            self.reactionCount = reactionCount
            self.commentCount = commentCount
            self.people = people
        }

        public var id: String { item.id }
    }

    /// The member with the most comeback credits in the period (see `Recaps.comebackCredits`).
    public struct Comeback: Sendable, Hashable {
        public var memberID: String
        /// Classes attended right after missing the previous session of the same class.
        public var count: Int
        /// The classes they came back to, in order, without repeats.
        public var classLabels: [String]

        public init(memberID: String, count: Int, classLabels: [String]) {
            self.memberID = memberID
            self.count = count
            self.classLabels = classLabels
        }
    }

    /// The longest class streak still alive at the end of the period.
    public struct StreakHighlight: Sendable, Hashable {
        public var memberID: String
        public var classID: String
        public var classLabel: String
        public var length: Int

        public init(memberID: String, classID: String, classLabel: String, length: Int) {
            self.memberID = memberID
            self.classID = classID
            self.classLabel = classLabel
            self.length = length
        }
    }

    public struct MemberBadge: Sendable, Hashable, Identifiable {
        public var memberID: String
        public var badge: Badge

        public init(memberID: String, badge: Badge) {
            self.memberID = memberID
            self.badge = badge
        }

        public var id: String { "\(memberID)|\(badge.id)" }
    }

    public struct WeeksWon: Sendable, Hashable {
        public var memberID: String
        public var count: Int

        public init(memberID: String, count: Int) {
            self.memberID = memberID
            self.count = count
        }
    }

    public var period: RecapPeriod
    public var interval: DateInterval
    /// For a season recap.
    public var seasonName: String?
    /// The period's leaderboard (same scoring as everywhere; in a finished week whoever is in `notAllIn` comes
    /// after those whose results are).
    public var leaderboard: [LeaderboardEntry]
    /// Rank 1 with at least one counted class (ties share the crown). Never someone in `notAllIn`.
    public var winners: [String]
    /// Nil when the Crew had no Agreement in force at the end of the period.
    public var stake: Stake?
    /// Weekly recaps only: up to `Recaps.topPostLimit` photo posts by engagement.
    public var topPosts: [TopPost]
    public var biggestComeback: Comeback?
    public var longestStreak: StreakHighlight?
    /// Badges earned during the period, everyone's, oldest first.
    public var newBadges: [MemberBadge]
    /// Biggest attendance gain on the previous period (for a season: on its first half).
    public var mostImproved: Improvement?
    /// Monthly and season recaps: weekly crowns per member, most first (ties by id). Weeks
    /// count when they end inside the period.
    public var weeksWon: [WeeksWon]
    /// True when the period is over at the time the recap was built.
    public var isFinal: Bool
    /// A finished week: whose results aren't all in (`ResultsIn`). What the recap says can still change; say so.
    public var notAllIn: [String]

    public init(period: RecapPeriod, interval: DateInterval, seasonName: String? = nil,
                leaderboard: [LeaderboardEntry], winners: [String], stake: Stake? = nil,
                topPosts: [TopPost] = [], biggestComeback: Comeback? = nil,
                longestStreak: StreakHighlight? = nil, newBadges: [MemberBadge] = [],
                mostImproved: Improvement? = nil, weeksWon: [WeeksWon] = [], isFinal: Bool, notAllIn: [String] = []) {
        self.period = period
        self.interval = interval
        self.seasonName = seasonName
        self.leaderboard = leaderboard
        self.winners = winners
        self.stake = stake
        self.topPosts = topPosts
        self.biggestComeback = biggestComeback
        self.longestStreak = longestStreak
        self.newBadges = newBadges
        self.mostImproved = mostImproved
        self.weeksWon = weeksWon
        self.isFinal = isFinal
        self.notAllIn = notAllIn
    }

    /// True when anyone had a class counted (an empty week makes no recap worth showing).
    public var hasActivity: Bool { leaderboard.contains { $0.score.countedCount > 0 } }
}

/// Weekly, monthly and season recaps: the hero feature.
///
/// **Where the data comes from.** Everything except top posts comes from session summaries,
/// which every sync keeps for good. Top posts need last week's photo posts, reactions and
/// comments, which leave the live feed every Monday: `FakeSync` keeps everything, and
/// `FirebaseSync` listens to social docs from the *previous* Monday on
/// (`FirestoreLayout.socialWindowStart`), so on the first open after Sunday night last week's
/// posts are still in the snapshot. A recap is rebuilt from the snapshot on every open, never
/// stored. Month and season recaps don't rank posts (their weeks are long gone from the
/// snapshot); they count weekly crowns instead.
///
/// **Engagement score** (only ever used here, never shown in the feed): for each photo post,
/// one point per reaction (each member-and-emoji pair) and two points per live comment, both
/// from people other than the author (the author's own replies don't count). Posts with 0 are
/// left out. Ties: more distinct people engaged, then the earlier post, then the post id. Top 3.
public enum Recaps {
    public static let topPostLimit = 3
    public static let commentWeight = 2
    /// A streak must be at least this long to be the recap's "longest streak".
    public static let streakMinimum = 2

    /// The last finished Mon–Sun week before the one containing `now`.
    public static func lastFinishedWeek(before now: Date, calendar: Calendar) -> DateInterval {
        Badges.previousWeek(Scoring.weekInterval(containing: now, calendar: calendar), calendar: calendar)
    }

    /// The last finished calendar month before the one containing `now`.
    public static func lastFinishedMonth(before now: Date, calendar: Calendar) -> DateInterval {
        let current = Scoring.monthInterval(containing: now, calendar: calendar)
        return Scoring.monthInterval(containing: current.start.addingTimeInterval(-3600), calendar: calendar)
    }

    /// Builds the recap for `interval`.
    ///
    /// - Parameters:
    ///   - sessions: the Crew's summaries with cancellations applied (`GroupSnapshot.summaries`).
    ///   - posts, reactions, comments: the Crew's stored posts and their engagement (weekly only).
    ///   - agreementText: the Agreement in force at the end of the period ("" = none).
    ///   - inTheBet: who was in the bet at the end of the period (`Bet.inTheBet`).
    ///   - improvement: the two periods "most improved" compares (nil: none). A week or month
    ///     compares itself with the one before; a season its second half with its first.
    ///   - joined: when members joined (`Badges.joined`), so that the recap names whoever has the badge.
    ///   - lastSigns: when each member's app was last known to run (`ResultsIn`).
    public static func build(period: RecapPeriod, interval: DateInterval, seasonName: String? = nil,
                             memberIDs: [String], sessions: [SessionSummary],
                             posts: [FeedItem] = [], reactions: [Reaction] = [], comments: [Comment] = [],
                             agreementText: String = "", inTheBet: [String] = [],
                             improvement: (from: DateInterval, to: DateInterval)? = nil, terms: [TermRange] = [],
                             joined: [String: Date] = [:], lastSigns: [String: Date] = [:], calendar: Calendar,
                             at now: Date) -> Recap {
        let rules = ScoringRules.rules(for: interval)
        var open: [String: Int] = [:]
        if rules == .fair, period == .week, interval.end <= now {
            open = ResultsIn.open(memberIDs: memberIDs, sessions: sessions, lastSigns: lastSigns, in: interval,
                                  calendar: calendar, at: now)
        }
        let board = Scoring.rank(memberIDs.map { Scoring.score(for: $0, sessions: sessions, in: interval, at: now) },
                                 rules: rules, notAllIn: Set(open.keys))
        let ranks = Dictionary(board.map { ($0.memberID, $0.rank) }, uniquingKeysWith: { a, _ in a })

        var stake: Recap.Stake?
        if !agreementText.isEmpty {
            let bettors = inTheBet.filter(memberIDs.contains)
            let lines = board.filter { bettors.contains($0.memberID) }.map(\.score)
            switch rules {
            case .fair:
                stake = settle(agreementText, inTheBet: bettors, lines: lines, open: open)
            case .hoursBreakTies:
                let betBoard = Scoring.rank(lines, rules: rules)
                let isPlayed = bettors.count >= 2 && betBoard.contains { $0.score.countedCount > 0 }
                stake = .init(text: agreementText, inTheBet: bettors,
                              onTheHook: isPlayed ? betBoard.filter { $0.rank == betBoard.last?.rank }.map(\.memberID) : [])
            }
        }

        let badges = memberIDs.flatMap { id in
            Badges.earned(by: id, sessions: sessions, terms: terms, calendar: calendar, at: now, crew: memberIDs, joined: joined)
                .filter { interval.start < $0.earnedAt && $0.earnedAt <= interval.end }
                .map { Recap.MemberBadge(memberID: id, badge: $0) }
        }
        .sorted { ($0.badge.earnedAt, $0.memberID, $0.badge.id) < ($1.badge.earnedAt, $1.memberID, $1.badge.id) }

        return Recap(
            period: period, interval: interval, seasonName: seasonName, leaderboard: board,
            winners: Scoring.titleHolders(board).filter { open[$0] == nil }, stake: stake,
            topPosts: period == .week ? topPosts(posts: posts, reactions: reactions, comments: comments, in: interval) : [],
            biggestComeback: biggestComeback(memberIDs: memberIDs, sessions: sessions, in: interval, ranks: ranks, at: now),
            longestStreak: longestStreak(memberIDs: memberIDs, sessions: sessions, before: interval.end, at: now),
            newBadges: badges,
            mostImproved: improvement.flatMap {
                // Someone who joined later doesn't take Getting Better from whoever had it. Nobody had: everyone.
                let gains = Badges.improvements(crew: memberIDs, sessions: sessions, period: $0.to, previous: $0.from, at: now)
                let then = Badges.crew(memberIDs, by: $0.to.start, joined: joined)
                return gains.first { then.contains($0.memberID) && $0.points >= Badges.gettingBetterMinimumPoints } ?? gains.first
            },
            weeksWon: period == .week ? [] : weeksWon(memberIDs: memberIDs, sessions: sessions, in: interval,
                                                       calendar: calendar, at: now),
            isFinal: interval.end <= now, notAllIn: memberIDs.filter { open[$0] != nil })
    }

    /// Who the bet is on, by the fair rules.
    ///
    /// 1. Whoever had no class that counted sits out.
    /// 2. With fewer than two people left there is nobody to compare with: nobody is on the hook.
    /// 3. Everyone left went to every class: nobody is on the hook (`isPerfect`).
    /// 4. Otherwise it's on the lowest %, all of them when tied, also when that is everyone left.
    /// 5. Results that are still to come (`open`) are taken at their best and at their worst. Only when both
    ///    say the same is somebody named; else the bet waits for the people it depends on.
    ///
    /// - Parameter lines: the scores of the people in the bet.
    static func settle(_ text: String, inTheBet: [String], lines: [ScoreLine], open: [String: Int]) -> Recap.Stake {
        let players = lines.filter { $0.countedCount > 0 || open[$0.memberID] != nil }
        let playing = Set(players.map(\.memberID))
        var stake = Recap.Stake(text: text, inTheBet: inTheBet, onTheHook: [], sittingOut: inTheBet.filter { !playing.contains($0) })
        guard inTheBet.count >= 2, players.count >= 2 else { return stake }

        let certain = Scoring.rank(players.filter { open[$0.memberID] == nil })
        let lowest = certain.last
        let waiting = players.compactMap { line -> (id: String, worst: ScoreLine, best: ScoreLine)? in
            guard let n = open[line.memberID] else { return nil }
            var worst = line, best = line
            worst.countedCount += n
            best.countedCount += n
            best.attendedCount += n
            return (line.memberID, worst, best)
        }
        let decisive = waiting.filter { w in lowest.map { Scoring.compare(w.worst, $0.score) >= 0 } ?? true }
        if decisive.isEmpty {
            if waiting.isEmpty, players.allSatisfy({ $0.attendedCount == $0.countedCount }) {
                stake.isPerfect = true
            } else {
                stake.onTheHook = certain.filter { $0.rank == lowest?.rank }.map(\.memberID)
            }
        } else if decisive.count == 1, let lowest, Scoring.compare(decisive[0].best, lowest.score) > 0 {
            stake.onTheHook = [decisive[0].id]   // lowest even if they went to everything that's missing
        } else {
            stake.waitingFor = decisive.map(\.id)
        }
        return stake
    }

    // MARK: - Pieces (public for tests and screens)

    /// Engagement of one post (see the type's doc): (score, reactions, comments, people).
    public static func engagement(of item: FeedItem, reactions: [Reaction],
                                  comments: [Comment]) -> (score: Int, reactions: Int, comments: Int, people: Int) {
        var seen = Set<String>()
        let r = reactions.filter { $0.itemID == item.id && $0.memberID != item.memberID && seen.insert($0.id).inserted }
        let c = comments.filter { $0.itemID == item.id && $0.authorID != item.memberID && !$0.isDeleted }
        let people = Set(r.map(\.memberID) + c.map(\.authorID)).count
        return (r.count + commentWeight * c.count, r.count, c.count, people)
    }

    /// Photo posts dated in `interval`, ranked by engagement.
    public static func topPosts(posts: [FeedItem], reactions: [Reaction], comments: [Comment],
                                in interval: DateInterval, limit: Int = topPostLimit) -> [Recap.TopPost] {
        var seen = Set<String>()
        return posts
            .filter { item in
                guard case .photo = item.kind else { return false }
                return interval.start <= item.createdAt && item.createdAt < interval.end && seen.insert(item.id).inserted
            }
            .map { item in
                let e = engagement(of: item, reactions: reactions, comments: comments)
                return Recap.TopPost(item: item, score: e.score, reactionCount: e.reactions,
                                     commentCount: e.comments, people: e.people)
            }
            .filter { $0.score > 0 }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                if a.people != b.people { return a.people > b.people }
                return (a.item.createdAt, a.item.id) < (b.item.createdAt, b.item.id)
            }
            .prefix(limit)
            .map { $0 }
    }

    /// Comeback credits: attended sessions in `interval` whose previous counted session of the
    /// same class (any time before) was not attended. Per member, in order.
    public static func comebackCredits(for memberID: String, sessions: [SessionSummary],
                                       in interval: DateInterval, at now: Date) -> [SessionSummary] {
        let byClass = Dictionary(grouping: Streaks.counted(for: memberID, sessions: sessions, at: now),
                                 by: { $0.session.classID })
        var out: [SessionSummary] = []
        for items in byClass.values {
            for (i, item) in items.enumerated() where i > 0 && item.attended && !items[i - 1].attended {
                let s = item.session
                if interval.start <= s.scheduledStart && s.scheduledStart < interval.end { out.append(s) }
            }
        }
        return out.sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    static func biggestComeback(memberIDs: [String], sessions: [SessionSummary], in interval: DateInterval,
                                ranks: [String: Int], at now: Date) -> Recap.Comeback? {
        let candidates = memberIDs.compactMap { id -> Recap.Comeback? in
            let credits = comebackCredits(for: id, sessions: sessions, in: interval, at: now)
            guard !credits.isEmpty else { return nil }
            var labels: [String] = []
            for s in credits where !labels.contains(s.classLabel) { labels.append(s.classLabel) }
            return Recap.Comeback(memberID: id, count: credits.count, classLabels: labels)
        }
        return candidates.min { a, b in
            if a.count != b.count { return a.count > b.count }
            let ra = ranks[a.memberID] ?? Int.max, rb = ranks[b.memberID] ?? Int.max
            return (ra, a.memberID) < (rb, b.memberID)
        }
    }

    /// The longest class streak alive at `end` (sessions starting before `end` only).
    static func longestStreak(memberIDs: [String], sessions: [SessionSummary], before end: Date,
                              at now: Date) -> Recap.StreakHighlight? {
        let upToEnd = sessions.filter { $0.scheduledStart < end }
        var best: Recap.StreakHighlight?
        for id in memberIDs {
            let labels = Dictionary(upToEnd.filter { $0.memberID == id }.map { ($0.classID, $0.classLabel) },
                                    uniquingKeysWith: { _, b in b })
            for (classID, streak) in Streaks.classStreaks(for: id, sessions: upToEnd, at: now)
            where streak.current >= streakMinimum {
                let candidate = Recap.StreakHighlight(memberID: id, classID: classID,
                                                      classLabel: labels[classID] ?? classID, length: streak.current)
                if let b = best {
                    if (candidate.length, b.memberID, b.classID) > (b.length, candidate.memberID, candidate.classID) {
                        best = candidate
                    }
                } else {
                    best = candidate
                }
            }
        }
        return best
    }

    /// Weekly crowns for weeks that end inside `interval` (the week of `interval.start` counts if
    /// it ends inside), only finished weeks.
    static func weeksWon(memberIDs: [String], sessions: [SessionSummary], in interval: DateInterval,
                         calendar: Calendar, at now: Date) -> [Recap.WeeksWon] {
        var counts: [String: Int] = [:]
        var week = Scoring.weekInterval(containing: interval.start, calendar: calendar)
        while week.start < interval.end {
            if week.end > interval.start && week.end <= interval.end && week.end <= now {
                let board = Scoring.leaderboard(memberIDs: memberIDs, sessions: sessions, in: week, at: now)
                for id in Scoring.titleHolders(board) { counts[id, default: 0] += 1 }
            }
            week = Scoring.weekInterval(containing: week.end, calendar: calendar)
        }
        return counts.map { Recap.WeeksWon(memberID: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.memberID) > ($1.count, $0.memberID) }
    }

    /// A season's two halves, for its "most improved" (second half vs first half). Nil for a
    /// season shorter than two weeks.
    public static func seasonHalves(_ season: Season) -> (first: DateInterval, second: DateInterval)? {
        let i = season.interval
        guard i.duration >= 14 * 86_400 else { return nil }
        let mid = i.start.addingTimeInterval(i.duration / 2)
        return (DateInterval(start: i.start, end: mid), DateInterval(start: mid, end: i.end))
    }
}
