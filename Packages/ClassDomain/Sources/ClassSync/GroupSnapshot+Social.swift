import Foundation
import ClassDomain

// MARK: - Reading (for screens)

extension GroupSnapshot {
    public func member(_ id: String) -> Member? { members.first { $0.id == id } }

    /// Members who opted out of missed-class posts (flag them on the leaderboard).
    public var optedOutMemberIDs: Set<String> { Set(members.filter(\.optedOutOfMissedPosts).map(\.id)) }

    /// This week's feed items at `now`, newest first.
    public func feedItems(at now: Date, calendar: Calendar) -> [FeedItem] {
        Feed.items(posts: posts, members: members, summaries: summaries, cancellations: cancellations,
                   proposals: proposals, at: now, calendar: calendar)
    }

    /// This week's feed rows (item, reaction bar, live comments), newest first.
    public func feed(at now: Date, calendar: Calendar) -> [FeedEntry] {
        Feed.entries(items: feedItems(at: now, calendar: calendar), reactions: reactions, comments: comments)
    }

    /// Agreement and season in force at `now`, plus upcoming and open proposals.
    public func settings(at now: Date) -> GroupSettings {
        Proposals.resolve(baselineAgreement: group.agreement, baselineSeason: group.season,
                          proposals: proposals, at: now)
    }

    public func cancellation(_ id: String) -> Cancellation? { cancellations.first { $0.id == id } }

    public func cancellationStatus(_ c: Cancellation, at now: Date) -> CancellationStatus {
        Cancellations.status(of: c, memberIDs: group.memberIDs, at: now)
    }

    public func proposal(_ id: String) -> SettingProposal? { proposals.first { $0.id == id } }
}

// MARK: - Commands (the shared reducer)

