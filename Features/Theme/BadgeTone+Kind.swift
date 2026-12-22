import ClassDomain

extension BadgeTone {
    /// The design's badge colours (design README, "Badge colours"). Kinds the README gives no colour
    /// use the nearest one: gold for "every class" badges, blue for early ones, apricot for photos,
    /// green for the whole Crew. Teasing badges (Sleep-in Specialist) get none: they're grey.
    static func of(_ kind: BadgeKind) -> BadgeTone? {
        switch kind {
        case .perfectWeek, .tenStreak, .fullTerm, .fullMonth: return .perfectWeek
        case .earlyBird, .eightAMWarrior: return .earlyBird
        case .comeback, .photoStreak: return .comeback
        case .gettingBetter, .fullHouse: return .gettingBetter
        case .sleepInSpecialist: return nil
        }
    }
}
