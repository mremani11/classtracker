import Foundation

/// Why a comment's text was refused. `message` is ready to show under the text field.
public enum CommentValidationError: Error, Sendable, Hashable {
    /// Nothing left after trimming whitespace.
    case empty
    /// More than `limit` words (emoji and punctuation-only tokens don't count).
    case tooManyWords(count: Int, limit: Int)
    /// Longer than `limit` characters (a guard against one enormous "word").
    case tooLong(characters: Int, limit: Int)
    /// Contains a link: a URL scheme (`http://`), `www.`, or a bare domain such as `foo.com`.
    case containsLink

    public var message: String {
        switch self {
        case .empty: return "Write something first."
        case .tooManyWords(let count, let limit): return "\(limit) words max (you have \(count)). Emoji are free."
        case .tooLong(_, let limit): return "Too long: \(limit) characters max."
        case .containsLink: return "No links in comments."
        }
    }
}

/// Every social rule a command can break. Thrown by the pure rule functions (`Comments`,
/// `Reactions`, `Proposals`, `Cancellations`) and so by every `SyncService` implementation,
/// which must call those functions instead of trusting the server. `message` is UI-ready.
public enum SocialError: Error, Sendable, Hashable {
    /// The acting member is not (or no longer) in the group.
    case notAMember(String)
    /// The feed item does not exist or is not in this week's feed (the feed clears weekly).
    case itemNotInFeed(String)
    /// A reaction must be exactly one emoji.
    case invalidEmoji(String)
    case invalidComment(CommentValidationError)
    /// A photo caption broke the comment text rules (10 words, no links).
    case invalidCaption(CommentValidationError)
    case commentNotFound(String)
    /// Only the author can edit or delete a comment.
    case notCommentAuthor
    /// One comment per person per post: this member already commented (id of that comment).
    case alreadyCommented(String)
    /// Only the post's author replies to comments, and system posts take no replies.
    case notPostAuthor
    /// Replies go on someone else's top-level comment, not on a reply or your own comment.
    case cannotReplyToThat
    /// One reply per comment: the post's author already replied to this one.
    case alreadyReplied(String)
    case commentDeleted
    case proposalNotFound(String)
    /// The proposal was already agreed, declined or superseded.
    case proposalClosed(String)
    case invalidAgreement(AgreementTextError)
    /// A proposed season must end after it starts.
    case invalidSeason
    /// Only people in the bet (who signed the Agreement) accept or decline its changes.
    case notInTheBet
    /// There is no Agreement to sign yet.
    case noAgreementToSign
    /// A drawn signature, but this member signed before: signatures never change.
    case alreadySigned
    /// I'm signing, but the bet my signature would be for isn't the text I saw any more.
    case betChanged
    /// I wrote and signed a first bet, but someone else is in the bet by now.
    case notTheFirstBet
    case cancellationNotFound(String)
    /// This member already posted a cancellation for that session.
    case duplicateCancellation(String)
    /// Cancellations can be posted from 7 days before a session until 24 h after it ends.
    case cancellationPostWindowClosed
    case cannotChallengeOwnCancellation
    /// Challenges are allowed only within 48 h of the cancellation post.
    case challengeWindowClosed
    case alreadyChallenged
    /// Votes need a challenge first.
    case notChallenged
    /// The member who posted the cancellation does not vote on it.
    case posterCannotVote
    /// The vote is decided or its 48 h ran out.
    case votingClosed
    /// Only a photo's author sets the badge shown on it.
    case notYourPost
    /// Only the person who posted a photo deletes it.
    case notYourPhoto
    /// At most `limit` badges are worn at once (`WornBadges.maxWorn`).
    case tooManyWornBadges(limit: Int)
    /// A worn badge must be one you earned.
    case badgeNotEarned
    /// The finger signature is still too large after thinning (`SignatureStrokes.maxEncodedBytes`).
    case signatureTooLarge
    /// The shared photo is over `PhotoBudget.maxMainBytes`.
    case photoTooLarge(bytes: Int, limit: Int)
    /// The selfie is over `PhotoBudget.maxSelfieBytes`.
    case selfieTooLarge(bytes: Int, limit: Int)
    /// A photo or selfie with no bytes.
    case emptyPhoto
    /// This Crew's snapshot doesn't have what the command needs (`GroupSnapshot.loaded`).
    case notLoaded

    public var message: String {
        switch self {
        case .notAMember: return "You're not in this group."
        case .itemNotInFeed: return "That post is gone. Photos clear every Sunday night, and people can delete their own."
        case .invalidEmoji: return "Pick one emoji."
        case .invalidComment(let e): return e.message
        case .invalidCaption(let e):
            if case .containsLink = e { return "No links in captions." }
            return e.message
        case .commentNotFound: return "That comment is gone."
        case .notCommentAuthor: return "Only the author can change a comment."
        case .alreadyCommented: return "One comment per post. You can still edit yours."
        case .notPostAuthor: return "Only the person who posted can reply."
        case .cannotReplyToThat: return "You can only reply to someone else's comment."
        case .alreadyReplied: return "You already replied to that comment."
        case .commentDeleted: return "That comment was deleted."
        case .proposalNotFound: return "That proposal is gone."
        case .proposalClosed: return "That proposal is already settled."
        case .invalidAgreement(let e): return e.message
        case .invalidSeason: return "A season must end after it starts."
        case .notInTheBet: return "Only people in the bet vote on its changes. Sign the bet first."
        case .noAgreementToSign: return "There's no bet to sign yet. Propose one first."
        case .alreadySigned: return "You already signed. Your first signature stays."
        case .betChanged: return "The bet changed, so your signature wasn't used. Read the new one before you sign."
        case .notTheFirstBet: return "Someone else's bet came first, so your signature wasn't used."
        case .cancellationNotFound: return "That cancellation is gone."
        case .duplicateCancellation: return "You already posted that cancellation."
        case .cancellationPostWindowClosed:
            return "Cancellations can be posted up to a week ahead and until 24 h after the class."
        case .cannotChallengeOwnCancellation: return "You can't challenge your own cancellation."
        case .challengeWindowClosed: return "Too late: challenges close 48 h after the post."
        case .alreadyChallenged: return "Someone already challenged this. Vote instead."
        case .notChallenged: return "Nobody challenged this cancellation."
        case .posterCannotVote: return "You posted this cancellation, so you don't vote."
        case .votingClosed: return "Voting on this cancellation is closed."
        case .notYourPost: return "Only the person who posted can put a badge on it."
        case .notYourPhoto: return "Only the person who posted a photo can delete it."
        case .tooManyWornBadges(let limit): return "Wear up to \(limit) badges."
        case .badgeNotEarned: return "You haven't earned that badge yet."
        case .signatureTooLarge: return "That signature is too long. Clear it and sign again."
        case .photoTooLarge: return "That photo is too large to share."
        case .selfieTooLarge: return "That selfie is too large to share."
        case .emptyPhoto: return "That photo is empty."
        case .notLoaded: return "This Crew is still loading. Try again in a moment."
        }
    }
}

/// Why an agreement text was refused.
public enum AgreementTextError: Error, Sendable, Hashable {
    case empty
    case tooLong(characters: Int, limit: Int)

    public var message: String {
        switch self {
        case .empty: return "The bet can't be empty."
        case .tooLong(_, let limit): return "Keep the bet under \(limit) characters."
        }
    }
}