/// Every `SyncService` implementation runs commands through these methods so the rules are
/// enforced identically on every phone. Each validates, mutates the snapshot, and returns the
/// objects that changed (what a backend must write). On error nothing changes.
extension GroupSnapshot {
    /// Upserts summaries by `SessionSummary.key`, re-sorts, and re-applies cancellations.
    public mutating func upsert(_ newSummaries: [SessionSummary]) {
        var byKey = Dictionary(summaries.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
        for s in newSummaries { byKey[s.key] = s }
        summaries = Array(byKey.values)
        normalise()
    }

    /// Sorts summaries and applies cancellations. Call after loading raw data from a backend.
    public mutating func normalise() {
        summaries = Cancellations.apply(cancellations, to: summaries, memberIDs: group.memberIDs).sorted {
            ($0.scheduledStart, $0.memberID, $0.id) < ($1.scheduledStart, $1.memberID, $1.id)
        }
    }

    public mutating func addPost(_ item: FeedItem) throws {
        try requireMember(item.memberID)
        posts.removeAll { $0.id == item.id }
        posts.append(item)
    }

    /// Adds a reaction (no-op if present). Returns the reaction added, or nil.
    @discardableResult
    public mutating func react(_ emoji: String, to itemID: String, by memberID: String,
                               at now: Date, calendar: Calendar) throws -> Reaction? {
        try requireMember(memberID)
        try requireVisibleItem(itemID, at: now, calendar: calendar)
        let change = try Reactions.toggle(emoji, on: itemID, by: memberID, in: reactions, at: now)
        guard case .added(let r) = change else { return nil }
        reactions = Reactions.applying(change, to: reactions)
        return r
    }

    /// Removes a reaction (no-op if absent). Returns the reaction removed, or nil.
    @discardableResult
    public mutating func unreact(_ emoji: String, from itemID: String, by memberID: String,
                                 at now: Date) throws -> Reaction? {
        try requireMember(memberID)
        let e = try Reactions.validate(emoji: emoji)
        let id = Reaction.id(itemID: itemID, memberID: memberID, emoji: e)
        guard let r = reactions.first(where: { $0.id == id }) else { return nil }
        reactions = Reactions.applying(.removed(r), to: reactions)
        return r
    }

    /// Tap behaviour: add, or remove when already there.
    public mutating func toggleReaction(_ emoji: String, on itemID: String, by memberID: String,
                                        at now: Date, calendar: Calendar) throws -> ReactionChange {
        try requireMember(memberID)
        let change = try Reactions.toggle(emoji, on: itemID, by: memberID, in: reactions, at: now)
        if case .added = change { try requireVisibleItem(itemID, at: now, calendar: calendar) }
        reactions = Reactions.applying(change, to: reactions)
        return change
    }

    public mutating func comment(id: String, text: String, on itemID: String, by memberID: String,
                                 at now: Date, calendar: Calendar) throws -> Comment {
        try requireMember(memberID)
        try requireVisibleItem(itemID, at: now, calendar: calendar)
        let c = try Comments.make(id: id, text: text, itemID: itemID, authorID: memberID, at: now)
        comments.append(c)
        return c
    }

    public mutating func deleteComment(_ id: String, by memberID: String, at now: Date) throws -> Comment {
        try requireMember(memberID)
        let i = try commentIndex(id)
        comments[i] = try Comments.delete(comments[i], by: memberID, at: now)
        return comments[i]
    }

    public mutating func reportComment(_ id: String, by memberID: String, at now: Date) throws -> Comment {
        try requireMember(memberID)
        let i = try commentIndex(id)
        comments[i] = try Comments.report(comments[i], by: memberID, at: now)
        return comments[i]
    }

    /// Returns the new proposal first, then any it superseded.
    public mutating func propose(id: String, change: SettingProposal.Change, by memberID: String,
                                 at now: Date, calendar: Calendar) throws -> [SettingProposal] {
        let changed = try Proposals.propose(id: id, change: change, by: memberID, memberIDs: group.memberIDs,
                                            existing: proposals, at: now, calendar: calendar)
        replace(changed)
        return changed
    }

    public mutating func acceptProposal(_ id: String, by memberID: String, at now: Date,
                                        calendar: Calendar) throws -> SettingProposal {
        let p = try Proposals.accept(try proposalOrThrow(id), by: memberID, memberIDs: group.memberIDs,
                                     at: now, calendar: calendar)
        replace([p])
        return p
    }

    public mutating func declineProposal(_ id: String, by memberID: String, at now: Date) throws -> SettingProposal {
        let p = try Proposals.decline(try proposalOrThrow(id), by: memberID, memberIDs: group.memberIDs, at: now)
        replace([p])
        return p
    }

    public mutating func postCancellation(id: String, _ request: CancellationRequest, by memberID: String,
                                          at now: Date) throws -> Cancellation {
        let c = try Cancellations.post(id: id, sessionID: request.sessionID, classID: request.classID,
                                       classLabel: request.classLabel, scheduledStart: request.scheduledStart,
                                       scheduledEnd: request.scheduledEnd, note: request.note, by: memberID,
                                       memberIDs: group.memberIDs, existing: cancellations, at: now)
        cancellations.append(c)
        normalise()
        return c
    }

    public mutating func challengeCancellation(_ id: String, reason: String?, by memberID: String,
                                               at now: Date) throws -> Cancellation {
        let c = try Cancellations.challenge(try cancellationOrThrow(id), reason: reason, by: memberID,
                                            memberIDs: group.memberIDs, at: now)
        replace(c)
        return c
    }

    public mutating func voteOnCancellation(_ id: String, keep: Bool, by memberID: String,
                                            at now: Date) throws -> Cancellation {
        let c = try Cancellations.vote(on: try cancellationOrThrow(id), keepCancellation: keep, by: memberID,
                                       memberIDs: group.memberIDs, at: now)
        replace(c)
        return c
    }

    public mutating func setMissedClassPostsOptOut(_ optedOut: Bool, for memberID: String) throws -> Member {
        try requireMember(memberID)
        guard let i = members.firstIndex(where: { $0.id == memberID }) else { throw SocialError.notAMember(memberID) }
        members[i].optedOutOfMissedPosts = optedOut
        return members[i]
    }

    /// Replaces a member's profile pins (one per photo, newest first).
    public mutating func setPinnedPhotos(_ pins: [PinnedPhoto], for memberID: String) throws -> Member {
        try requireMember(memberID)
        guard let i = members.firstIndex(where: { $0.id == memberID }) else { throw SocialError.notAMember(memberID) }
        members[i].pinnedPhotos = ProfilePins.normalised(pins)
        return members[i]
    }

    // MARK: Helpers

    func requireMember(_ id: String) throws {
        guard group.memberIDs.contains(id) else { throw SocialError.notAMember(id) }
    }

    func requireVisibleItem(_ itemID: String, at now: Date, calendar: Calendar) throws {
        guard feedItems(at: now, calendar: calendar).contains(where: { $0.id == itemID }) else {
            throw SocialError.itemNotInFeed(itemID)
        }
    }

    func commentIndex(_ id: String) throws -> Int {
        guard let i = comments.firstIndex(where: { $0.id == id }) else { throw SocialError.commentNotFound(id) }
        return i
    }

    func proposalOrThrow(_ id: String) throws -> SettingProposal {
        guard let p = proposal(id) else { throw SocialError.proposalNotFound(id) }
        return p
    }

    func cancellationOrThrow(_ id: String) throws -> Cancellation {
        guard let c = cancellation(id) else { throw SocialError.cancellationNotFound(id) }
        return c
    }

    mutating func replace(_ changed: [SettingProposal]) {
        for p in changed {
            if let i = proposals.firstIndex(where: { $0.id == p.id }) { proposals[i] = p } else { proposals.append(p) }
        }
    }

    mutating func replace(_ c: Cancellation) {
        if let i = cancellations.firstIndex(where: { $0.id == c.id }) { cancellations[i] = c } else { cancellations.append(c) }
        normalise()
    }
}
