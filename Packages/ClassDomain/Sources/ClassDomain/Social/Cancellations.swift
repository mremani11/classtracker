import Foundation

/// A member says one of their sessions was cancelled (the class didn't happen).
///
/// It applies to the poster's own session only (`posterID` + `sessionID`, i.e.
/// `SessionSummary.key`): timetables are per phone, so class ids are not shared across
/// members. Friends in the same class post their own cancellation.
public struct Cancellation: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var posterID: String
    /// The poster's occurrence id (`SessionSummary.id`). The session may not have a summary yet
    /// (a class cancelled ahead of time).
    public var sessionID: String
    public var classID: String
    public var classLabel: String
    public var scheduledStart: Date
    public var scheduledEnd: Date
    public var postedAt: Date
    /// Optional explanation ("prof emailed"), validated like a comment.
    public var note: String?
    public var challenge: Challenge?

    public init(id: String, posterID: String, sessionID: String, classID: String, classLabel: String,
                scheduledStart: Date, scheduledEnd: Date, postedAt: Date, note: String? = nil,
                challenge: Challenge? = nil) {
        self.id = id
        self.posterID = posterID
        self.sessionID = sessionID
        self.classID = classID
        self.classLabel = classLabel
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.postedAt = postedAt
        self.note = note
        self.challenge = challenge
    }

    /// `SessionSummary.key` of the session it cancels.
    public var sessionKey: String { "\(posterID)|\(sessionID)" }

    public struct Challenge: Codable, Sendable, Hashable {
        public var challengerID: String
        public var challengedAt: Date
        /// Optional, validated like a comment.
        public var reason: String?
        /// One per voter (a later vote by the same member replaces the earlier one).
        /// The challenger's vote to overturn is recorded with the challenge.
        public var votes: [Vote]

        public init(challengerID: String, challengedAt: Date, reason: String? = nil, votes: [Vote] = []) {
            self.challengerID = challengerID
            self.challengedAt = challengedAt
            self.reason = reason
            self.votes = votes
        }
    }

    public struct Vote: Codable, Sendable, Hashable {
        public var memberID: String
        /// true = "it really was cancelled" (keep it); false = overturn it.
        public var keepCancellation: Bool
        public var votedAt: Date

        public init(memberID: String, keepCancellation: Bool, votedAt: Date) {
            self.memberID = memberID
            self.keepCancellation = keepCancellation
            self.votedAt = votedAt
        }
    }
}

/// Where a vote stands.
public struct VoteTally: Sendable, Hashable {
    /// Members who may vote: everyone in the group except the poster.
    public var eligible: Int
    public var keep: Int
    public var overturn: Int
    /// Voting closes at this instant (48 h after the challenge) unless decided earlier.
    public var deadline: Date

    public init(eligible: Int, keep: Int, overturn: Int, deadline: Date) {
        self.eligible = eligible
        self.keep = keep
        self.overturn = overturn
        self.deadline = deadline
    }

    /// Overturn votes needed: a strict majority of eligible voters.
    public var overturnNeeded: Int { eligible / 2 + 1 }
    /// Overturned: a strict majority of eligible voters voted to overturn.
    public var isOverturned: Bool { overturn * 2 > eligible }
    /// Kept for sure: even if everyone left voted to overturn, there would be no strict majority.
    public var isKeptForSure: Bool { (eligible - keep) * 2 <= eligible }
    public var isDecided: Bool { isOverturned || isKeptForSure }
}

public enum CancellationStatus: Sendable, Hashable {
    /// Not challenged, and still challengeable until `challengeDeadline`.
    case challengeable(challengeDeadline: Date)
    /// Challenged; the vote is open. The cancellation stands meanwhile.
    case voting(VoteTally)
    /// Final: never challenged in time, or the vote kept it (ties and abstentions keep it).
    case stands
    /// Final: a majority voted it down. The session counts again.
    case overturned

    /// Everything but an overturned cancellation excludes the session from scoring.
    public var excludesSession: Bool { self != .overturned }
    public var isFinal: Bool {
        switch self {
        case .stands, .overturned: return true
        case .challengeable, .voting: return false
        }
    }
}

/// Cancellation rules.
///
/// - **Posting:** a member posts for their own session, from 7 days before its scheduled start
///   until 24 h after its scheduled end; once per session.
/// - **Challenge:** anyone in the group except the poster, once, within 48 h of the post
///   (`postedAt ≤ t < postedAt + 48 h`). The challenge counts as the challenger's vote to overturn.
/// - **Vote:** every member except the poster may vote (and change their vote) until the vote
///   is decided or 48 h after the challenge, whichever comes first.
/// - **Majority:** overturned only when a strict majority of *eligible voters* (members minus
///   the poster) voted to overturn. Ties and abstentions keep the cancellation, and so does a
///   vote that runs out of time. Votes cast after the deadline are ignored.
/// - **Scoring:** a cancellation that has not been overturned excludes the session (including
///   while it is challengeable or being voted on); `apply(_:to:memberIDs:)` writes that into
///   `SessionSummary.isCancelled`, which `Scoring`, `Streaks` and `Badges` already honour.
public enum Cancellations {
    public static let challengeWindow: TimeInterval = 48 * 3600
    public static let votingWindow: TimeInterval = 48 * 3600
    public static let postAheadWindow: TimeInterval = 7 * 86_400
    public static let postAfterWindow: TimeInterval = 24 * 3600

