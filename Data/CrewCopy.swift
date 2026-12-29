import Foundation
import ClassDomain

/// The words on Home, Stories, the Board and Me. Pure, so `CrewCopyTests` covers them.
enum CrewCopy {
    // MARK: The gap

    /// "Jo in BIO 201"; "Jo, in class" while the class isn't known.
    static func place(_ name: String, course: String?) -> String { course.map { "\(name) in \($0)" } ?? "\(name), in class" }

    /// On a Crew card and in the list of Crews, in the Board's own numbers: "11% behind Jo", "Level with Jo".
    ///
    /// - Parameter levelWith: how many have the same % as me; more than one: "Level with Jo and 2 more".
    static func short(_ standing: CrewStanding?, name: String, levelWith: Int = 1) -> String {
        guard let standing, let theirs = standing.neighbor else { return "Just you so far" }
        switch (standing.mine.countedCount > 0, theirs.countedCount > 0) {
        case (false, false): return "No classes yet"
        case (false, true): return "No class counted for you yet"
        case (true, false): return "\(name) has no classes yet"
        case (true, true): break
        }
        let points = abs(shownPercent(standing.mine) - shownPercent(theirs))
        switch standing.gap {
        case .behind: return points == 0 ? "Just behind \(name)" : "\(points)% behind \(name)"
        case .ahead: return points == 0 ? "Just ahead of \(name)" : "\(points)% ahead of \(name)"
        case .level, nil: return "Level with \(name)" + (levelWith > 1 ? " and \(levelWith - 1) more" : "")
        }
    }

    /// On one Crew's wide card: "You’re 11% behind Jo".
    static func you(_ standing: CrewStanding?, name: String, levelWith: Int = 1) -> String {
        let text = short(standing, name: name, levelWith: levelWith)
        guard let standing, let theirs = standing.neighbor, standing.mine.countedCount > 0, theirs.countedCount > 0 else { return text }
        return "You’re \(text.prefix(1).lowercased())\(text.dropFirst())"
    }

    /// Everyone's % as shown on a board: "89%" and "100%". Those who would show the same number without being
    /// level get a decimal, so the order never looks wrong. The same for the cards and the head to head.
    static func percents(_ board: [ScoreLine]) -> [String: String] {
        var out: [String: String] = [:]
        for line in board {
            let hides = board.contains {
                $0.countedCount > 0 && line.countedCount > 0 && shownPercent($0) == shownPercent(line) && Standings.gap(line, $0) != .level
            }
            out[line.memberID] = hides ? String(format: "%.1f%%", line.attendancePercent ?? 0) : percent(line)
        }
        return out
    }

    private static func shownPercent(_ line: ScoreLine) -> Int { Int((line.attendancePercent ?? 0).rounded()) }

    /// On a friend's page, from their side: "11% ahead of you".
    static func ofYou(_ theirs: ScoreLine, mine: ScoreLine) -> String {
        guard theirs.countedCount > 0, mine.countedCount > 0 else { return theirs.countedCount > 0 ? "" : "No classes counted yet" }
        let standing = CrewStanding(rank: 1, neighbor: mine, mine: theirs, gap: Standings.gap(theirs, mine))
        return short(standing, name: "you")
    }

    // MARK: The Board

    /// Under the two photos: "ECON at 13:00 ties it", "2 left this week".
    ///
    /// - Parameters:
    ///   - nextClass: my next class this week and when it is ("at 13:00", "on Friday").
    ///   - left: my classes left this week.
    static func duelNote(_ standing: CrewStanding, nextClass: (label: String, when: String)?, left: Int) -> String {
        guard let neighbor = standing.neighbor else { return "" }
        guard standing.gap != nil else { return "Nobody has a class counted yet" }
        switch standing.gap {
        case .behind:
            guard let nextClass, let does = Standings.nextClass(for: standing.mine, against: neighbor) else { return leftNote(left) }
            return "\(nextClass.label) \(nextClass.when) \(does == .ties ? "ties it" : "puts you ahead")"
        case .ahead:
            return leftNote(left)
        case .level, nil:
            return left == 0 ? "All level" : "All level, \(left) left"
        }
    }

    static func leftNote(_ left: Int) -> String { left == 0 ? "No classes left this week" : "\(left) left this week" }

    /// Under "Jo just went one class ahead of you": the next chance, if there is one.
    static func passedNote(_ next: (label: String, when: String, does: Standings.NextClass)?, left: Int) -> String {
        if let next { return "\(next.label) \(next.when) \(next.does == .ties ? "ties it back up" : "puts you back ahead")" }
        return left == 0 ? "" : leftNote(left)
    }

