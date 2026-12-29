import Foundation
import ClassDomain

/// Which parts of a `GroupSnapshot` are there. A Crew that isn't on screen is only followed lightly
/// (docs/firebase.md, "Reads"), and an empty list must not be mistaken for "none".
public struct SnapshotParts: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Reactions and comments.
    public static let conversations = SnapshotParts(rawValue: 1 << 0)
    /// Proposals and signatures: the bet, the season and who is in.
    public static let bet = SnapshotParts(rawValue: 1 << 1)
    public static let all: SnapshotParts = [.conversations, .bet]
}

/// Everything a screen needs about the circle at one moment: sessions, the feed's raw
/// material, proposals and cancellations. One `observeGroup()` stream delivers it whole.
///
/// The stored fields are raw synced data. Screens read the derived views through the helpers
/// in `GroupSnapshot+Social.swift` (`feed(at:calendar:)`, `settings(at:)`,
/// `cancellationStatus(_:at:)` …), which call the pure rules in `ClassDomain`.
public struct GroupSnapshot: Codable, Sendable, Hashable {
    public var group: FriendGroup
    public var members: [Member]
    /// Every member's summaries, sorted by scheduled start, then member, then id, **with posted
    /// cancellations applied** (`Cancellations.apply`): a standing cancellation sets
    /// `isCancelled`, an overturned one clears it. Score these, not raw published ones. After `normalise()` also the
    /// classes known only by number (`SessionSummary.isUnreported`).
    public var summaries: [SessionSummary]
    /// Stored feed posts (photos). Other feed items are derived; see `Feed`.
    public var posts: [FeedItem]
    public var reactions: [Reaction]
    /// All comments, deleted ones included (as tombstones).
    public var comments: [Comment]
    public var cancellations: [Cancellation]
    /// Agreement and season proposals, all outcomes.
    public var proposals: [SettingProposal]
    /// Who signed the Agreement ("in the bet", see `Bet`), one per member. Signatures of people
    /// who left are kept but ignored.
    public var signatures: [AgreementSignature]
    /// What this snapshot has. Without `.conversations` the reactions and comments are empty because
    /// they aren't loaded; without `.bet` the same goes for proposals and signatures (`settings(at:)`
    /// then shows no bet and no season). Commands that need a missing part throw `SocialError.notLoaded`.
    public var loaded: SnapshotParts
    /// From when `summaries` is complete. Nil: all of them are there. A Crew that isn't on screen has this week's only.
    public var summariesSince: Date?
    /// False: only this phone's own copy of the list has answered, and it may be just me (I've joined and there is
    /// no connection). Then nobody can say that I'm alone.
    public var knowsMembers: Bool
    /// Up to when the server's word on members and classes is in here, when that isn't now: this phone is offline, or
    /// hasn't heard back yet. Then nobody is charged for a class without a result: it may well have arrived there.
    public var heardUntil: Date?

    public init(group: FriendGroup, members: [Member], summaries: [SessionSummary],
                posts: [FeedItem] = [], reactions: [Reaction] = [], comments: [Comment] = [],
                cancellations: [Cancellation] = [], proposals: [SettingProposal] = [],
                signatures: [AgreementSignature] = [], loaded: SnapshotParts = .all,
                summariesSince: Date? = nil, knowsMembers: Bool = true, heardUntil: Date? = nil) {
        self.group = group
        self.members = members
        self.summaries = summaries
        self.posts = posts
        self.reactions = reactions
        self.comments = comments
        self.cancellations = cancellations
        self.proposals = proposals
        self.signatures = signatures
        self.loaded = loaded
        self.summariesSince = summariesSince
        self.knowsMembers = knowsMembers
        self.heardUntil = heardUntil
    }
}

/// Metadata stored next to an in-app camera photo.
public struct PhotoMetadata: Codable, Sendable, Hashable {
    /// The session the photo was taken in (occurrence id), if any.
    public var sessionID: String?
    public var classID: String?
    public var takenAt: Date
    /// One-line caption for the feed post (≤ 10 words, no links; see `Captions`). Nil = none.
    public var caption: String?
    /// The song for the feed post. Nil = none.
    public var song: PostSong?

