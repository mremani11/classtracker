import Foundation
import ClassDomain

// MARK: - Reading (for screens)

extension GroupSnapshot {
    public func member(_ id: String) -> Member? { members.first { $0.id == id } }

    /// This week's feed items at `now`, newest first.
    public func feedItems(at now: Date, calendar: Calendar) -> [FeedItem] {
        Feed.items(posts: posts, cancellations: cancellations, proposals: proposals, at: now, calendar: calendar)
    }

    /// This week's feed rows (item, reaction bar, live comments), newest first.
    public func feed(at now: Date, calendar: Calendar) -> [FeedEntry] {
        Feed.entries(items: feedItems(at: now, calendar: calendar), reactions: reactions, comments: comments)
    }

    /// Agreement and season in force at `now`, plus upcoming and open proposals. Needs `.bet`
    /// (`loaded`): without it the Crew looks as if it had neither.
    public func settings(at now: Date) -> GroupSettings {
        Proposals.resolve(baselineAgreement: group.agreement, baselineSeason: group.season,
                          proposals: proposals, at: now)
    }

    public func cancellation(_ id: String) -> Cancellation? { cancellations.first { $0.id == id } }

    public func cancellationStatus(_ c: Cancellation, at now: Date) -> CancellationStatus {
        Cancellations.status(of: c, memberIDs: group.memberIDs, at: now)
    }

    public func proposal(_ id: String) -> SettingProposal? { proposals.first { $0.id == id } }

    // MARK: The bet

    public func signature(_ memberID: String) -> AgreementSignature? {
        signatures.first { $0.memberID == memberID }
    }

    /// Current members who signed the Agreement (in the bet now or from next Monday).
    public var signers: [String] { Bet.signers(signatures, memberIDs: group.memberIDs) }

    /// Who is in the bet at `now` (signed, effective, with an Agreement in force).
    public func inTheBet(at now: Date) -> [String] {
        Bet.inTheBet(signatures, memberIDs: group.memberIDs,
                     agreementInForce: !settings(at: now).agreement.text.isEmpty, at: now)
    }

    /// Whose acceptance `proposal` needs now (see `Bet.voters`).
    public func voters(for proposal: SettingProposal) -> [String] {
        Bet.voters(for: proposal.subject, proposerID: proposal.proposerID, memberIDs: group.memberIDs,
                   signatures: signatures)
    }

    /// The voters still to accept `proposal`.
    public func waitingOn(_ proposal: SettingProposal) -> [String] {
        proposal.waitingOn(memberIDs: voters(for: proposal))
    }

    /// A change to `subject` is open and waits for this member's answer.
    public func isWaiting(_ subject: SettingProposal.Subject, for memberID: String?, at now: Date) -> Bool {
        guard let memberID else { return false }
        return settings(at: now).open.contains { $0.subject == subject && waitingOn($0).contains(memberID) }
    }

    /// True when the Crew has an Agreement to sign at `now` (in force or coming Monday).
    public func hasAgreement(at now: Date) -> Bool { Bet.hasAgreement(settings(at: now)) }

    /// Whose app hadn't run for 35 days at `date`: they sit out of the bet. Nobody when this phone hasn't heard from the
    /// server since: their app may have run.
    public func away(at date: Date) -> Set<String> {
        if let heardUntil, heardUntil < date { return [] }
        return Set(members.filter { $0.due?.isAway(at: date) == true }.map(\.id))
    }

    // MARK: Recaps