    /// "at 13:00" today, "on Friday" later.
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "at \(time(date))" : "on \(weekday(date))"
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func weekday(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide)) }

    static func percent(_ line: ScoreLine) -> String {
        line.attendancePercent.map { "\(Int($0.rounded()))%" } ?? "–"
    }

    // MARK: Time

    enum AgoStyle { case long, medium, short }

    /// "4 minutes ago" / "4 min ago" / "4m".
    static func ago(_ date: Date, now: Date, style: AgoStyle) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return style == .short ? "now" : "just now" }
        if minutes < 60 {
            switch style {
            case .long: return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
            case .medium: return "\(minutes) min ago"
            case .short: return "\(minutes)m"
            }
        }
        let hours = minutes / 60
        if hours < 24 {
            switch style {
            case .long: return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
            case .medium: return "\(hours) h ago"
            case .short: return "\(hours)h"
            }
        }
        let days = hours / 24
        switch style {
        case .long: return days == 1 ? "1 day ago" : "\(days) days ago"
        case .medium: return "\(days) d ago"
        case .short: return "\(days)d"
        }
    }

    // MARK: Me

    /// "8 of 9 this week"; with a class picked "7 of 7, 4 left".
    static func week(went: Int, counted: Int, left: Int, showsLeft: Bool, hasUnknown: Bool = false, isUnread: Bool = false) -> String {
        if counted == 0, left == 0, isUnread { return "This week" }
        if showsLeft, left > 0 { return "\(went) of \(counted), \(left) left" }
        if counted == 0, hasUnknown { return "No classes counted yet" }
        if counted == 0 { return left > 0 ? "\(left) \(left == 1 ? "class" : "classes") this week" : "No classes this week" }
        return "\(went) of \(counted) this week"
    }

    /// "20 of 23 this month", "No classes in May".
    static func month(went: Int, counted: Int, isThisMonth: Bool, name: String, hasUnknown: Bool = false,
                      isUnread: Bool = false) -> String {
        if counted == 0, isUnread { return isThisMonth ? "This month" : name }
        return counted == 0 ? (isThisMonth ? "No classes counted yet" : "No classes \(hasUnknown ? "counted " : "")in \(name)")
            : "\(went) of \(counted) \(isThisMonth ? "this month" : "in \(name)")"
    }

    /// "BIO, CHEM, STAT": my courses, the busiest first as they come up in the week.
    static func courses(_ classes: [CalendarClass], limit: Int = 5) -> String {
        var names: [String] = []
        for c in classes where !c.classID.isEmpty && !names.contains(c.shortLabel) { names.append(c.shortLabel) }
        let shown = names.prefix(limit).joined(separator: ", ")
        return names.count > limit ? "\(shown) +\(names.count - limit)" : shown
    }

    /// "Your crew", or "Your crews".
    static func yourCrews(_ count: Int) -> String { count == 1 ? "Your crew" : "Your crews" }

    /// On a friend's page, what a square can't say: the note that settled a class, and why one is off.
    static func friendLine(_ c: CalendarClass, name: String, now: Date) -> String? {
        let which = "\(weekday(c.start))’s \(c.shortLabel)"
        if let note = c.note { return "\(which): \(quoted(note))" }
        guard c.mark == .off else { return nil }
        let verb = c.end > now ? "is" : "was"
        return c.isCancelled ? "\(which) \(verb) cancelled" : "\(name) changed it: \(which) \(verb) off"
    }

    // MARK: The recap on Home

    /// "Jo wins. Oscar’s on the hook". The same winners, and the same "nobody" and "everyone tied", as the
    /// recap it opens (`ReelCopy`).
    static func recapTitle(_ recap: Recap, names: [String: String], me: String?) -> String {
        func name(_ id: String) -> String { id == me ? "You" : (names[id] ?? "Someone") }
        let winners: String
        let crowned = recap.crowned.filter { $0 == me } + recap.crowned.filter { $0 != me }
        let stake = recap.stake
        if let stake, ReelCopy.everyoneTied(stake), recap.leaderboard.allSatisfy({ stake.inTheBet.contains($0.memberID) }) {
            return "Everyone tied. You’re all on the hook"
        }
        switch crowned.count {
        case 0: winners = stake?.onTheHook.isEmpty == false ? "Nobody wins the week." : "Nobody wins the week"
        case 1: winners = crowned[0] == me ? "You win." : "\(name(crowned[0])) wins."
        case 2: winners = "\(name(crowned[0])) and \(name(crowned[1])) win."
        default: winners = "\(crowned.count) of you win."
        }
        if stake?.isPerfect == true { return "\(winners) Nobody’s on the hook" }
        guard let stake, !stake.onTheHook.isEmpty else { return winners }
        let hook = stake.onTheHook
        if hook.count > 1 { return "\(winners) \(hook.count) on the hook" }
        return hook[0] == me ? "\(winners) You’re on the hook" : "\(winners) \(name(hook[0]))’s on the hook"
    }

    /// "You came 2nd · 89%". In a week nobody went there are no places, and it says what the recap says.
    static func recapSub(_ recap: Recap, me: String?) -> String {
        guard let mine = recap.leaderboard.first(where: { $0.memberID == me }), mine.score.countedCount > 0
        else { return "Tap to watch last week" }
        guard ReelCopy.someoneShowedUp(recap) else { return "A fresh week starts now" }
        return "You came \(ordinal(mine.rank)) · \(percent(mine.score))"
    }

    static func ordinal(_ n: Int) -> String {
        switch (n % 100, n % 10) {
        case (11, _), (12, _), (13, _): return "\(n)th"
        case (_, 1): return "\(n)st"
        case (_, 2): return "\(n)nd"
        case (_, 3): return "\(n)rd"
        default: return "\(n)th"
        }
    }

    /// "front row for once" as it stands on photos: “front row for once”
    static func quoted(_ caption: String) -> String { "“\(caption)”" }
}