    public init(sessionID: String? = nil, classID: String? = nil, takenAt: Date, caption: String? = nil,
                song: PostSong? = nil) {
        self.sessionID = sessionID
        self.classID = classID
        self.takenAt = takenAt
        self.caption = caption
        self.song = song
    }

    enum CodingKeys: String, CodingKey { case sessionID, classID, takenAt, caption, song }

    /// A song that can't be read is left out: this is saved in `PendingWrites`, and a photo must not get lost
    /// over its song.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
        classID = try c.decodeIfPresent(String.self, forKey: .classID)
        takenAt = try c.decode(Date.self, forKey: .takenAt)
        caption = try c.decodeIfPresent(String.self, forKey: .caption)
        song = (try? c.decodeIfPresent(PostSong.self, forKey: .song)) ?? nil
    }
}

/// What the current member asks to cancel: one of their own sessions, past or upcoming.
public struct CancellationRequest: Codable, Sendable, Hashable {
    /// The occurrence id (`SessionSummary.id`, `meetingID:yyyyMMdd`).
    public var sessionID: String
    public var classID: String
    public var classLabel: String
    public var scheduledStart: Date
    public var scheduledEnd: Date
    public var note: String?

    public init(sessionID: String, classID: String, classLabel: String, scheduledStart: Date,
                scheduledEnd: Date, note: String? = nil) {
        self.sessionID = sessionID
        self.classID = classID
        self.classLabel = classLabel
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.note = note
    }

    /// The request for a session the phone already summarised.
    public init(session: SessionSummary, note: String? = nil) {
        self.init(sessionID: session.id, classID: session.classID, classLabel: session.classLabel,
                  scheduledStart: session.scheduledStart, scheduledEnd: session.scheduledEnd, note: note)
    }
}

public enum SyncError: Error, Sendable, Hashable {
    /// A device may only publish its own member's summaries.
    case notCurrentMember(String)
    case emptyPhoto
}

/// The one door between the phone and the circle. Screens and scoring never know which
/// implementation is plugged in: `FakeSync` now, `FirebaseSync` for the friends week,
/// `CloudKitSync` in phase 2.
///
/// Only summaries and photos leave the phone; raw location never does.
///
/// **Rules run on the client.** The backend can't be trusted to enforce them, so every
/// implementation applies each social command through the `GroupSnapshot` reducer methods
/// (`GroupSnapshot+Social.swift`), which call the pure rules in `ClassDomain`, and only then
/// writes the objects the reducer returns. Rule failures throw `SocialError`
/// (`message` is ready to show). Every command acts as `currentMember()`, at the
/// implementation's clock, in the phone's calendar (for the Monday week boundaries).
public protocol SyncService: Sendable {
    /// The member this device signs in as.
    func currentMember() async throws -> Member

    /// Upserts the current member's summaries (keyed by occurrence id).
    func publish(_ summaries: [SessionSummary]) async throws

    /// Stores an in-app camera photo, shares it to the circle feed (a `photo` post dated
    /// `metadata.takenAt`, with `metadata.caption` and `metadata.song`) and returns its photo id. An invalid caption
    /// throws `SocialError.invalidCaption` before anything is stored.
    ///
    /// `selfie`: an optional second, small picture taken with the front camera (stage 5), stored
    /// with the photo and fetched with `selfieData(_:)`. Both are checked by `PhotoBudget.check`
    /// first (main ≤ 150 000 bytes, selfie ≤ 40 000, aim for ~20 KB). `publishPhoto(_:metadata:)`
    /// is the same call without a selfie.
    func publishPhoto(_ data: Data, selfie: Data?, metadata: PhotoMetadata) async throws -> String

    /// Group state as it changes. The current state is delivered first.
    func observeGroup() async -> AsyncStream<GroupSnapshot>

