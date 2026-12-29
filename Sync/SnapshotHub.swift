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
    private var knowsMembers = true
    /// The server has confirmed these lists and the connection holds.
    private var membersAreLive = true
    private var summariesAreLive = true
    /// When that was last so, before now.
    private let lastHeard: () -> Date?
    private var summaries: [SessionSummary]?
    private var posts: [FeedItem]?
    private var reactions: [Reaction]?
    private var comments: [Comment]?
    private var proposals: [SettingProposal]?
    private var proposalAcceptedAt: [String: Date] = [:]
    private var cancellations: [Cancellation]?
    /// Not waited for: snapshots come through without it, but say so (`GroupSnapshot.loaded`), so no
    /// command takes "not here yet" for "nobody signed".
    private var signatures: [AgreementSignature]?
    private let set: ListenerSet
    /// A light set has this week's summaries. Its listener starts two days earlier, for time zones.
    private let summariesSince: Date?
    /// Reactions and comments are listened to: always in a full set, on demand in a light one.
    private var followsConversations: Bool

    /// - Parameter set: a light set (`CrewListenerPlan`) has no proposals and signatures, and no
    ///   reactions and comments until `followConversations(true)`: its snapshots come through without
    ///   them and `GroupSnapshot.loaded` says what is missing.
    init(groupID: String, calendar: Calendar = .current, set: ListenerSet = .full, now: Date = .now,
         lastHeard: @escaping () -> Date? = { nil }) {
        self.groupID = groupID
        self.lastHeard = lastHeard
        self.calendar = calendar
        self.set = set
        followsConversations = set == .full
        summariesSince = set == .full ? nil : Scoring.weekInterval(containing: now, calendar: calendar).start
    }

    /// Light set: reactions and comments listeners are being added (or were removed). Either way what
    /// was there is dropped; the snapshot has them again once both have answered.
    func followConversations(_ on: Bool) -> GroupSnapshot? {
        modify {
            $0.followsConversations = on
            $0.reactions = nil
            $0.comments = nil
        }
    }

    func update(groupFields: [String: Any]) -> GroupSnapshot? { modify { $0.groupFields = groupFields } }
    /// `isKnown`: the server has given this list before, or does now (`GroupSnapshot.knowsMembers`).
    /// `isLive`: it's what the server has now, not this phone's copy (`GroupSnapshot.heardUntil`).
    func update(members: [Member], isKnown: Bool = true, isLive: Bool = true) -> GroupSnapshot? {
        modify { $0.members = members; $0.knowsMembers = isKnown; $0.membersAreLive = isLive }
    }
    func update(summaries: [SessionSummary], isLive: Bool = true) -> GroupSnapshot? {
        modify { $0.summaries = summaries; $0.summariesAreLive = isLive }
    }
    var isLive: Bool { lock.withLock { members != nil && summaries != nil && membersAreLive && summariesAreLive } }
    func update(posts: [FeedItem]) -> GroupSnapshot? { modify { $0.posts = posts } }
    func update(reactions: [Reaction]) -> GroupSnapshot? {
        modify { if $0.followsConversations { $0.reactions = reactions } }
    }
    func update(comments: [Comment]) -> GroupSnapshot? {
        modify { if $0.followsConversations { $0.comments = comments } }
    }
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
        guard let groupFields, let members, let summaries, let posts, let cancellations else { return nil }
        var loaded: SnapshotParts = []
        if reactions != nil, comments != nil { loaded.insert(.conversations) }
        if proposals != nil, signatures != nil { loaded.insert(.bet) }
        if set == .full {
            guard proposals != nil, loaded.contains(.conversations) else { return nil }
        }
        // Half a conversation is none: a photo with comments but no reactions yet would look wrong.
        let talk = loaded.contains(.conversations)
        return FirestoreLayout.snapshot(groupID: groupID, groupFields: groupFields, members: members,
                                        summaries: summaries, posts: posts, reactions: talk ? reactions ?? [] : [],
                                        comments: talk ? comments ?? [] : [], proposals: proposals ?? [],
                                        proposalAcceptedAt: proposalAcceptedAt, cancellations: cancellations,
                                        signatures: signatures ?? [], loaded: loaded, summariesSince: summariesSince,
                                        knowsMembers: knowsMembers,
                                        heardUntil: membersAreLive && summariesAreLive ? nil : lastHeard() ?? .distantPast, calendar: calendar)
    }
}

