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
/// | `missedClass` | `missed:<memberID>\|<sessionID>` | a counted, not-attended session |
/// | `lostStreak` | `streak:<memberID>\|<sessionID>` | the session that broke a class streak |
/// | `cancellation` | `cancellation:<cancellationID>` | a posted `Cancellation` |
/// | `agreementChanged` | `agreement:<proposalID>` | an agreed agreement proposal |
/// | `seasonChanged` | `season:<proposalID>` | an agreed season proposal |
public struct FeedItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// Who the item is about: the photographer, the member who missed or lost a streak, the
    /// poster of a cancellation, the proposer of an agreed change.
    public var memberID: String
    /// When the item entered the feed. Decides which week it belongs to (weekly clearing).
    public var createdAt: Date
    public var kind: Kind

    public init(id: String, memberID: String, createdAt: Date, kind: Kind) {
        self.id = id
        self.memberID = memberID
        self.createdAt = createdAt
        self.kind = kind
    }

    public enum Kind: Sendable, Hashable {
        /// An in-app camera photo shared with the circle.
        case photo(photoID: String, sessionID: String?)
        /// Auto-post: the member missed a class (on by default; see `Member.optedOutOfMissedPosts`).
        case missedClass(sessionID: String, classID: String, classLabel: String)
        /// The member's streak of `length` attended sessions in a class ended with `sessionID`.
        case lostStreak(sessionID: String, classID: String, classLabel: String, length: Int)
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
            case .missedClass: return "missedClass"
            case .lostStreak: return "lostStreak"
            case .cancellation: return "cancellation"
            case .agreementChanged: return "agreementChanged"
            case .seasonChanged: return "seasonChanged"
            case .unknown(let type): return type
            }
        }
    }

    // MARK: - Derived ids

    public static func photoID(_ photoID: String) -> String { "photo:\(photoID)" }
    public static func missedClassID(memberID: String, sessionID: String) -> String { "missed:\(memberID)|\(sessionID)" }
    public static func lostStreakID(memberID: String, sessionID: String) -> String { "streak:\(memberID)|\(sessionID)" }
    public static func cancellationID(_ cancellationID: String) -> String { "cancellation:\(cancellationID)" }
    public static func agreementChangedID(proposalID: String) -> String { "agreement:\(proposalID)" }
    public static func seasonChangedID(proposalID: String) -> String { "season:\(proposalID)" }
}

/// Flat, forward-compatible encoding: `{"type": "photo", "photoID": "…", "sessionID": "…"}`.
/// Unknown `type` values decode as `.unknown` instead of failing, so an older app keeps working
/// when a newer one posts a new kind.
extension FeedItem.Kind: Codable {
    enum CodingKeys: String, CodingKey {
        case type, photoID, sessionID, classID, classLabel, length, cancellationID, proposalID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "photo":
            self = .photo(photoID: try c.decode(String.self, forKey: .photoID),
                          sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID))
        case "missedClass":
            self = .missedClass(sessionID: try c.decode(String.self, forKey: .sessionID),
                                classID: try c.decode(String.self, forKey: .classID),
                                classLabel: try c.decode(String.self, forKey: .classLabel))
        case "lostStreak":
            self = .lostStreak(sessionID: try c.decode(String.self, forKey: .sessionID),
                               classID: try c.decode(String.self, forKey: .classID),
                               classLabel: try c.decode(String.self, forKey: .classLabel),
                               length: try c.decode(Int.self, forKey: .length))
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
        case .photo(let photoID, let sessionID):
            try c.encode(photoID, forKey: .photoID)
            try c.encodeIfPresent(sessionID, forKey: .sessionID)
        case .missedClass(let sessionID, let classID, let classLabel):
            try c.encode(sessionID, forKey: .sessionID)
            try c.encode(classID, forKey: .classID)
            try c.encode(classLabel, forKey: .classLabel)
        case .lostStreak(let sessionID, let classID, let classLabel, let length):
            try c.encode(sessionID, forKey: .sessionID)
            try c.encode(classID, forKey: .classID)
            try c.encode(classLabel, forKey: .classLabel)
            try c.encode(length, forKey: .length)
        case .cancellation(let id):
            try c.encode(id, forKey: .cancellationID)
        case .agreementChanged(let id), .seasonChanged(let id):
            try c.encode(id, forKey: .proposalID)
        case .unknown:
            break
        }
    }
}
