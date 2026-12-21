import Foundation

/// A feed item with what the feed row shows under it.
public struct FeedEntry: Sendable, Hashable, Identifiable {
    public var item: FeedItem
    public var reactions: [ReactionCount]
    /// Live (not deleted) comments, oldest first.
    public var comments: [Comment]

    public init(item: FeedItem, reactions: [ReactionCount], comments: [Comment]) {
        self.item = item
        self.reactions = reactions
        self.comments = comments
    }

    public var id: String { item.id }
}

/// The circle feed: which items exist, and which are shown.
///
/// - **Weekly clearing:** the feed shows only items whose `createdAt` falls in the current
///   Mon 00:00 – next Mon 00:00 week, local time (`Scoring.weekInterval`). Older items are not
///   deleted by this rule (photos stay in the private archive; sync may prune), only hidden.
/// - **Missed-class auto-post:** every counted, not-attended session (Missed, or Unverified left
///   unresolved for 24 h) of a current member yields an item, dated when it became missed
///   (scheduled end, or the 24 h deadline). On by default; members with
///   `optedOutOfMissedPosts` get none, and the leaderboard shows that flag instead.
/// - **Lost streak:** when a class streak of at least `lostStreakMinimum` attended sessions
///   (`Streaks`' counting: cancelled, test and pending sessions skipped) is broken by a
///   not-attended session, one item, dated like the missed post. Opted-out members get none
///   either, because it reveals the same miss.
/// - Cancellations and agreed proposals each yield one item; photos come from stored posts.
///
/// Pass summaries with cancellations already applied (`GroupSnapshot.summaries` are).
public enum Feed {
    /// Shortest streak whose loss is announced.
    public static let lostStreakMinimum = 3

    /// The week whose items the feed shows at `now`.
    public static func visibleWeek(at now: Date, calendar: Calendar) -> DateInterval {
        Scoring.weekInterval(containing: now, calendar: calendar)
    }

    public static func isVisible(_ item: FeedItem, at now: Date, calendar: Calendar) -> Bool {
        let week = visibleWeek(at: now, calendar: calendar)
        return week.start <= item.createdAt && item.createdAt < week.end && item.createdAt <= now
    }

    /// This week's feed at `now`, newest first (ties by id). Items dated after `now` are not
    /// shown yet.
    public static func items(posts: [FeedItem], members: [Member], summaries: [SessionSummary],
                             cancellations: [Cancellation], proposals: [SettingProposal],
                             at now: Date, calendar: Calendar) -> [FeedItem] {
        var all = posts
        all += missedClassItems(members: members, summaries: summaries, at: now)
        all += lostStreakItems(members: members, summaries: summaries, at: now)
        all += cancellations.map {
            FeedItem(id: FeedItem.cancellationID($0.id), memberID: $0.posterID, createdAt: $0.postedAt,
                     kind: .cancellation(cancellationID: $0.id))
        }
        for p in proposals where p.outcome == .agreed {
            guard let at = p.closedAt else { continue }
            switch p.subject {
            case .agreement:
                all.append(FeedItem(id: FeedItem.agreementChangedID(proposalID: p.id), memberID: p.proposerID,
                                    createdAt: at, kind: .agreementChanged(proposalID: p.id)))
            case .season:
                all.append(FeedItem(id: FeedItem.seasonChangedID(proposalID: p.id), memberID: p.proposerID,
                                    createdAt: at, kind: .seasonChanged(proposalID: p.id)))
            }
        }
        var seen = Set<String>()
        return all
            .filter { isVisible($0, at: now, calendar: calendar) && seen.insert($0.id).inserted }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// When a counted, not-attended session became missed.
    public static func missedAt(_ s: SessionSummary) -> Date {
        s.status == .missed ? s.scheduledEnd : s.unverifiedDeadline
    }

    /// Missed-class auto-posts (all weeks; `items` filters to the current one).
    public static func missedClassItems(members: [Member], summaries: [SessionSummary], at now: Date) -> [FeedItem] {
        let posting = Set(members.filter { !$0.optedOutOfMissedPosts }.map(\.id))
        return summaries.compactMap { s in
            guard posting.contains(s.memberID), s.scoringState(at: now) == .counted(attended: false) else { return nil }
            return FeedItem(id: FeedItem.missedClassID(memberID: s.memberID, sessionID: s.id),
                            memberID: s.memberID, createdAt: missedAt(s),
                            kind: .missedClass(sessionID: s.id, classID: s.classID, classLabel: s.classLabel))
        }
    }

    /// Lost-streak events (all weeks; `items` filters to the current one).
    public static func lostStreakItems(members: [Member], summaries: [SessionSummary], at now: Date,
                                       minimum: Int = lostStreakMinimum) -> [FeedItem] {
        var out: [FeedItem] = []
        for member in members where !member.optedOutOfMissedPosts {
            let byClass = Dictionary(grouping: Streaks.counted(for: member.id, sessions: summaries, at: now),
                                     by: { $0.session.classID })
            for classID in byClass.keys.sorted() {
                var run = 0
                for item in byClass[classID]! {
                    if item.attended { run += 1; continue }
                    if run >= minimum {
                        let s = item.session
                        out.append(FeedItem(id: FeedItem.lostStreakID(memberID: member.id, sessionID: s.id),
                                            memberID: member.id, createdAt: missedAt(s),
                                            kind: .lostStreak(sessionID: s.id, classID: classID,
                                                              classLabel: s.classLabel, length: run)))
                    }
                    run = 0
                }
            }
        }
        return out
    }

    /// Rows for the feed screen: each item with its reaction bar and live comments.
    public static func entries(items: [FeedItem], reactions: [Reaction], comments: [Comment]) -> [FeedEntry] {
        let commentsByItem = Dictionary(grouping: comments.filter { !$0.isDeleted }, by: \.itemID)
        return items.map { item in
            FeedEntry(item: item,
                      reactions: Reactions.counts(for: item.id, in: reactions),
                      comments: (commentsByItem[item.id] ?? []).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) })
        }
    }
}
