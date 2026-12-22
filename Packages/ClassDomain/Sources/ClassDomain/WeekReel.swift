import Foundation

/// The weekly reel (stage 8): the best photo of each day from Monday to Friday, and what to say about
/// it. Pure. "Best" is the recap's ranking (`Recaps.topPosts`); photos nobody reacted to come after it,
/// earliest first, so a quiet day still shows its photo. Never say on screen why a photo was picked.
public enum WeekReel {
    /// Something true about the class a photo was taken in. The author's caption wins.
    public enum Fact: Sendable, Hashable {
        case caption(String)
        /// Attended right after missing this class, which was on `missedOn`.
        case comeback(missedOn: Date)
        /// This many of this class in a row, this one included (at least `streakWorthSaying`).
        case streak(Int)
        case plain
    }

    public struct Clip: Sendable, Hashable, Identifiable {
        /// 00:00 of the day.
        public var day: Date
        public var item: FeedItem
        public var fact: Fact

        public init(day: Date, item: FeedItem, fact: Fact) {
            self.day = day
            self.item = item
            self.fact = fact
        }

        public var id: String { item.id }
    }

    /// Monday to Friday.
    public static let days = 5
    public static let streakWorthSaying = 5
    /// How many people (not the author) must have laughed for "made everyone laugh".
    public static let laughsNeeded = 2
    static let laughs: Set<String> = ["😂", "🤣", "💀"]

    /// One clip per day that has a photo post, Monday first. Days without one are left out.
    public static func clips(week: DateInterval, posts: [FeedItem], reactions: [Reaction], comments: [Comment],
                             sessions: [SessionSummary], calendar: Calendar, at now: Date) -> [Clip] {
        (0..<days).compactMap { i in
            guard let day = calendar.date(byAdding: .day, value: i, to: week.start),
                  let next = calendar.date(byAdding: .day, value: 1, to: day),
                  let best = ranked(posts: posts, reactions: reactions, comments: comments,
                                    in: DateInterval(start: day, end: next)).first else { return nil }
            return Clip(day: day, item: best, fact: fact(for: best, sessions: sessions, at: now))
        }
    }

    /// Every photo post dated in `interval`: the recap's ranking, then the ones without any reaction.
    public static func ranked(posts: [FeedItem], reactions: [Reaction], comments: [Comment],
                              in interval: DateInterval) -> [FeedItem] {
        let top = Recaps.topPosts(posts: posts, reactions: reactions, comments: comments, in: interval, limit: .max)
            .map(\.item)
        var seen = Set(top.map(\.id))
        let rest = posts
            .filter { item in
                guard case .photo = item.kind else { return false }
                return interval.start <= item.createdAt && item.createdAt < interval.end && seen.insert(item.id).inserted
            }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        return top + rest
    }

    public static func fact(for item: FeedItem, sessions: [SessionSummary], at now: Date) -> Fact {
        guard case .photo(_, let sessionID, let caption) = item.kind else { return .plain }
        if let caption, !caption.isEmpty { return .caption(caption) }
        guard let sessionID,
              let session = sessions.first(where: { $0.memberID == item.memberID && $0.id == sessionID }) else { return .plain }
        let classes = Streaks.counted(for: item.memberID, sessions: sessions, at: now)
            .filter { $0.session.classID == session.classID }
        guard let index = classes.firstIndex(where: { $0.session.id == sessionID }), classes[index].attended else { return .plain }
        if index > 0, !classes[index - 1].attended {
            return .comeback(missedOn: classes[index - 1].session.scheduledStart)
        }
        let run = classes[...index].reversed().prefix { $0.attended }.count
        return run >= streakWorthSaying ? .streak(run) : .plain
    }

    /// At least `laughsNeeded` people other than the author sent a laughing emoji.
    public static func madeEveryoneLaugh(_ item: FeedItem, reactions: [Reaction]) -> Bool {
        let people = reactions.filter { $0.itemID == item.id && $0.memberID != item.memberID && laughs.contains($0.emoji) }
        return Set(people.map(\.memberID)).count >= laughsNeeded
    }

    // MARK: - The winner card

    /// How I did next to the winner, in classes and places, never in hours.
    public enum Standing: Sendable, Hashable {
        case won
        /// Missed this many more classes than the winner.
        case behind(Int)
        /// Missed no more than the winner, and still ranked lower (fewer classes, or the tiebreak).
        case place(Int)
        /// No class of mine counted, or I'm not in the Crew.
        case noClasses
    }

    public static func standing(of memberID: String?, in board: [LeaderboardEntry]) -> Standing {
        guard let memberID, let mine = board.first(where: { $0.memberID == memberID }), mine.score.countedCount > 0,
              let top = board.first else { return .noClasses }
        if mine.rank == 1 { return .won }
        let gap = (mine.score.countedCount - mine.score.attendedCount) - (top.score.countedCount - top.score.attendedCount)
        return gap > 0 ? .behind(gap) : .place(mine.rank)
    }
}