    /// Deletes a photo I posted to this Crew, with its selfie and its feed post. My summary there keeps
    /// saying there is a class photo (`SessionSummary.classPhotoTaken`), so the class counts the same.
    /// Others' comments and reactions stay stored but have no post to show on. Deleted already: no-op.
    /// Someone else's throws `SocialError.notYourPhoto`.
    func deletePhoto(_ photoID: String) async throws

    // MARK: Reactions

    /// Adds my `emoji` to a feed item in this week's feed. Already there: no-op.
    func react(_ emoji: String, to itemID: String) async throws
    /// Removes my `emoji` from a feed item. Not there: no-op.
    func unreact(_ emoji: String, from itemID: String) async throws

    // MARK: Comments

    /// Posts my one comment (≤ 10 words, emoji free, no links) on an item in this week's feed.
    /// A second one throws `SocialError.alreadyCommented`, even after deleting the first.
    func comment(_ text: String, on itemID: String) async throws -> Comment
    /// Replies to a comment on my own photo post: one reply per comment.
    func reply(_ text: String, to commentID: String) async throws -> Comment
    /// Edits my own comment or reply (same text rules).
    func editComment(_ commentID: String, text: String) async throws
    /// Deletes my own comment or reply (tombstone). The slot stays used.
    func deleteComment(_ commentID: String) async throws
    /// Reports any comment. Reporting twice is a no-op.
    func reportComment(_ commentID: String) async throws

    // MARK: Agreement and season

    /// Proposes new Agreement text. Supersedes an open agreement proposal. With nobody in the bet
    /// yet it is agreed at once and I sign it (see `Bet`).
    ///
    /// `strokes`: my finger signature (stage 8: write, sign, send), stored on the signature this
    /// makes; it also signs me in when others are already in the bet. Pass it only if I haven't
    /// signed yet: afterwards it throws `SocialError.alreadySigned` and nothing is proposed.
    ///
    /// `seen`: I'm signing this as the Crew's **first** bet, and this is the text on my screen. Pass it
    /// whenever I sign, with a drawing or with my name. Then it throws and stores nothing when someone
    /// else is in the bet by now (`SocialError.notTheFirstBet`) or my signature would be for another
    /// text (`.betChanged`), so returning means my signature is on exactly this text. Nil: not checked.
    /// `proposeAgreement(_:strokes:)` and `proposeAgreement(_:)` are the same call without the rest.
    func proposeAgreement(_ text: String, strokes: SignatureStrokes?, seen: String?) async throws -> SettingProposal
    /// Proposes a group season (nil = no season). Supersedes an open season proposal.
    func proposeSeason(_ season: Season?) async throws -> SettingProposal
    /// Accepts a proposal; the last voter's acceptance agrees it (effective next Monday 00:00).
    func acceptProposal(_ proposalID: String) async throws
    /// Declines (or, for the proposer, withdraws) an open proposal.
    func declineProposal(_ proposalID: String) async throws
    /// Signs the Agreement: I'm in the bet from next Monday. Already signed: no-op without strokes,
    /// `SocialError.alreadySigned` with them (a signature never changes).
    /// `strokes`: the finger signature (stage 8), stored on my signature; nil or empty = date
    /// only. Pass `strokes.fitting()`: over `SignatureStrokes.maxEncodedBytes` throws
    /// `SocialError.signatureTooLarge`.
    /// `seen`: the text on my screen. It throws and stores nothing when my signature would be for
    /// another one (`SocialError.betChanged`; see `Bet.textToSign`) or I signed before
    /// (`.alreadySigned`), so returning means my signature is on this text. Nil: not checked.
    /// `signAgreement(strokes:)` and `signAgreement()` are the same call without the rest.
    func signAgreement(strokes: SignatureStrokes?, seen: String?) async throws

    // MARK: Cancellations

