import Foundation

/// One entry in the circle feed.
///
/// Only photo posts are stored (`GroupSnapshot.posts`). Every other kind is **derived** from
/// synced data by `Feed.items(...)`, with ids built from the source object, so every phone
/// computes the same items and ids (and reactions/comments attach to the same id):
///
/// | kind | id | source |
/// | --- | --- | --- |
/// | `photo` | `photo:<photoID>` | stored post |
/// | `cancellation` | `cancellation:<cancellationID>` | a posted `Cancellation` |
/// | `agreementChanged` | `agreement:<proposalID>` | an agreed agreement proposal |
/// | `seasonChanged` | `season:<proposalID>` | an agreed season proposal |
///
/// **Missed classes are never posted** (nor lost streaks, which only ever announced a miss).
/// Older builds derived `missedClass` and `lostStreak` items; they were never stored, and an
/// encoded one now decodes as `.unknown`, which screens skip.
public struct FeedItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// Who the item is about: the photographer, the poster of a cancellation, the proposer of an
    /// agreed change.
    public var memberID: String
    /// When the item entered the feed. Decides which week it belongs to (weekly clearing).
    public var createdAt: Date
    public var kind: Kind
    /// A badge the author chose to show on their own photo post (stage 8), set after posting
    /// (`GroupSnapshot.setPostBadge`). Nil on everything else and on older posts.
    public var badge: BadgeKind?
    /// Where the author dragged that badge; nil = the default corner. Draw with `shownBadgePosition`.
    public var badgePosition: BadgePosition?
    /// The song the author chose for their photo post, when posting; it never changes. Nil on everything else,
    /// on older posts and when what is stored makes no sense.
    public var song: PostSong?

    /// Where to draw `badge`: the author's spot, else the default corner.
    public var shownBadgePosition: BadgePosition { badgePosition ?? .defaultCorner }

    public init(id: String, memberID: String, createdAt: Date, kind: Kind, badge: BadgeKind? = nil,
                badgePosition: BadgePosition? = nil, song: PostSong? = nil) {
        self.id = id
        self.memberID = memberID
        self.createdAt = createdAt
        self.kind = kind
        self.badge = badge
        self.badgePosition = badgePosition
        self.song = song
    }

    enum CodingKeys: String, CodingKey {
        case id, memberID, createdAt, kind, badge, badgePosition, song
    }

    /// Tolerant: a missing badge, position or song, a badge kind this build doesn't know, or a song that breaks a
    /// rule, decodes as nil.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        memberID = try c.decode(String.self, forKey: .memberID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        kind = try c.decode(Kind.self, forKey: .kind)
        badge = ((try? c.decodeIfPresent(String.self, forKey: .badge)) ?? nil).flatMap(BadgeKind.init(rawValue:))
        badgePosition = (try? c.decodeIfPresent(BadgePosition.self, forKey: .badgePosition)) ?? nil
        song = (try? c.decodeIfPresent(PostSong.self, forKey: .song)) ?? nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(memberID, forKey: .memberID)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(badge?.rawValue, forKey: .badge)
        try c.encodeIfPresent(badgePosition, forKey: .badgePosition)
        try c.encodeIfPresent(song, forKey: .song)
    }

    public enum Kind: Sendable, Hashable {
        /// An in-app camera photo shared with the circle, with an optional one-line caption
        /// (validated by `Captions.validate`: at most 10 words, no links).
        case photo(photoID: String, sessionID: String?, caption: String? = nil)
        /// A member says a session was cancelled (see `Cancellation`, which holds challenge and votes).
        case cancellation(cancellationID: String)
        /// Everyone agreed a new Agreement; it applies from the proposal's `effectiveFrom`.
        case agreementChanged(proposalID: String)
        /// Everyone agreed a new season (or no season); it applies from `effectiveFrom`.
        case seasonChanged(proposalID: String)
        /// A kind this build does not know (written by a newer app). Screens should skip it.
        case unknown(type: String)

        /// The `type` discriminator used in the encoded form.
        public var typeName: String {
            switch self {
            case .photo: return "photo"
            case .cancellation: return "cancellation"
            case .agreementChanged: return "agreementChanged"
            case .seasonChanged: return "seasonChanged"
            case .unknown(let type): return type
            }
        }
    }

    // MARK: - Derived ids

    public static func photoID(_ photoID: String) -> String { "photo:\(photoID)" }
    public static func cancellationID(_ cancellationID: String) -> String { "cancellation:\(cancellationID)" }
    public static func agreementChangedID(proposalID: String) -> String { "agreement:\(proposalID)" }
    public static func seasonChangedID(proposalID: String) -> String { "season:\(proposalID)" }
}

/// Flat, forward-compatible encoding: `{"type": "photo", "photoID": "…", "sessionID": "…", "caption": "…"}`.
/// Unknown `type` values decode as `.unknown` instead of failing, so an older app keeps working
/// when a newer one posts a new kind.
extension FeedItem.Kind: Codable {
    enum CodingKeys: String, CodingKey {
        case type, photoID, sessionID, caption, cancellationID, proposalID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "photo":
            self = .photo(photoID: try c.decode(String.self, forKey: .photoID),
                          sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID),
                          caption: try c.decodeIfPresent(String.self, forKey: .caption))
        case "cancellation":
            self = .cancellation(cancellationID: try c.decode(String.self, forKey: .cancellationID))
        case "agreementChanged":
            self = .agreementChanged(proposalID: try c.decode(String.self, forKey: .proposalID))
        case "seasonChanged":
            self = .seasonChanged(proposalID: try c.decode(String.self, forKey: .proposalID))
        default:
            self = .unknown(type: type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(typeName, forKey: .type)
        switch self {
        case .photo(let photoID, let sessionID, let caption):
            try c.encode(photoID, forKey: .photoID)
            try c.encodeIfPresent(sessionID, forKey: .sessionID)
            try c.encodeIfPresent(caption, forKey: .caption)
        case .cancellation(let id):
            try c.encode(id, forKey: .cancellationID)
        case .agreementChanged(let id), .seasonChanged(let id):
            try c.encode(id, forKey: .proposalID)
        case .unknown:
            break
        }
    }
}
