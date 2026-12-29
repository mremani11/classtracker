import Foundation

/// When a photo shared with a Crew leaves the database (decision D43). Phones keep what they have: their own photos,
/// the weekly pages and the yearbooks.
///
/// A week's photos are needed until the week after it is over: that's how long its recap is there and its page
/// follows changes. There is no server, so phones do it:
/// - Each phone deletes its own photos, from a day and a half later (`mineBefore`), so that friends in every other
///   time zone have finished that week too.
/// - Whoever never opens the app again leaves theirs behind. After two weeks and a day any phone in the Crew deletes
///   those (`anyonesBefore`).
public enum PhotoCleanup {
    static let zoneSlack: TimeInterval = 36 * 3600
    /// The rules let anybody in the Crew delete a photo from this age on. A photo of a Monday morning is this old
    /// when the week after its own ends.
    public static let anyonesAge: TimeInterval = 14 * 86_400

    /// My photos taken before this can go.
    public static func mineBefore(_ now: Date, calendar: Calendar) -> Date {
        let week = Scoring.weekInterval(containing: now.addingTimeInterval(-zoneSlack), calendar: calendar)
        return Badges.previousWeek(week, calendar: calendar).start
    }

    /// Anybody's photos that reached the Crew before this can go. A day more than the rules ask: this phone's clock
    /// can be wrong.
    public static func anyonesBefore(_ now: Date) -> Date { now.addingTimeInterval(-anyonesAge - 86_400) }

    /// My photos to delete from one Crew now.
    /// - Parameters:
    ///   - done: the ids there that were deleted before.
    ///   - waiting: ids the server hasn't answered about yet.
    public static func due(_ mine: [(sharedID: String, takenAt: Date)], done: Set<String>, waiting: Set<String> = [],
                           now: Date, calendar: Calendar) -> [String] {
        let before = mineBefore(now, calendar: calendar)
        return mine.filter { $0.takenAt < before && !done.contains($0.sharedID) && !waiting.contains($0.sharedID) }
            .map { $0.sharedID }.sorted()
    }
}
