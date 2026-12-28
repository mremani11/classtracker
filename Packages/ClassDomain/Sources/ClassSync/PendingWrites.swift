import Foundation
import ClassDomain

// Writes the server hasn't answered yet. The backend's own queue survives a relaunch, but its answer
// doesn't: a write refused after the app was closed is dropped without anyone hearing. So what
// matters is kept here until the server has it, and checked at launch and on foreground
// (`FirebaseSync.settlePending`). Pure: which write to try next is decided by `next(after:)`.

/// One write waiting for the server. It holds what to send **if the full write was refused**: the
/// optional part (selfie, strokes) is left out, because rules from before stages 5 and 8 refuse it.
///
/// A photo with a song has one step more: the song goes first, being the newest thing rules can refuse, and the
/// selfie stays for that try. Only when that is refused too, the selfie goes as well.
public struct PendingWrite: Codable, Sendable, Hashable, Identifiable {
    public enum Payload: Codable, Sendable, Hashable {
        /// A photo and, normally, its feed post. The JPEG itself stays in the phone's archive.
        case photo(metadata: PhotoMetadata, hasPost: Bool)
        /// My signature, date only.
        case signature(AgreementSignature)
        /// The bet I proposed and signed in one go, the proposals it superseded, my signature (date only).
        case proposal(SettingProposal, superseded: [SettingProposal], signature: AgreementSignature)
        /// The "Not on this week" flag on my summary with this occurrence id.
        case notOn(summaryID: String)
        /// I deleted a photo I had posted (its doc id): the photo and its post have to go.
        case deletePhoto(photoID: String)
    }

    /// Unique per write. For a photo, its doc id.
    public let id: String
    public private(set) var payload: Payload
    /// How often it was sent: 1 = the full write only.
    public private(set) var tries: Int

    /// The full write, then twice without its optional part (one more for a song; the last in case the app was closed
    /// before the first even reached the queue).
    public static let maxTries = 3

    /// How often the server didn't let me look since it was last sent (I'm no longer in that Crew, say).
    /// Optional, so entries saved before it was counted still load.
    public private(set) var denials: Int?

    /// The title of the song that was left out, once it was refused with it. When the server then takes the post,
    /// that's what to tell the author. Optional, like `denials`.
    public private(set) var songLeftOut: String?

    /// The full write went out a second time, because nobody heard the server refuse the first. Optional, like
    /// `denials`.
    public private(set) var sentWholeAgain: Bool?

    /// This try still has its song, or leaves out the song only: send the selfie along.
    public var keepsSelfie: Bool {
        if case .photo(let metadata, _) = payload, metadata.song != nil { return true }
        return songLeftOut != nil && tries == 2
    }

    private var triesAllowed: Int { Self.maxTries + (songLeftOut == nil ? 0 : 1) }

    /// So many refused looks, one per launch or foreground, and the write is forgotten: each costs a read.
    public static let maxDenials = 5

    private init(id: String, payload: Payload) {
        self.id = id
        self.payload = payload
        tries = 1
    }

    public init(photoID: String, metadata: PhotoMetadata, hasPost: Bool) {
        var metadata = metadata
        if !hasPost { metadata.song = nil }   // the song is on the post
        self.init(id: photoID, payload: .photo(metadata: metadata, hasPost: hasPost))
    }

    public init(signature: AgreementSignature) {
        self.init(id: "signature", payload: .signature(Self.dateOnly(signature)))
    }

    public init(proposal: SettingProposal, superseded: [SettingProposal], signature: AgreementSignature) {
        self.init(id: "proposal:\(proposal.id)",
                  payload: .proposal(proposal, superseded: superseded, signature: Self.dateOnly(signature)))
    }

    public init(notOnSummaryID summaryID: String) {
        self.init(id: Self.notOnID(summaryID), payload: .notOn(summaryID: summaryID))
    }

    /// The `id` of the write that flags this summary.
    public static func notOnID(_ summaryID: String) -> String { "notOn:\(summaryID)" }

