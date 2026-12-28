import Foundation
import ClassDomain

/// Everything Home shows, computed in one pure pass from the circle's summaries.
struct HomeStats {
    struct Row: Identifiable, Hashable {
        var id: String { memberID }
        var memberID: String
        var name: String
        var rank: Int
        var percent: Double?
        var hours: Double
        var pending: Int
        var isMe: Bool
        /// Signed the Agreement and in the bet now: the board marks it.
        var inTheBet: Bool = false
    }

    struct ClassStreakRow: Identifiable, Hashable {
        var id: String { classID }
        var classID: String
        var label: String
        var streak: Streak
    }

    var me: Member
    var memberCount: Int

    // Own stats
    var weekInterval: DateInterval
    var week: ScoreLine
    var classStreaks: [ClassStreakRow]
    var dayStreak: Streak
    var badges: [ClassDomain.Badge]

    // Circle, this week
    var weekly: [Row]
    var myWeeklyRank: Int?
    /// The person directly above me and how far behind I am.
    var aboveName: String?
    var gapToAbove: LeaderboardEntry.Gap?
    /// Classes to attend to draw level with the person above (`Motivation.classesBehind`); nil at
    /// the top or when they can't be caught on % this week.
    var classesBehind: Int?
    /// My classes this week that haven't ended yet (nil = unknown).
    var classesLeft: Int?
    /// "1 class behind Jo · 3 left this week · ends Sun 11:59 pm".
    var gapLine: String {
        GapCopy.line(headline: GapCopy.headline(rank: myWeeklyRank, aboveName: aboveName, classesBehind: classesBehind,
                                                minutesBehind: gapToAbove?.minutes, countedThisWeek: week.countedCount),
                     classesLeft: classesLeft, weekEnd: weekInterval.end)
    }

    // Month (calendar month, same scoring and tiebreaks as the week)
    var monthInterval: DateInterval
    var monthly: [Row]
    var myMonthlyRank: Int?
    /// Names of this month's leaders so far.
    var monthTitleHolders: [String]

    // Season (user-set date range; nil when none is set)
    var season: Season?
    /// True when `season` is the fake-data sample, not one the user set.
    var seasonIsSample: Bool
    var seasonal: [Row]
    var mySeasonRank: Int?
    /// Names of the season's title holders so far.
    var seasonTitleHolders: [String]

    /// My sessions, newest first. An upcoming class marked "Not on this week" already has a summary; it
    /// isn't recent yet.
    var recent: [SessionSummary]

    /// Best current class streak (the headline number).
    var bestCurrentStreak: ClassStreakRow? { classStreaks.max { $0.streak.current < $1.streak.current } }
    /// Best streak ever across my classes.
    var bestEverStreak: Int { classStreaks.map(\.streak.best).max() ?? 0 }

    /// - Parameters:
    ///   - inTheBet: who is in the bet now (marked on the boards).
    ///   - lost: my classes whose result was lost, and `hadBadges`: the badges I had (`Badges.afterLoss`).
    ///   - classesLeft: my classes this week that haven't ended (for the gap line).
    static func compute(me: Member, members: [Member], summaries: [SessionSummary], terms: [TermRange],
                        season: Season? = nil, seasonIsSample: Bool = false,
                        inTheBet: Set<String> = [], lost: [SessionSummary] = [], hadBadges: Set<String> = [],
                        classesLeft: Int? = nil,
                        now: Date, calendar: Calendar, recentLimit: Int = 20) -> HomeStats {
        let names = Dictionary(members.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let ids = members.map(\.id)
        let weekInterval = Scoring.weekInterval(containing: now, calendar: calendar)
        let mine = summaries.filter { $0.memberID == me.id }

        let weekly = Scoring.leaderboard(memberIDs: ids, sessions: summaries, in: weekInterval, at: now)
        let myWeekly = weekly.first { $0.memberID == me.id }
        var aboveName: String?
        if let mineEntry = myWeekly, mineEntry.rank > 1 {
            // Directly above: the last entry of the rank group just above mine.
            aboveName = weekly.last { $0.rank < mineEntry.rank }.flatMap { names[$0.memberID] }
        }

        let monthInterval = Scoring.monthInterval(containing: now, calendar: calendar)
        let monthly = Scoring.monthlyLeaderboard(memberIDs: ids, sessions: summaries,
                                                 monthContaining: now, calendar: calendar, at: now)
        let validSeason = season.flatMap { $0.isValid ? $0 : nil }
        let seasonal = validSeason.map {
            Scoring.seasonLeaderboard(memberIDs: ids, sessions: summaries, season: $0, at: now)
        } ?? []

        let labels = Dictionary(mine.map { ($0.classID, $0.classLabel) }, uniquingKeysWith: { _, b in b })
        let streaks = Streaks.classStreaks(for: me.id, sessions: summaries, at: now)
            .map { ClassStreakRow(classID: $0.key, label: labels[$0.key] ?? $0.key, streak: $0.value) }
            .sorted { ($0.streak.current, $0.label) > ($1.streak.current, $1.label) }

        let badges = Badges.afterLoss(Badges.earned(by: me.id, sessions: summaries, terms: terms, calendar: calendar, at: now,
                                                    crew: ids, joined: Badges.joined(members)),
                                      lost: lost, had: hadBadges, terms: terms, calendar: calendar, at: now)

        func rows(_ entries: [LeaderboardEntry]) -> [Row] {
            entries.map { e in
                Row(memberID: e.memberID, name: names[e.memberID] ?? e.memberID, rank: e.rank,
                    percent: e.score.attendancePercent, hours: e.score.hours, pending: e.score.pendingCount,
                    isMe: e.memberID == me.id, inTheBet: inTheBet.contains(e.memberID))
            }
        }

        return HomeStats(
            me: me, memberCount: members.count,
            weekInterval: weekInterval,
            week: Scoring.score(for: me.id, sessions: summaries, in: weekInterval, at: now),
            classStreaks: streaks,
            dayStreak: Streaks.dayStreak(for: me.id, sessions: summaries, calendar: calendar, at: now),
            badges: Array(badges.reversed()),
            weekly: rows(weekly), myWeeklyRank: myWeekly?.rank,
            aboveName: aboveName, gapToAbove: myWeekly?.gapToAbove,
            classesBehind: Motivation.classesBehindAbove(me.id, in: weekly), classesLeft: classesLeft,
            monthInterval: monthInterval, monthly: rows(monthly),
            myMonthlyRank: monthly.first { $0.memberID == me.id }?.rank,
            monthTitleHolders: Scoring.titleHolders(monthly).map { names[$0] ?? $0 },
            season: validSeason, seasonIsSample: validSeason != nil && seasonIsSample,
            seasonal: rows(seasonal),
            mySeasonRank: seasonal.first { $0.memberID == me.id }?.rank,
            seasonTitleHolders: Scoring.titleHolders(seasonal).map { names[$0] ?? $0 },
            recent: Array(mine.filter { $0.scheduledStart <= now || !$0.notOnThisWeek }.sorted { ($0.scheduledStart, $0.id) > ($1.scheduledStart, $1.id) }.prefix(recentLimit)))
    }
}