    /// A new cancellation of the poster's session.
    public static func post(id: String, sessionID: String, classID: String, classLabel: String,
                            scheduledStart: Date, scheduledEnd: Date, note: String?,
                            by memberID: String, memberIDs: [String], existing: [Cancellation],
                            at now: Date) throws -> Cancellation {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        guard now >= scheduledStart.addingTimeInterval(-postAheadWindow),
              now <= scheduledEnd.addingTimeInterval(postAfterWindow) else {
            throw SocialError.cancellationPostWindowClosed
        }
        guard !existing.contains(where: { $0.posterID == memberID && $0.sessionID == sessionID }) else {
            throw SocialError.duplicateCancellation(sessionID)
        }
        return Cancellation(id: id, posterID: memberID, sessionID: sessionID, classID: classID,
                            classLabel: classLabel, scheduledStart: scheduledStart, scheduledEnd: scheduledEnd,
                            postedAt: now, note: try optionalText(note))
    }

    public static func challenge(_ c: Cancellation, reason: String?, by memberID: String,
                                 memberIDs: [String], at now: Date) throws -> Cancellation {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        guard memberID != c.posterID else { throw SocialError.cannotChallengeOwnCancellation }
        guard c.challenge == nil else { throw SocialError.alreadyChallenged }
        guard now >= c.postedAt, now < c.postedAt.addingTimeInterval(challengeWindow) else {
            throw SocialError.challengeWindowClosed
        }
        var out = c
        out.challenge = .init(challengerID: memberID, challengedAt: now, reason: try optionalText(reason),
                              votes: [.init(memberID: memberID, keepCancellation: false, votedAt: now)])
        return out
    }

    public static func vote(on c: Cancellation, keepCancellation: Bool, by memberID: String,
                            memberIDs: [String], at now: Date) throws -> Cancellation {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        guard memberID != c.posterID else { throw SocialError.posterCannotVote }
        guard c.challenge != nil else { throw SocialError.notChallenged }
        guard case .voting = status(of: c, memberIDs: memberIDs, at: now) else { throw SocialError.votingClosed }
        var out = c
        out.challenge!.votes.removeAll { $0.memberID == memberID }
        out.challenge!.votes.append(.init(memberID: memberID, keepCancellation: keepCancellation, votedAt: now))
        return out
    }

    /// The tally of a challenged cancellation: only current members other than the poster,
    /// only votes cast before the deadline, the latest vote per member.
    public static func tally(of c: Cancellation, memberIDs: [String]) -> VoteTally? {
        guard let ch = c.challenge else { return nil }
        let deadline = ch.challengedAt.addingTimeInterval(votingWindow)
        let voters = Set(memberIDs).subtracting([c.posterID])
        var latest: [String: Cancellation.Vote] = [:]
        for v in ch.votes where voters.contains(v.memberID) && v.votedAt < deadline {
            if let prev = latest[v.memberID], prev.votedAt > v.votedAt { continue }
            latest[v.memberID] = v
        }
        let keep = latest.values.filter(\.keepCancellation).count
        return VoteTally(eligible: voters.count, keep: keep, overturn: latest.count - keep, deadline: deadline)
    }

    public static func status(of c: Cancellation, memberIDs: [String], at now: Date) -> CancellationStatus {
        guard let t = tally(of: c, memberIDs: memberIDs) else {
            let deadline = c.postedAt.addingTimeInterval(challengeWindow)
            return now < deadline ? .challengeable(challengeDeadline: deadline) : .stands
        }
        if t.isOverturned { return .overturned }
        if t.isKeptForSure || now >= t.deadline { return .stands }
        return .voting(t)
    }

    /// Writes cancellations into the summaries: the session of a cancellation that has not been
    /// overturned gets `isCancelled = true`; an overturned one gets `isCancelled = false`.
    /// Sessions without a posted cancellation are left as published. Idempotent, and it does
    /// not depend on the time: overturning only ever happens through votes.
    public static func apply(_ cancellations: [Cancellation], to summaries: [SessionSummary],
                             memberIDs: [String]) -> [SessionSummary] {
        guard !cancellations.isEmpty else { return summaries }
        var excluded: [String: Bool] = [:]
        for c in cancellations {
            let overturned = tally(of: c, memberIDs: memberIDs)?.isOverturned ?? false
            excluded[c.sessionKey] = (excluded[c.sessionKey] ?? false) || !overturned
        }
        return summaries.map { s in
            guard let cancel = excluded[s.key] else { return s }
            var out = s
            out.isCancelled = cancel
            return out
        }
    }

    static func optionalText(_ text: String?) throws -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do { return try Comments.validate(text) } catch let e as CommentValidationError {
            throw SocialError.invalidComment(e)
        }
    }
}
