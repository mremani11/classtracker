import Foundation
import ClassDomain
import ClassSync

/// Joins the listeners' latest values into one snapshot. Nothing is yielded until every part has
/// answered once (from the cache when offline); after that, one snapshot per change.
/// Pure (no Firebase types). Listeners call back on the main queue; the lock keeps it safe anyway.
final class SnapshotAssembler: @unchecked Sendable {
    private let groupID: String
    private let calendar: Calendar
    private let lock = NSLock()
    private var groupFields: [String: Any]?
    private var members: [Member]?
    private var summaries: [SessionSummary]?
    private var posts: [FeedItem]?
    private var reactions: [Reaction]?
    private var comments: [Comment]?
    private var proposals: [SettingProposal]?
    private var proposalAcceptedAt: [String: Date] = [:]
    private var cancellations: [Cancellation]?
    /// Optional part: starts empty, so a phone whose rules predate signatures still gets snapshots.
    private var signatures: [AgreementSignature] = []

    init(groupID: String, calendar: Calendar = .current) {
        self.groupID = groupID
        self.calendar = calendar
    }

    func update(groupFields: [String: Any]) -> GroupSnapshot? { modify { $0.groupFields = groupFields } }
    func update(members: [Member]) -> GroupSnapshot? { modify { $0.members = members } }
    func update(summaries: [SessionSummary]) -> GroupSnapshot? { modify { $0.summaries = summaries } }
    func update(posts: [FeedItem]) -> GroupSnapshot? { modify { $0.posts = posts } }
    func update(reactions: [Reaction]) -> GroupSnapshot? { modify { $0.reactions = reactions } }
    func update(comments: [Comment]) -> GroupSnapshot? { modify { $0.comments = comments } }
    func update(cancellations: [Cancellation]) -> GroupSnapshot? { modify { $0.cancellations = cancellations } }
    func update(signatures: [AgreementSignature]) -> GroupSnapshot? { modify { $0.signatures = signatures } }
    /// `acceptedAt`: proposal id → its latest acceptance (see `FirestoreLayout.settleRacedAcceptances`).
    func update(proposals: [SettingProposal], acceptedAt: [String: Date] = [:]) -> GroupSnapshot? {
        modify { $0.proposals = proposals; $0.proposalAcceptedAt = acceptedAt }
    }

    private func modify(_ change: (SnapshotAssembler) -> Void) -> GroupSnapshot? {
        lock.withLock {
            change(self)
            return current()
        }
    }

    private func current() -> GroupSnapshot? {
        guard let groupFields, let members, let summaries, let posts, let reactions, let comments,
              let proposals, let cancellations else { return nil }
        return FirestoreLayout.snapshot(groupID: groupID, groupFields: groupFields, members: members,
                                        summaries: summaries, posts: posts, reactions: reactions,
                                        comments: comments, proposals: proposals,
                                        proposalAcceptedAt: proposalAcceptedAt, cancellations: cancellations,
                                        signatures: signatures, calendar: calendar)
    }
}

enum SnapshotHubError: Error, LocalizedError {
    /// No snapshot yet: never synced on this phone and offline, or the listeners failed.
    case notSyncedYet

    var errorDescription: String? {
        switch self {
        case .notSyncedYet: return "The circle hasn't loaded yet. Check your connection and try again."
        }
    }
}

/// The one listener pipeline of a `FirebaseSync`: keeps the latest snapshot, fans it out to every
/// `observeGroup()` stream, and is the state social commands run against.
///
/// Commands `apply` the shared reducer to the latest snapshot under the lock, so two quick taps see
/// each other's result before Firestore's listener echoes the write back.
final class SnapshotHub: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: GroupSnapshot?
    private var observers: [UUID: AsyncStream<GroupSnapshot>.Continuation] = [:]
    private var started = false
    private var stopper: (() -> Void)?

    var current: GroupSnapshot? { lock.withLock { latest } }
    var observerCount: Int { lock.withLock { observers.count } }
    var isStarted: Bool { lock.withLock { started } }

    /// True exactly once: the caller then starts the listeners and hands over `stop` via `onStop`.
    func claimStart() -> Bool {
        lock.withLock {
            if started { return false }
            started = true
            return true
        }
    }

    func onStop(_ stop: @escaping () -> Void) { lock.withLock { stopper = stop } }

    /// Removes the listeners and ends every stream.
    func stop() {
        let (stop, conts): ((() -> Void)?, [AsyncStream<GroupSnapshot>.Continuation]) = lock.withLock {
            defer { stopper = nil; observers = [:] }
            return (stopper, Array(observers.values))
        }
        stop?()
        conts.forEach { $0.finish() }
    }

    /// A new snapshot from the listeners.
    func receive(_ snapshot: GroupSnapshot) {
        let conts = lock.withLock {
            latest = snapshot
            return Array(observers.values)
        }
        conts.forEach { $0.yield(snapshot) }
    }

    /// Latest-only stream; yields the current snapshot first if there is one.
    func subscribe() -> AsyncStream<GroupSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: GroupSnapshot.self,
                                                            bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        let first = lock.withLock {
            observers[id] = continuation
            return latest
        }
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { self.observers[id] = nil }
        }
        if let first { continuation.yield(first) }
        return stream
    }

    /// The latest snapshot, waiting up to `timeout` for the first one.
    func firstSnapshot(timeout: TimeInterval) async -> GroupSnapshot? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let s = current { return s }
            if Date() >= deadline || Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Runs a reducer command on the latest snapshot. On success the result becomes the latest
    /// snapshot and is broadcast; on error nothing changes.
    func apply<T>(_ command: (inout GroupSnapshot) throws -> T) throws -> T {
        let (result, snapshot, conts): (T, GroupSnapshot, [AsyncStream<GroupSnapshot>.Continuation]) = try lock.withLock {
            guard var copy = latest else { throw SnapshotHubError.notSyncedYet }
            let result = try command(&copy)
            latest = copy
            return (result, copy, Array(observers.values))
        }
        conts.forEach { $0.yield(snapshot) }
        return result
    }
}
