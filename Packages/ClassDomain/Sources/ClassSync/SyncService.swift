import Foundation
import ClassDomain

/// Everything a screen needs about the circle at one moment.
public struct GroupSnapshot: Codable, Sendable, Hashable {
    public var group: FriendGroup
    public var members: [Member]
    /// Every member's summaries, sorted by scheduled start, then member, then id.
    public var summaries: [SessionSummary]

    public init(group: FriendGroup, members: [Member], summaries: [SessionSummary]) {
        self.group = group
        self.members = members
        self.summaries = summaries
    }
}

/// Metadata stored next to an in-app camera photo.
public struct PhotoMetadata: Codable, Sendable, Hashable {
    /// The session the photo was taken in (occurrence id), if any.
    public var sessionID: String?
    public var classID: String?
    public var takenAt: Date

    public init(sessionID: String? = nil, classID: String? = nil, takenAt: Date) {
        self.sessionID = sessionID
        self.classID = classID
        self.takenAt = takenAt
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
public protocol SyncService: Sendable {
    /// The member this device signs in as.
    func currentMember() async throws -> Member

    /// Upserts the current member's summaries (keyed by occurrence id).
    func publish(_ summaries: [SessionSummary]) async throws

    /// Stores an in-app camera photo and returns its photo id.
    func publishPhoto(_ data: Data, metadata: PhotoMetadata) async throws -> String

    /// Group state as it changes. The current state is delivered first.
    func observeGroup() async -> AsyncStream<GroupSnapshot>

    // TODO(step 3): reactions — func react(_ emoji: String, to itemID: String) async throws
    // TODO(step 3): comments (≤ 10 words, emoji don't count, no links; delete own, report any)
    // TODO(step 3): cancellation challenges + votes (within 48 h, majority, ties keep it)
    // TODO(step 3): agreement proposals (apply only when everyone agrees; lock once the week starts)
    // TODO(step 3): feed events (missed-class auto-post with opt-out flag, weekly clearing)
}
