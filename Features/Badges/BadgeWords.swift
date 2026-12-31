import Foundation
import ClassDomain

/// The words on the badge shelf and the new-badge moment. Pure, tested. The rules are in `Badges`; each
/// line says what the rule really asks.
enum BadgeWords {
    static func title(_ kind: BadgeKind) -> String {
        kind == .gettingBetter ? "Getting better" : BadgeCopy.title(kind)
    }

    /// On a badge: "15×". Nil for one earned once (or one whose count isn't known): no clutter.
    static func count(_ times: Int) -> String? { times > 1 ? "\(times)×" : nil }

    /// "Perfect week, 15 times", as VoiceOver says it.
    static func spoken(_ kind: BadgeKind, times: Int) -> String {
        times > 1 ? "\(title(kind)), \(times) times" : title(kind)
    }

    /// Under an earned badge: "New today", "3 times", "Once". One I wear that isn't on this Crew's shelf can be from
    /// another Crew or not count any more; the phone can't tell which, so it doesn't say.
    static func note(_ row: BadgeShelf.Earned, now: Date, calendar: Calendar) -> String {
        guard let latest = row.latest, row.times > 0 else { return "Worn now" }
        if calendar.isDate(latest.earnedAt, inSameDayAs: now) { return "New today" }
        return row.times == 1 ? "Once" : "\(row.times) times"
    }

    /// Above the one badge I'm closest to. Without a step made yet it isn't near.
    static func next(_ goal: BadgeShelf.Goal) -> String {
        switch goal.progress {
        case .classes(let done, _)?, .inClass(_, let done, _)?: return done > 0 ? "Nearly there" : "Next one"
        case .nextMonth?, nil: return "Next one"
        }
    }

    /// The small card for badges I had already: "Perfect week again", "That’s 15×".
    static func again(_ badges: [BadgeShelf.Again]) -> (title: String, detail: String, spoken: String) {
        let names = badges.map { spoken($0.badge.kind, times: $0.times) }.joined(separator: ". ")
        if badges.count == 1, let one = badges.first {
            return ("\(title(one.badge.kind)) again", "That’s \(one.times)×", "Earned again: \(names)")
        }
        // A name and its count stay on one line.
        let pairs = badges.map { "\(title($0.badge.kind)) \($0.times)×".replacingOccurrences(of: " ", with: "\u{00A0}") }
        return ("Earned again", pairs.joined(separator: ", "), "Earned again: \(names)")
    }

    /// Under a badge still to get: how far along, or what it takes.
    static func goal(_ goal: BadgeShelf.Goal, now: Date, calendar: Calendar) -> String {
        switch goal.progress {
        case .classes(let done, let of)?:
            return goal.kind == .fullMonth ? "\(done) of \(of) classes this month" : "\(done) of \(of) classes"
        case .inClass(let label, let done, let of)?:
            return "\(done) of \(of) in \(label)"
        case .nextMonth?:
            let next = Scoring.monthInterval(containing: now, calendar: calendar).end
            return "Starts again in \(next.formatted(.dateTime.month(.wide)))"
        case nil:
            return toGet(goal.kind)
        }
    }

    static func toGet(_ kind: BadgeKind) -> String {
        switch kind {
        case .perfectWeek: return "Every one of your classes, all week"
        case .earlyBird: return "Every class before 9:00, for a week"
        case .comeback: return "A perfect week right after a rough one"
        case .gettingBetter: return "The Crew’s biggest jump in a week"
        case .fullMonth: return "Every class for a whole month"
        case .photoStreak: return "A photo in 10 classes in a row"
        case .fullHouse: return "A day when everyone with class made it"
        case .tenStreak: return "10 in a row in one class"
        case .eightAMWarrior: return "Every class before 9:00, for a month"
        case .fullTerm: return "Every session of a class, all term"
        case .sleepInSpecialist: return "Three early classes slept through"
        }
    }

    /// The big moment: what it's for.
    static func moment(_ badge: ClassDomain.Badge) -> String {
        switch badge.kind {
        case .perfectWeek: return "Every one of your classes, all week."
        case .earlyBird: return "Every class before 9:00, all week."
        case .comeback: return "A rough week, then a perfect one."
        case .gettingBetter: return "The Crew’s biggest jump this week."
        case .fullMonth: return "Every class for a whole month."
        case .photoStreak: return "A photo in 10 classes in a row."
        case .fullHouse: return "Everyone in the Crew who had class made it."
        case .tenStreak: return "10 \(badge.classLabel) classes in a row."
        case .eightAMWarrior: return "Every class before 9:00, all month."
        case .fullTerm: return "Every \(badge.classLabel) class, all term."
        case .sleepInSpecialist: return "Three early classes slept through."
        }
    }

    /// "Only you and Jo have this one." `others`: names of the other Crew members who have it.
    static func rarity(others: [String], crewSize: Int) -> String? {
        guard crewSize > 1 else { return nil }
        switch others.count {
        case 0: return "Only you have this one."
        case 1: return "Only you and \(others[0]) have this one."
        case 2: return "Only you, \(others[0]) and \(others[1]) have this one."
        default:
            return others.count + 1 == crewSize ? "The whole Crew has this one." : "\(ReelCopy.list(others)) have it too."
        }
    }
}