    /// The weekly, monthly or season recap for the period containing `date` (a season recap
    /// covers `season`, which defaults to the season in force at `date`). Nil for a season recap
    /// with no season.
    public func recap(_ period: RecapPeriod, containing date: Date, season: Season? = nil,
                      terms: [TermRange] = [], at now: Date, calendar: Calendar) -> Recap? {
        let interval: DateInterval
        let improvement: (from: DateInterval, to: DateInterval)?
        var seasonName: String?
        switch period {
        case .week:
            interval = Scoring.weekInterval(containing: date, calendar: calendar)
            improvement = (Badges.previousWeek(interval, calendar: calendar), interval)
        case .month:
            interval = Scoring.monthInterval(containing: date, calendar: calendar)
            improvement = (Scoring.monthInterval(containing: interval.start.addingTimeInterval(-3600),
                                                 calendar: calendar), interval)
        case .season:
            guard let s = season ?? settings(at: date).season, s.isValid else { return nil }
            interval = s.interval
            seasonName = s.name
            improvement = Recaps.seasonHalves(s).map { ($0.first, $0.second) }
        }
        // The stakes as they stood at the end of the period (or now, if it isn't over).
        let stakeTime = min(now, interval.end.addingTimeInterval(-1))
        let stakeText = settings(at: stakeTime).agreement.text
        return Recaps.build(period: period, interval: interval, seasonName: seasonName,
                            memberIDs: group.memberIDs, sessions: summaries, posts: posts,
                            reactions: reactions, comments: comments, agreementText: stakeText,
                            inTheBet: inTheBet(at: stakeTime), away: away(at: stakeTime), improvement: improvement, terms: terms,
                            joined: Badges.joined(members), calendar: calendar, at: now)
    }

    /// The classes a member marked "Not on this week" (occurrence ids).
    public func notOnIDs(of memberID: String) -> Set<String> {
        Set(summaries.filter { $0.memberID == memberID && $0.notOnThisWeek }.map(\.id))
    }

    public func comment(_ id: String) -> Comment? { comments.first { $0.id == id } }

    /// The session a photo post was taken in, if its photographer published it.
    public func session(for item: FeedItem) -> SessionSummary? {
        guard case .photo(_, let sessionID?, _) = item.kind else { return nil }
        return summaries.first { $0.memberID == item.memberID && $0.id == sessionID }
    }

    /// The Verified ✓ seal on a photo post: its session has an in-class photo.
    public func hasVerifiedSeal(_ item: FeedItem) -> Bool {
        session(for: item)?.hasVerifiedSeal ?? false
    }

    /// Who may reply to comments on an item: the photographer of a photo post. System posts
    /// (cancellations, agreed changes) take no replies.
    public func postAuthor(of itemID: String) -> String? {
        guard let item = posts.first(where: { $0.id == itemID }), case .photo = item.kind else { return nil }
        return item.memberID
    }

    /// My own top-level comment on an item, deleted or not (one per person per post).
    public func myComment(on itemID: String, by memberID: String) -> Comment? {
        comments.first { $0.itemID == itemID && $0.authorID == memberID && !$0.isReply }
    }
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

    /// Works out which classes nobody reported (`DueClasses`), sorts summaries and applies cancellations. Call after
    /// loading raw data from a backend.
    public mutating func normalise() {
        summaries.removeAll(where: \.isUnreported)
        let reported = summaries, cancellations = self.cancellations, memberIDs = group.memberIDs, since = summariesSince,
            heardUntil = self.heardUntil
        summaries += members.flatMap { m in
            m.due?.unreported(by: m.id, summaries: reported, cancellations: cancellations, memberIDs: memberIDs,
                              joinedAt: m.joinedAt, since: since, heardUntil: heardUntil) ?? []
        }
        summaries = Cancellations.apply(cancellations, to: summaries, memberIDs: group.memberIDs).sorted {
            ($0.scheduledStart, $0.memberID, $0.id) < ($1.scheduledStart, $1.memberID, $1.id)
        }
    }

    /// Adds (or replaces) a stored post. A photo's caption is validated and normalised
    /// (`Captions.validate`); the post actually stored is returned.
    @discardableResult
    public mutating func addPost(_ item: FeedItem) throws -> FeedItem {
        try requireMember(item.memberID)
        var item = item
        if case .photo(let photoID, let sessionID, let caption) = item.kind {
            item.kind = .photo(photoID: photoID, sessionID: sessionID, caption: try Captions.validate(caption))
        }
        posts.removeAll { $0.id == item.id }
        posts.append(item)
        return item
    }