    /// Says one of my sessions was cancelled.
    func postCancellation(_ request: CancellationRequest) async throws -> Cancellation
    /// Challenges someone else's cancellation within 48 h of its post (counts as my vote to overturn).
    func challengeCancellation(_ cancellationID: String, reason: String?) async throws
    /// Votes on a challenged cancellation: `keep` true = it really was cancelled.
    func voteOnCancellation(_ cancellationID: String, keep: Bool) async throws

    // MARK: Photos and profile

    /// The bytes of a shared photo (the share variant, up to 110 KB), or nil when this service can't fetch it
    /// (unknown id, seeded fake photo, or an implementation that doesn't download yet).
    func photoData(_ photoID: String) async throws -> Data?

    /// Replaces my profile pins (`Member.pinnedPhotos`). The phone enforces the weekly pin cap.
    func setPinnedPhotos(_ pins: [PinnedPhoto]) async throws

    /// Replaces my profile picture in this Crew (`Member.profilePicture`); nil removes it. The
    /// phone makes it small (a square JPEG of about 160 px, ≤ 20 KB) and sends it to each Crew.
    func setProfilePicture(_ jpeg: Data?) async throws

    // MARK: Stages 5, 7 and 8

    /// The selfie stored with a shared photo (`publishPhoto(_:selfie:metadata:)`), or nil when it
    /// has none or this service can't fetch it.
    func selfieData(_ photoID: String) async throws -> Data?

    /// Shows `badge` on my own photo post `itemID` (`FeedItem.badge`) at `position` (nil: the
    /// default corner), or removes it (nil). Someone else's post throws `SocialError.notYourPost`; an
    /// unknown one `.itemNotInFeed`. The phone checks I earned the badge; the sync layer can't.
    /// `FirebaseSync` also takes a photo of mine older than the Crew's snapshot covers.
    /// `setPostBadge(_:on:)` is the same call without a position.
    func setPostBadge(_ badge: BadgeKind?, at position: BadgePosition?, on itemID: String) async throws

    /// Replaces the badges I wear on my picture in this Crew (`Member.wornBadges`). More than
    /// `WornBadges.maxWorn` throws `SocialError.tooManyWornBadges`; duplicates are dropped. Check
    /// `WornBadges.validate(_:earned:)` against my shelf first. The app sends it to every Crew.
    func setWornBadges(_ kinds: [BadgeKind]) async throws

    /// Withdraws my summaries with these occurrence ids (`SessionSummary.id`) from this Crew, for
    /// "Not on this week" undone before the class had a result. Unknown ids are ignored.
    func unpublish(_ summaryIDs: [String]) async throws
}

/// Defaults so an implementation can adopt the photo/profile calls later. Screens treat a nil
/// photo as "not available" and draw a placeholder; pins and pictures simply don't reach the Crew.
extension SyncService {
    public func photoData(_ photoID: String) async throws -> Data? { nil }
    public func setPinnedPhotos(_ pins: [PinnedPhoto]) async throws {}
    public func setProfilePicture(_ jpeg: Data?) async throws {}
    public func selfieData(_ photoID: String) async throws -> Data? { nil }
}

/// The calls without their optional part: no selfie, no strokes, no text to check, no position.
extension SyncService {
    public func publishPhoto(_ data: Data, metadata: PhotoMetadata) async throws -> String {
        try await publishPhoto(data, selfie: nil, metadata: metadata)
    }

    public func signAgreement() async throws {
        try await signAgreement(strokes: nil, seen: nil)
    }

    public func signAgreement(strokes: SignatureStrokes?) async throws {
        try await signAgreement(strokes: strokes, seen: nil)
    }

    public func proposeAgreement(_ text: String) async throws -> SettingProposal {
        try await proposeAgreement(text, strokes: nil, seen: nil)
    }

    public func proposeAgreement(_ text: String, strokes: SignatureStrokes?) async throws -> SettingProposal {
        try await proposeAgreement(text, strokes: strokes, seen: nil)
    }

    public func setPostBadge(_ badge: BadgeKind?, on itemID: String) async throws {
        try await setPostBadge(badge, at: nil, on: itemID)
    }
}
