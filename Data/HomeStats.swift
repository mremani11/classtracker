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

    // Year
    var yearRange: DateInterval
    var yearly: [Row]
    var myYearlyRank: Int?
    var yearTitleHolders: [String]

    /// My sessions, newest first.
    var recent: [SessionSummary]

    /// Best current class streak (the headline number).
    var bestCurrentStreak: ClassStreakRow? { classStreaks.max { $0.streak.current < $1.streak.current } }
    /// Best streak ever across my classes.
    var bestEverStreak: Int { classStreaks.map(\.streak.best).max() ?? 0 }

    static func compute(me: Member, members: [Member], summaries: [SessionSummary], terms: [TermRange],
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

        let yearRange = academicYear(containing: now, calendar: calendar)
        let yearly = Scoring.yearlyLeaderboard(memberIDs: ids, sessions: summaries, range: yearRange, at: now)

        let labels = Dictionary(mine.map { ($0.classID, $0.classLabel) }, uniquingKeysWith: { _, b in b })
        let streaks = Streaks.classStreaks(for: me.id, sessions: summaries, at: now)
            .map { ClassStreakRow(classID: $0.key, label: labels[$0.key] ?? $0.key, streak: $0.value) }
            .sorted { ($0.streak.current, $0.label) > ($1.streak.current, $1.label) }

        func rows(_ entries: [LeaderboardEntry]) -> [Row] {
            entries.map { e in
                Row(memberID: e.memberID, name: names[e.memberID] ?? e.memberID, rank: e.rank,
                    percent: e.score.attendancePercent, hours: e.score.hours, pending: e.score.pendingCount,
                    isMe: e.memberID == me.id)
            }
        }

        return HomeStats(
            me: me, memberCount: members.count,
            weekInterval: weekInterval,
            week: Scoring.score(for: me.id, sessions: summaries, in: weekInterval, at: now),
            classStreaks: streaks,
            dayStreak: Streaks.dayStreak(for: me.id, sessions: summaries, calendar: calendar, at: now),
            badges: Array(Badges.earned(by: me.id, sessions: summaries, terms: terms, calendar: calendar, at: now).reversed()),
            weekly: rows(weekly), myWeeklyRank: myWeekly?.rank,
            aboveName: aboveName, gapToAbove: myWeekly?.gapToAbove,
            yearRange: yearRange, yearly: rows(yearly),
            myYearlyRank: yearly.first { $0.memberID == me.id }?.rank,
            yearTitleHolders: Scoring.titleHolders(yearly).map { names[$0] ?? $0 },
            recent: Array(mine.sorted { ($0.scheduledStart, $0.id) > ($1.scheduledStart, $1.id) }.prefix(recentLimit)))
    }

    /// Academic year: 1 August to the next 1 August.
    static func academicYear(containing date: Date, calendar: Calendar) -> DateInterval {
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let startYear = month >= 8 ? year : year - 1
        let start = calendar.date(from: DateComponents(year: startYear, month: 8, day: 1)) ?? date
        let end = calendar.date(from: DateComponents(year: startYear + 1, month: 8, day: 1)) ?? date
        return DateInterval(start: start, end: end)
    }
}
