import Foundation
import ClassDomain

/// In-memory `SyncService` for building screens before any backend exists.
public actor FakeSync: SyncService {
    private let me: Member
    private var group: FriendGroup
    private var members: [Member]
    private var summaries: [String: SessionSummary] = [:] // keyed by SessionSummary.key
    private var photos: [String: (data: Data, metadata: PhotoMetadata)] = [:]
    private var nextPhotoNumber = 1
    private var observers: [UUID: AsyncStream<GroupSnapshot>.Continuation] = [:]

    public init(currentMember: Member, group: FriendGroup, members: [Member], summaries: [SessionSummary] = []) {
        self.me = currentMember
        self.group = group
        self.members = members
        for s in summaries { self.summaries[s.key] = s }
    }

    /// Starts from seeded history, signed in as `currentMemberID` (default: the first member).
    public init(seed: SeedData.Output, currentMemberID: String? = nil) {
        let me = seed.members.first { $0.id == currentMemberID } ?? seed.members[0]
        self.init(currentMember: me, group: seed.group, members: seed.members, summaries: seed.summaries)
    }

    public func currentMember() async throws -> Member { me }

    public func publish(_ newSummaries: [SessionSummary]) async throws {
        if let foreign = newSummaries.first(where: { $0.memberID != me.id }) {
            throw SyncError.notCurrentMember(foreign.memberID)
        }
        for s in newSummaries { summaries[s.key] = s }
        broadcast()
    }

    public func publishPhoto(_ data: Data, metadata: PhotoMetadata) async throws -> String {
        guard !data.isEmpty else { throw SyncError.emptyPhoto }
        let id = "photo-\(nextPhotoNumber)"
        nextPhotoNumber += 1
        photos[id] = (data, metadata)
        return id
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

    // MARK: - Fake-only helpers (debug screens, tests)

    /// The state as observers see it.
    public func snapshot() -> GroupSnapshot {
        let sorted = summaries.values.sorted {
            ($0.scheduledStart, $0.memberID, $0.id) < ($1.scheduledStart, $1.memberID, $1.id)
        }
        return GroupSnapshot(group: group, members: members, summaries: sorted)
    }

    public func photo(id: String) -> Data? { photos[id]?.data }
    public func photoMetadata(id: String) -> PhotoMetadata? { photos[id]?.metadata }

    /// Pretends another member's phone published (bypasses the current-member check).
    public func simulateRemotePublish(_ newSummaries: [SessionSummary]) {
        for s in newSummaries { summaries[s.key] = s }
        broadcast()
    }

    public var observerCount: Int { observers.count }

    private func removeObserver(_ id: UUID) { observers[id] = nil }

    private func broadcast() {
        let snap = snapshot()
        for continuation in observers.values { continuation.yield(snap) }
    }
}