    /// Removes a member's own photo: its post, any pin on it, and its id from their summaries, which go on
    /// saying there is a class photo. No-op when it isn't there. Reactions and comments are left alone: they
    /// are other people's, and without the post nothing shows them.
    public mutating func deletePhoto(_ photoID: String, by memberID: String) throws {
        let itemID = FeedItem.photoID(photoID)
        if let post = posts.first(where: { $0.id == itemID }), post.memberID != memberID { throw SocialError.notYourPhoto }
        posts.removeAll { $0.id == itemID }
        for i in summaries.indices where summaries[i].memberID == memberID && summaries[i].photoID == photoID {
            summaries[i] = CrewFanout.summary(summaries[i], photoVisible: false)
        }
        for i in members.indices where members[i].id == memberID {
            members[i].pinnedPhotos.removeAll { $0.photoID == photoID }
        }
    }

    /// Adds a reaction (no-op if present). Returns the reaction added, or nil.
    @discardableResult
    public mutating func react(_ emoji: String, to itemID: String, by memberID: String,
                               at now: Date, calendar: Calendar) throws -> Reaction? {
        try requireMember(memberID)
        try requireLoaded(.conversations)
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
        try requireLoaded(.conversations)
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
        try requireLoaded(.conversations)
        let change = try Reactions.toggle(emoji, on: itemID, by: memberID, in: reactions, at: now)
        if case .added = change { try requireVisibleItem(itemID, at: now, calendar: calendar) }
        reactions = Reactions.applying(change, to: reactions)
        return change
    }

    public mutating func comment(id: String, text: String, on itemID: String, by memberID: String,
                                 at now: Date, calendar: Calendar) throws -> Comment {
        try requireMember(memberID)
        try requireLoaded(.conversations)
        try requireVisibleItem(itemID, at: now, calendar: calendar)
        let c = try Comments.make(id: id, text: text, itemID: itemID, authorID: memberID,
                                  existing: comments, at: now)
        comments.append(c)
        return c
    }

    /// The post author's one reply to a comment on their photo post (in this week's feed).
    public mutating func reply(id: String, text: String, to commentID: String, by memberID: String,
                               at now: Date, calendar: Calendar) throws -> Comment {
        try requireMember(memberID)
        try requireLoaded(.conversations)
        let parent = comments[try commentIndex(commentID)]
        try requireVisibleItem(parent.itemID, at: now, calendar: calendar)
        let r = try Comments.reply(id: id, text: text, to: parent, by: memberID,
                                   postAuthorID: postAuthor(of: parent.itemID), existing: comments, at: now)
        comments.append(r)
        return r
    }

    public mutating func editComment(_ id: String, text: String, by memberID: String, at now: Date) throws -> Comment {
        try requireMember(memberID)
        try requireLoaded(.conversations)
        let i = try commentIndex(id)
        comments[i] = try Comments.edit(comments[i], text: text, by: memberID, at: now)
        return comments[i]
    }

    public mutating func deleteComment(_ id: String, by memberID: String, at now: Date) throws -> Comment {
        try requireMember(memberID)
        try requireLoaded(.conversations)
        let i = try commentIndex(id)
        comments[i] = try Comments.delete(comments[i], by: memberID, at: now)
        return comments[i]
    }

    public mutating func reportComment(_ id: String, by memberID: String, at now: Date) throws -> Comment {
        try requireMember(memberID)
        try requireLoaded(.conversations)
        let i = try commentIndex(id)
        comments[i] = try Comments.report(comments[i], by: memberID, at: now)
        return comments[i]
    }

