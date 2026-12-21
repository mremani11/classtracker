import Foundation

/// One top-level comment with the post author's reply to it, if any.
public struct CommentThread: Sendable, Hashable, Identifiable {
    public var comment: Comment
    /// The post author's one reply (`Comment.replyToID == comment.id`), live only.
    public var reply: Comment?

    public init(comment: Comment, reply: Comment? = nil) {
        self.comment = comment
        self.reply = reply
    }

    public var id: String { comment.id }
}

/// A feed item with what the feed row shows under it.
public struct FeedEntry: Sendable, Hashable, Identifiable {
    public var item: FeedItem
    public var reactions: [ReactionCount]
    /// Live (not deleted) top-level comments, oldest first, each with the author's live reply.
    /// A reply whose comment was deleted is hidden with it.
    public var threads: [CommentThread]

    public init(item: FeedItem, reactions: [ReactionCount], threads: [CommentThread]) {
        self.item = item
        self.reactions = reactions
        self.threads = threads
    }

    public var id: String { item.id }

    /// Live top-level comments, oldest first.
    public var comments: [Comment] { threads.map(\.comment) }
    /// Comments plus replies shown.
    public var messageCount: Int { threads.reduce(0) { $0 + 1 + ($1.reply == nil ? 0 : 1) } }
}

/// The circle feed: which items exist, and which are shown.
///
/// - **Weekly clearing:** the feed shows only items whose `createdAt` falls in the current
///   Mon 00:00 – next Mon 00:00 week, local time (`Scoring.weekInterval`). Older items are not
///   deleted by this rule (photos stay in the private archive; sync may prune), only hidden.
/// - **Missed classes are not posted.** The board shows them; the feed never does. (Lost
///   streaks aren't posted either: a streak only ends with a miss.)
/// - Cancellations and agreed proposals each yield one item; photos come from stored posts.
///
/// Pass summaries with cancellations already applied (`GroupSnapshot.summaries` are).
public enum Feed {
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
    public static func items(posts: [FeedItem], cancellations: [Cancellation], proposals: [SettingProposal],
                             at now: Date, calendar: Calendar) -> [FeedItem] {
        var all = posts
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

    /// Rows for the feed screen: each item with its reaction bar and comment threads.
    public static func entries(items: [FeedItem], reactions: [Reaction], comments: [Comment]) -> [FeedEntry] {
        let live = comments.filter { !$0.isDeleted }
        let order: (Comment, Comment) -> Bool = { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        let topByItem = Dictionary(grouping: live.filter { !$0.isReply }, by: \.itemID)
        // One reply per comment; should two ever arrive (a race), the oldest wins on every phone.
        var replyByParent: [String: Comment] = [:]
        for r in live.filter(\.isReply).sorted(by: order) {
            if let parent = r.replyToID, replyByParent[parent] == nil { replyByParent[parent] = r }
        }
        return items.map { item in
            let threads = (topByItem[item.id] ?? []).sorted(by: order).map {
                CommentThread(comment: $0, reply: replyByParent[$0.id].flatMap { $0.itemID == item.id ? $0 : nil })
            }
            return FeedEntry(item: item, reactions: Reactions.counts(for: item.id, in: reactions), threads: threads)
        }
    }
}