    public init(deletingPhotoID photoID: String) {
        self.init(id: Self.deletionID(photoID), payload: .deletePhoto(photoID: photoID))
    }

    /// The `id` of the write that deletes this photo.
    public static func deletionID(_ photoID: String) -> String { "deletePhoto:\(photoID)" }

    private static func dateOnly(_ s: AgreementSignature) -> AgreementSignature {
        var s = s
        s.strokes = nil
        return s
    }

    /// The same write, sent once more.
    public var retried: PendingWrite {
        var w = self
        w.tries += 1
        w.denials = nil
        if case .photo(var metadata, let hasPost) = payload, let song = metadata.song {
            metadata.song = nil
            w.payload = .photo(metadata: metadata, hasPost: hasPost)
            w.songLeftOut = song.title
        }
        return w
    }

    /// What the server says about a write once the queue is empty. For a deletion it's the other way round:
    /// `stored` means the photo is gone, `missing` that it's still there.
    public enum Answer: Sendable, Hashable {
        case stored
        /// Not there: it was refused, or never arrived.
        case missing
        /// Can't tell yet (offline, or still queued).
        case unknown
        /// I'm not allowed to look.
        case denied
    }

    public enum Step: Sendable, Hashable {
        /// The server has it (or, for a deletion, hasn't any more): forget it.
        case done
        /// Send this one under the same ids (so never a second post): without the optional part, or once more whole.
        case resend(PendingWrite)
        /// Forget it was ever sent, so the next publish sends the summary again. Never given up:
        /// it goes through once the new rules are pasted.
        case publishAgain
        /// The server won't take it. A photo must then no longer count as shared.
        case giveUp
        /// Ask again next time.
        case wait
        /// The same, but keep this one: it counts how often I wasn't allowed to look, or starts a deletion's
        /// tries again.
        case askAgain(PendingWrite)
        /// Never allowed to look: forget it. Whether the server has it stays unknown, so nothing else
        /// changes (a photo still counts as shared).
        case drop
    }

    /// `refused`: the server was heard refusing it. False at launch, when all that's known is that it isn't there:
    /// it was refused while the app was closed, or it never left the phone. A photo with a song then goes out whole
    /// once more, so a song isn't lost (and reported as refused) for nothing.
    public func next(after answer: Answer, refused: Bool = true) -> Step {
        switch answer {
        case .stored: return .done
        case .unknown: return .wait
        case .denied:
            var asked = self
            asked.denials = (denials ?? 0) + 1
            return (asked.denials ?? 0) < Self.maxDenials ? .askAgain(asked) : .drop
        case .missing:
            if case .notOn = payload { return .publishAgain }
            // Never given up, but not over and over in one go either: next time from the start.
            if case .deletePhoto = payload, tries >= Self.maxTries {
                var later = self
                later.tries = 0
                later.denials = nil
                return .askAgain(later)
            }
            if !refused, sentWholeAgain == nil, case .photo(let metadata, _) = payload, metadata.song != nil {
                var whole = self
                whole.sentWholeAgain = true
                whole.denials = nil
                return .resend(whole)
            }
            return tries < triesAllowed ? .resend(retried) : .giveUp
        }
    }
}

/// The writes one Crew's server hasn't answered yet, oldest first.
public struct PendingWrites: Codable, Sendable, Hashable {
    public private(set) var entries: [PendingWrite] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }
    public func entry(_ id: String) -> PendingWrite? { entries.first { $0.id == id } }

    /// Adds a write, or replaces the one with its id. Deleting a photo ends a post of it that is still waiting,
    /// and from then on that post never comes back.
    public mutating func put(_ write: PendingWrite) {
        switch write.payload {
        case .deletePhoto(let photoID): remove(photoID)
        case .photo where entry(PendingWrite.deletionID(write.id)) != nil: return
        default: break
        }
        if let i = entries.firstIndex(where: { $0.id == write.id }) { entries[i] = write } else { entries.append(write) }
    }

    public mutating func remove(_ id: String) { entries.removeAll { $0.id == id } }
}