enum SnapshotHubError: Error, LocalizedError {
    /// No snapshot yet: never synced on this phone and offline, or the listeners failed.
    case notSyncedYet

    var errorDescription: String? {
        switch self {
        case .notSyncedYet: return "This Crew hasn't loaded yet. Check your connection and try again."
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
    /// Why the attached listeners can't bring a snapshot.
    private var problem: SyncProblem?
    private var observers: [UUID: AsyncStream<GroupSnapshot>.Continuation] = [:]
    private var started = false
    private var stopper: (() -> Void)?
    /// Bumped each time a listener set is attached, so a late callback from a detached set is ignored.
    private var attachment = 0

    var current: GroupSnapshot? { lock.withLock { latest } }
    var failure: SyncProblem? { lock.withLock { problem } }
    var observerCount: Int { lock.withLock { observers.count } }
    var isStarted: Bool { lock.withLock { started } }

    /// True exactly once: the caller then starts the listeners and hands over `stop` via `onStop`.
    func claimStart() -> Bool { claimAttachment() != nil }

    /// Like `claimStart`, returning the attachment number to pass to `receive(_:attachment:)`.
    func claimAttachment() -> Int? {
        lock.withLock {
            if started { return nil }
            started = true
            problem = nil
            attachment += 1
            return attachment
        }
    }

    /// True while listener set `attachment` is the attached one.
    func isCurrent(_ attachment: Int) -> Bool { lock.withLock { self.attachment == attachment && started } }

    func onStop(_ stop: @escaping () -> Void) { lock.withLock { stopper = stop } }

    /// Hands over how to remove listener set `attachment`. If that set was detached (or the hub
    /// stopped) while it was being attached, `stop` runs at once, so no registration is left behind
    /// and a newer set's `stop` is never overwritten.
    func onStop(_ stop: @escaping () -> Void, attachment: Int) {
        let isCurrent: Bool = lock.withLock {
            guard self.attachment == attachment, started else { return false }
            stopper = stop
            return true
        }
        if !isCurrent { stop() }
    }

    /// Removes the listeners but keeps the observers, so a new listener set can be attached
    /// (`claimStart` works again). The latest snapshot is dropped: it came from the old set. Observers keep what they last got until the new set
    /// delivers (from the cache, at once, for a Crew this phone has synced before).
    func detachListeners() {
        let stop: (() -> Void)? = lock.withLock {
            defer { stopper = nil; started = false; latest = nil; problem = nil; attachment += 1 }
            return stopper
        }
        stop?()
    }

    /// A snapshot from listener set `attachment`; dropped if that set was detached since.
    func receive(_ snapshot: GroupSnapshot, attachment: Int) {
        guard isCurrent(attachment) else { return }
        receive(snapshot)
    }

    /// The attached listeners were refused before they brought `parts`. An old copy that has them will do.
    func needsNewListeners(for parts: SnapshotParts) -> Bool {
        lock.withLock { problem != nil && !(latest?.loaded.isSuperset(of: parts) ?? false) }
    }

    /// A listener of set `attachment` that a snapshot can't do without was refused.
    func fail(_ problem: SyncProblem, attachment: Int) {
        lock.withLock {
            guard self.attachment == attachment, started else { return }
            self.problem = problem
        }
    }

    /// Removes the listeners and ends every stream.
    func stop() {
        let (stop, conts): ((() -> Void)?, [AsyncStream<GroupSnapshot>.Continuation]) = lock.withLock {
            defer { stopper = nil; observers = [:]; attachment += 1 }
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

    /// The latest snapshot, waiting up to `timeout` for the first one that has `parts`.
    /// Nil at once when the listeners were refused (`failure`).
    func firstSnapshot(timeout: TimeInterval, with parts: SnapshotParts = []) async -> GroupSnapshot? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let s = current, s.loaded.isSuperset(of: parts) { return s }
            if failure != nil || Date() >= deadline || Task.isCancelled { return nil }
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

/// What to stop together. Something added after `stop()` is stopped at once, so a listener attached
/// while its set was being removed is never left behind.
final class StopBag: @unchecked Sendable {
    private let lock = NSLock()
    private var stops: [() -> Void] = []
    private var stopped = false

    func add(_ stop: @escaping () -> Void) {
        let late: Bool = lock.withLock {
            if !stopped { stops.append(stop) }
            return stopped
        }
        if late { stop() }
    }

    func stop() {
        let all: [() -> Void] = lock.withLock {
            defer { stops = []; stopped = true }
            return stops
        }
        all.forEach { $0() }
    }
}