    /// Returns the new proposal first, then any it superseded. With nobody in the bet, an
    /// Agreement proposal is agreed at once and the proposer signs it (`Bet` rule 5): check
    /// `signature(memberID)` for a new signature to write.
    ///
    /// `strokes`: the proposer's finger signature, for an Agreement they haven't signed yet. It goes
    /// on that first signature; when others are in the bet already, it signs the proposer in as well
    /// (so they are a voter too). Signed before: throws `SocialError.alreadySigned`.
    ///
    /// `seen`: the proposer is signing the Crew's **first** bet, and this is the text on their screen.
    /// Pass it whenever they sign, with a drawing or without. If someone else is in the bet by now it
    /// throws `SocialError.notTheFirstBet`, and `.betChanged` if the signature would be for another text.
    @discardableResult
    public mutating func propose(id: String, change: SettingProposal.Change, by memberID: String,
                                 strokes: SignatureStrokes? = nil, seen: String? = nil, at now: Date,
                                 calendar: Calendar) throws -> [SettingProposal] {
        // On a copy: a refused proposal must not leave a signature behind.
        var next = self
        let changed = try next.signAndPropose(id: id, change: change, by: memberID, strokes: strokes,
                                              seen: seen, at: now, calendar: calendar)
        self = next
        return changed
    }

    private mutating func signAndPropose(id: String, change: SettingProposal.Change, by memberID: String,
                                         strokes: SignatureStrokes?, seen: String?, at now: Date,
                                         calendar: Calendar) throws -> [SettingProposal] {
        try requireLoaded(.bet)
        if let seen, case .agreement(let text) = change {
            if signature(memberID) != nil { throw SocialError.alreadySigned }
            guard signers.isEmpty else { throw SocialError.notTheFirstBet }
            guard Bet.isSameText(text, seen) else { throw SocialError.betChanged }
        }
        let drawn = change.subject == .agreement ? strokes.flatMap { $0.isEmpty ? nil : $0 } : nil
        if drawn != nil {
            if signature(memberID) != nil { throw SocialError.alreadySigned }
            if !signers.isEmpty { try signAgreement(by: memberID, strokes: drawn, at: now, calendar: calendar) }
        }
        let voters = Bet.voters(for: change.subject, proposerID: memberID, memberIDs: group.memberIDs,
                                signatures: signatures)
        let changed = try Proposals.propose(id: id, change: change, by: memberID, memberIDs: group.memberIDs,
                                            voters: voters, existing: proposals, at: now, calendar: calendar)
        replace(changed)
        if change.subject == .agreement, signers.isEmpty, changed[0].outcome == .agreed {
            try signAgreement(by: memberID, strokes: drawn, seen: seen, at: now, calendar: calendar)
        }
        return changed
    }

    public mutating func acceptProposal(_ id: String, by memberID: String, at now: Date,
                                        calendar: Calendar) throws -> SettingProposal {
        try requireLoaded(.bet)
        let proposal = try proposalOrThrow(id)
        let p = try Proposals.accept(proposal, by: memberID, memberIDs: group.memberIDs,
                                     voters: voters(for: proposal), at: now, calendar: calendar)
        replace([p])
        return p
    }

    public mutating func declineProposal(_ id: String, by memberID: String, at now: Date) throws -> SettingProposal {
        try requireLoaded(.bet)
        let proposal = try proposalOrThrow(id)
        let p = try Proposals.decline(proposal, by: memberID, memberIDs: group.memberIDs,
                                      voters: voters(for: proposal), at: now)
        replace([p])
        return p
    }

