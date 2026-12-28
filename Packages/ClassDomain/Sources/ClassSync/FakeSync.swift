import Foundation
import ClassDomain

/// In-memory `SyncService` for building screens before any backend exists.
///
/// All social commands go through the `GroupSnapshot` reducer (the same one `FirebaseSync`
/// must use), at the injected clock and calendar.
public actor FakeSync: SyncService {
    private let meID: String
    /// Returned by `currentMember()` when the member list doesn't include me.
    private let fallbackMe: Member
    private var state: GroupSnapshot
    private var photos: [String: (data: Data, metadata: PhotoMetadata)] = [:]
    private var selfies: [String: Data] = [:]
    private var nextPhotoNumber = 1
    private var nextID = 1
    private var observers: [UUID: AsyncStream<GroupSnapshot>.Continuation] = [:]
    private let clock: @Sendable () -> Date
    private let calendar: Calendar

    /// - Parameters:
    ///   - calendar: the phone's calendar (Monday week boundaries for the feed and proposals).
    ///   - now: the clock every command uses (the app passes `{ Date() }`; tests a fixed time).
    public init(currentMember: Member, group: FriendGroup, members: [Member], summaries: [SessionSummary] = [],
                posts: [FeedItem] = [], reactions: [Reaction] = [], comments: [Comment] = [],
                cancellations: [Cancellation] = [], proposals: [SettingProposal] = [],
                signatures: [AgreementSignature] = [], selfies: [String: Data] = [:],
                calendar: Calendar, now: @escaping @Sendable () -> Date) {
        self.meID = currentMember.id
        self.selfies = selfies
        self.fallbackMe = currentMember
        var state = GroupSnapshot(group: group, members: members, summaries: [], posts: posts,
                                  reactions: reactions, comments: comments, cancellations: cancellations,
                                  proposals: proposals, signatures: signatures)
        state.upsert(summaries)
        self.state = state
        self.calendar = calendar
        self.clock = now
    }

    /// Starts from seeded history (social included), signed in as `currentMemberID`
    /// (default: the first member).
    public init(seed: SeedData.Output, currentMemberID: String? = nil,
                calendar: Calendar, now: @escaping @Sendable () -> Date) {
        let me = seed.members.first { $0.id == currentMemberID } ?? seed.members[0]
        self.init(currentMember: me, group: seed.group, members: seed.members, summaries: seed.summaries,
                  posts: seed.posts, reactions: seed.reactions, comments: seed.comments,
                  cancellations: seed.cancellations, proposals: seed.proposals,
                  signatures: seed.signatures, selfies: seed.selfies, calendar: calendar, now: now)
    }

    public func currentMember() async throws -> Member {
        state.member(meID) ?? fallbackMe
    }

    public func publish(_ newSummaries: [SessionSummary]) async throws {
        if let foreign = newSummaries.first(where: { $0.memberID != meID }) {
            throw SyncError.notCurrentMember(foreign.memberID)
        }
        state.upsert(newSummaries)
        broadcast()
    }

    public func publishPhoto(_ data: Data, selfie: Data?, metadata: PhotoMetadata) async throws -> String {
        guard !data.isEmpty else { throw SyncError.emptyPhoto }
        try PhotoBudget.check(main: data, selfie: selfie)
        var metadata = metadata
        metadata.caption = try Captions.validate(metadata.caption)
        // Unique across fake Crews, as real ids are: the app caches images by photo id.
        let id = "photo-\(state.group.id)-\(nextPhotoNumber)"
        let post = FeedItem(id: FeedItem.photoID(id), memberID: meID, createdAt: metadata.takenAt,
                            kind: .photo(photoID: id, sessionID: metadata.sessionID, caption: metadata.caption),
                            song: metadata.song)
        if state.group.memberIDs.contains(meID) { try state.addPost(post) }
        nextPhotoNumber += 1
        photos[id] = (data, metadata)
        if let selfie { selfies[id] = selfie }
        broadcast()
        return id
    }

    public func deletePhoto(_ photoID: String) async throws {
        try state.deletePhoto(photoID, by: meID)
        photos[photoID] = nil
        selfies[photoID] = nil
        broadcast()
    }

    public func observeGroup() async -> AsyncStream<GroupSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: GroupSnapshot.self,
                                                            bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        continuation.yield(snapshot())
        return stream
    }

    // MARK: - Social

    public func react(_ emoji: String, to itemID: String) async throws {
        try state.react(emoji, to: itemID, by: meID, at: clock(), calendar: calendar)
        broadcast()
    }

    public func unreact(_ emoji: String, from itemID: String) async throws {
        try state.unreact(emoji, from: itemID, by: meID, at: clock())
        broadcast()
    }

    public func comment(_ text: String, on itemID: String) async throws -> Comment {
        let c = try state.comment(id: makeID("comment"), text: text, on: itemID, by: meID,
                                  at: clock(), calendar: calendar)
        broadcast()
        return c
    }

    public func reply(_ text: String, to commentID: String) async throws -> Comment {
        let c = try state.reply(id: makeID("reply"), text: text, to: commentID, by: meID,
                                at: clock(), calendar: calendar)
        broadcast()
        return c
    }

    public func editComment(_ commentID: String, text: String) async throws {
        _ = try state.editComment(commentID, text: text, by: meID, at: clock())
        broadcast()
    }

    public func deleteComment(_ commentID: String) async throws {
        _ = try state.deleteComment(commentID, by: meID, at: clock())
        broadcast()
    }

    public func reportComment(_ commentID: String) async throws {
        _ = try state.reportComment(commentID, by: meID, at: clock())
        broadcast()
    }

    public func proposeAgreement(_ text: String, strokes: SignatureStrokes?, seen: String?) async throws -> SettingProposal {
        try propose(.agreement(text: text), strokes: strokes, seen: seen)
    }

    public func proposeSeason(_ season: Season?) async throws -> SettingProposal {
        try propose(.season(season))
    }

    public func acceptProposal(_ proposalID: String) async throws {
        _ = try state.acceptProposal(proposalID, by: meID, at: clock(), calendar: calendar)
        broadcast()
    }

    public func declineProposal(_ proposalID: String) async throws {
        _ = try state.declineProposal(proposalID, by: meID, at: clock())
        broadcast()
    }

    public func signAgreement(strokes: SignatureStrokes?, seen: String?) async throws {
        try state.signAgreement(by: meID, strokes: strokes, seen: seen, at: clock(), calendar: calendar)
        broadcast()
    }

    public func postCancellation(_ request: CancellationRequest) async throws -> Cancellation {
        let c = try state.postCancellation(id: makeID("cancellation"), request, by: meID, at: clock())
        broadcast()
        return c
    }

    public func challengeCancellation(_ cancellationID: String, reason: String?) async throws {
        _ = try state.challengeCancellation(cancellationID, reason: reason, by: meID, at: clock())
        broadcast()
    }

    public func voteOnCancellation(_ cancellationID: String, keep: Bool) async throws {
        _ = try state.voteOnCancellation(cancellationID, keep: keep, by: meID, at: clock())
        broadcast()
    }

    public func photoData(_ photoID: String) async throws -> Data? { photos[photoID]?.data }

    public func setPinnedPhotos(_ pins: [PinnedPhoto]) async throws {
        _ = try state.setPinnedPhotos(pins, for: meID)
        broadcast()
    }

    public func setProfilePicture(_ jpeg: Data?) async throws {
        _ = try state.setProfilePicture(jpeg, for: meID)
        broadcast()
    }

    public func selfieData(_ photoID: String) async throws -> Data? { selfies[photoID] }

    public func setPostBadge(_ badge: BadgeKind?, at position: BadgePosition?, on itemID: String) async throws {
        try state.setPostBadge(badge, at: position, on: itemID, by: meID)
        broadcast()
    }

    public func setWornBadges(_ kinds: [BadgeKind]) async throws {
        try state.setWornBadges(kinds, for: meID)
        broadcast()
    }

    public func unpublish(_ summaryIDs: [String]) async throws {
        state.removeSummaries(summaryIDs, of: meID)
        broadcast()
    }

    /// Leaves this Crew quietly (as the app's leave does: my member entry goes, nothing is posted).
    /// Other `FakeSync` Crews are separate instances and don't change.
    public func leave() {
        state.removeMember(meID)
        broadcast()
    }

    // MARK: - Fake-only helpers (debug screens, tests)

    /// The state as observers see it.
    public func snapshot() -> GroupSnapshot { state }

    public func photo(id: String) -> Data? { photos[id]?.data }
    public func photoMetadata(id: String) -> PhotoMetadata? { photos[id]?.metadata }

    /// Pretends another member's phone published (bypasses the current-member check).
    public func simulateRemotePublish(_ newSummaries: [SessionSummary]) {
        state.upsert(newSummaries)
        broadcast()
    }

    /// Pretends another member's phone ran a command, through the same rules:
    /// `await sync.simulateRemote { try $0.react("🔥", to: id, by: "sam", at: now, calendar: cal) }`.
    public func simulateRemote<T: Sendable>(_ command: @Sendable (inout GroupSnapshot) throws -> T) rethrows -> T {
        var copy = state
        let result = try command(&copy)
        state = copy
        broadcast()
        return result
    }

    public var observerCount: Int { observers.count }

    private func propose(_ change: SettingProposal.Change, strokes: SignatureStrokes? = nil,
                         seen: String? = nil) throws -> SettingProposal {
        let changed = try state.propose(id: makeID("proposal"), change: change, by: meID, strokes: strokes, seen: seen,
                                        at: clock(), calendar: calendar)
        broadcast()
        return changed[0]
    }

    private func makeID(_ prefix: String) -> String {
        defer { nextID += 1 }
        return "\(prefix)-\(meID)-\(nextID)"
    }

    private func removeObserver(_ id: UUID) { observers[id] = nil }

    private func broadcast() {
        for continuation in observers.values { continuation.yield(state) }
    }
}