    /// Signs the Agreement. Returns the new signature, or nil when already signed (with a drawing it
    /// throws `SocialError.alreadySigned`).
    ///
    /// `seen`: the text on the signer's screen. If the signature would be for another one
    /// (`Bet.textToSign`) it throws `SocialError.betChanged`; signed before throws `.alreadySigned`,
    /// also without a drawing. Nil: not checked.
    @discardableResult
    public mutating func signAgreement(by memberID: String, strokes: SignatureStrokes? = nil, seen: String? = nil,
                                       at now: Date, calendar: Calendar) throws -> AgreementSignature? {
        try requireLoaded(.bet)
        let settings = settings(at: now)
        if let seen {
            if signature(memberID) != nil { throw SocialError.alreadySigned }
            if let text = Bet.textToSign(settings), !Bet.isSameText(text, seen) { throw SocialError.betChanged }
        }
        guard let s = try Bet.sign(by: memberID, memberIDs: group.memberIDs, existing: signatures,
                                   settings: settings, strokes: strokes, at: now,
                                   calendar: calendar) else { return nil }
        signatures.append(s)
        return s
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

    /// Replaces a member's profile pins (one per photo, newest first).
    public mutating func setPinnedPhotos(_ pins: [PinnedPhoto], for memberID: String) throws -> Member {
        try requireMember(memberID)
        guard let i = members.firstIndex(where: { $0.id == memberID }) else { throw SocialError.notAMember(memberID) }
        members[i].pinnedPhotos = ProfilePins.normalised(pins)
        return members[i]
    }

    /// Replaces (nil: removes) a member's profile picture.
    public mutating func setProfilePicture(_ jpeg: Data?, for memberID: String) throws -> Member {
        try requireMember(memberID)
        guard let i = members.firstIndex(where: { $0.id == memberID }) else { throw SocialError.notAMember(memberID) }
        members[i].profilePicture = jpeg
        return members[i]
    }

    /// Shows `badge` on a member's own stored photo post at `position` (nil: the default corner); a
    /// nil badge removes both. Returns the post.
    @discardableResult
    public mutating func setPostBadge(_ badge: BadgeKind?, at position: BadgePosition? = nil, on itemID: String,
                                      by memberID: String) throws -> FeedItem {
        try requireMember(memberID)
        guard let i = posts.firstIndex(where: { $0.id == itemID }) else { throw SocialError.itemNotInFeed(itemID) }
        guard posts[i].memberID == memberID, case .photo = posts[i].kind else { throw SocialError.notYourPost }
        posts[i].badge = badge
        posts[i].badgePosition = badge == nil ? nil : position
        return posts[i]
    }

    /// Replaces the badges a member wears (count and duplicates checked by `WornBadges.validate`).
    @discardableResult
    public mutating func setWornBadges(_ kinds: [BadgeKind], for memberID: String) throws -> Member {
        try requireMember(memberID)
        let worn = try WornBadges.validate(kinds)
        guard let i = members.firstIndex(where: { $0.id == memberID }) else { throw SocialError.notAMember(memberID) }
        members[i].wornBadges = worn
        return members[i]
    }

    /// Removes a member's summaries with these occurrence ids. Returns the keys removed.
    @discardableResult
    public mutating func removeSummaries(_ summaryIDs: [String], of memberID: String) -> [String] {
        let ids = Set(summaryIDs)
        let gone = summaries.filter { $0.memberID == memberID && ids.contains($0.id) }.map(\.key)
        summaries.removeAll { $0.memberID == memberID && ids.contains($0.id) }
        normalise()
        return gone
    }

    /// Leaving, quietly: the member is gone, and so are their sessions and photo posts from what
    /// this Crew shows (backends keep the stored docs, like Firestore; snapshots show current
    /// members only). No feed item marks it.
    public mutating func removeMember(_ memberID: String) {
        members.removeAll { $0.id == memberID }
        group.memberIDs.removeAll { $0 == memberID }
        summaries.removeAll { $0.memberID == memberID }
        posts.removeAll { $0.memberID == memberID }
        normalise()
    }

    // MARK: Helpers

    func requireMember(_ id: String) throws {
        guard group.memberIDs.contains(id) else { throw SocialError.notAMember(id) }
    }

    /// Commands never run on a snapshot that lacks what they check (`loaded`).
    func requireLoaded(_ parts: SnapshotParts) throws {
        guard loaded.isSuperset(of: parts) else { throw SocialError.notLoaded }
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
