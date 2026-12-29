import Foundation
import FirebaseFirestore
import ClassDomain
import ClassSync

/// What a phone does for a Crew on its own, without anybody tapping: it shares how many classes are coming
/// (`DueClasses`), deletes photos whose week is long over (`PhotoCleanup`), and notices that it was removed.
///
/// Everything here also works, or is quietly refused, under older rules.
extension FirebaseSync {
    struct Upkeep {
        /// The rules don't take `due` yet: not asked again in this run.
        var isDueRefused = false
        /// Photos being deleted, or that couldn't be, in this run.
        var deleting: Set<String> = []
        var isSweeping = false
        var isCheckingMembership = false
    }

    // MARK: How many classes are coming (D41)

    /// Shares my number of classes per day with this Crew when it changed: normally once a day, on the first run.
    /// Call after `publish`, since it says that every class before `due.from` has its result here.
    func shareDue(_ due: DueClasses) async throws {
        let uid = try await identity()
        guard !isGone, !(lock.withLock { upkeep.isDueRefused }) else { return }
        let saved = savedLock.withLock { store.due(groupID: groupID, memberID: uid) }
        var before = saved
        if before == nil { before = try await currentMember().due }   // from a phone that forgot
        let next = due.following(before)
        let isNew: Bool = savedLock.withLock {
            guard !isGone, next != saved else { return false }
            store.saveDue(next, groupID: groupID, memberID: uid)
            return true
        }
        guard isNew, next != before else { return }
        collection(FirestoreLayout.members).document(uid).updateData([FirestoreLayout.dueField: FirestoreLayout.dueFields(next)]) { [weak self] error in
            guard let self, let error else { return }
            TrackingLog.write("sync.write_failed", ["what": "due", "err": "\(error)"])
            self.lock.withLock { self.upkeep.isDueRefused = true }
            // Not here: this is the main thread (`savedLock`).
            Task {
                self.savedLock.withLock {
                    guard !self.isGone, self.store.due(groupID: self.groupID, memberID: uid) == next else { return }
                    self.store.saveDue(saved, groupID: self.groupID, memberID: uid)
                }
            }
        }
    }

    // MARK: Old photos (D43)

    /// Deletes my photos here whose week is over for long enough, and once a week what others left behind. The feed
    /// post, its comments and my summary stay, and so does everything on this phone.
    func deleteOldPhotos(mine: [CrewPhoto]) async {
        guard let uid = try? await identity(), !isGone else { return }
        let now = clock()
        let (state, waiting): (PhotoCleanupState, Set<String>) = savedLock.withLock {
            let ids = store.pending(groupID: groupID, memberID: uid).entries.compactMap { write -> String? in
                switch write.payload {
                case .photo: return write.id
                case .deletePhoto(let photoID): return photoID
                default: return nil
                }
            }
            return (store.cleanup(groupID: groupID, memberID: uid), Set(ids))
        }
        let due: [String] = PhotoCleanup.due(mine.map { (sharedID: $0.sharedID, takenAt: $0.takenAt) }, done: state.done,
                                             waiting: waiting, now: now, calendar: calendar)
            .filter { FirestoreLayout.isValidDocID($0) && $0.hasPrefix("\(uid)_") }
        let start: [String] = lock.withLock {
            let new = due.filter { !upkeep.deleting.contains($0) }
            upkeep.deleting.formUnion(new)
            return new
        }
        if !start.isEmpty { TrackingLog.write("sync.old_photos", ["group": groupID, "count": start.count]) }
        for id in start {
            let ref = collection(FirestoreLayout.photos).document(id)
            ref.delete { [weak self] error in
                guard let self else { return }
                Task {
                    // The rules also refuse to delete what isn't there: then it's done all the same.
                    var isDone = error == nil
                    if !isDone { isDone = (try? await self.server.fields(ref))?.isEmpty == true }
                    if isDone { self.noteCleanup(uid: uid) { $0.done.insert(id) } }
                }
            }
        }
        sweepIfDue(state, uid: uid, now: now)
    }

    /// Photos nobody deleted: of someone who left, or who never opens the app. A look costs one read when there are
    /// none. Not awaited: publishing goes on.
    private func sweepIfDue(_ state: PhotoCleanupState, uid: String, now: Date) {
        if let last = state.lookedAt, abs(now.timeIntervalSince(last)) < 7 * 86_400 { return }
        let isFirst: Bool = lock.withLock {
            guard !upkeep.isSweeping else { return false }
            upkeep.isSweeping = true
            return true
        }
        guard isFirst else { return }
        Task { [weak self] in
            await self?.sweep(uid: uid, now: now)
            self?.lock.withLock { self?.upkeep.isSweeping = false }
        }
    }

    private func sweep(uid: String, now: Date) async {
        let old = collection(FirestoreLayout.photos)
            .whereField("createdAt", isLessThan: Timestamp(date: PhotoCleanup.anyonesBefore(now)))
            .order(by: "createdAt").limit(to: Self.sweepSize)
        for round in 0..<Self.sweepRounds {
            // Offline, or not allowed: next time.
            guard !isGone, let found = try? await old.getDocuments(source: .server) else { return }
            if round == 0 { noteCleanup(uid: uid) { $0.lookedAt = now } }
            var deleted = 0
            for doc in found.documents {
                do {
                    try await doc.reference.delete()
                    deleted += 1
                } catch {
                    // Another phone was first, or older rules. Asked again in a week.
                }
            }
            if !found.isEmpty { TrackingLog.write("sync.left_photos", ["group": groupID, "found": found.count, "deleted": deleted]) }
            guard deleted > 0, found.count == Self.sweepSize else { return }
        }
    }

    /// Each photo read is about 80 KB.
    private static let sweepSize = 10
    private static let sweepRounds = 5

    private func noteCleanup(uid: String, _ change: (inout PhotoCleanupState) -> Void) {
        savedLock.withLock {
            guard !isGone else { return }
            var state = store.cleanup(groupID: groupID, memberID: uid)
            change(&state)
            store.saveCleanup(state, groupID: groupID, memberID: uid)
        }
    }

    // MARK: Members, and whether I'm still one (D45)

    /// The members of this Crew. It also hears when the server confirms a list this phone already had: until the
    /// server has given one, nobody can say who else is in it (`GroupSnapshot.knowsMembers`).
    func listenToMembers(_ query: Query, assembler: SnapshotAssembler, deliver: @escaping (GroupSnapshot?) -> Void,
                         fail: @escaping (SyncProblem) -> Void) -> ListenerRegistration {
        listenLive(query, "members", assembler: assembler, deliver: deliver, fail: fail) { [weak self, store, groupID] snap, isLive in
            if snap.documentChanges.contains(where: { $0.type == .removed }) { self?.checkStillIn() }
            if isLive, !store.hasSeenMembers(groupID: groupID), self?.isGone == false { store.sawMembers(groupID: groupID) }
            let members = snap.documents.map { FirestoreLayout.member(id: $0.documentID, fields: Self.plain($0.data())) }
            return assembler.update(members: members, isKnown: isLive || store.hasSeenMembers(groupID: groupID), isLive: isLive)
        }
    }

    func listenToSummaries(_ query: Query, assembler: SnapshotAssembler, deliver: @escaping (GroupSnapshot?) -> Void,
                           fail: @escaping (SyncProblem) -> Void) -> ListenerRegistration {
        listenLive(query, "summaries", assembler: assembler, deliver: deliver, fail: fail) { snap, isLive in
            assembler.update(summaries: snap.documents.compactMap { FirestoreLayout.summary(fields: Self.plain($0.data())) }, isLive: isLive)
        }
    }

    /// Also hears when the server confirms what this phone has, and when the connection is lost
    /// (`GroupSnapshot.heardUntil`). Costs no more reads.
    private func listenLive(_ query: Query, _ what: String, assembler: SnapshotAssembler, deliver: @escaping (GroupSnapshot?) -> Void,
                            fail: @escaping (SyncProblem) -> Void,
                            _ take: @escaping (QuerySnapshot, _ isLive: Bool) -> GroupSnapshot?) -> ListenerRegistration {
        let last = LastLive()
        return query.addSnapshotListener(includeMetadataChanges: true) { [weak self, store, groupID, clock] snap, error in
            if let error {
                if ServerLookup.isDenied(error) { self?.checkStillIn() }
                if let problem = Self.listenFailed(what, error) { fail(problem) }
                return
            }
            guard let snap else { return }
            let isLive = !snap.metadata.isFromCache
            // Without a change in a doc it only matters when the connection came or went.
            guard last.isNews(isLive) || !snap.documentChanges.isEmpty else { return }
            let taken = take(snap, isLive)
            if assembler.isLive, self?.isGone == false { store.heard(groupID: groupID, at: clock()) }
            deliver(taken)
        }
    }

    /// Only the server's clear answer that my member doc is gone counts, and only on a phone that was in this Crew
    /// as the same person. Not being allowed to read says nothing: the rules can be wrong for a while.
    func checkStillIn() {
        let isFirst: Bool = lock.withLock {
            guard !hasLeft, !upkeep.isCheckingMembership else { return false }
            upkeep.isCheckingMembership = true
            return true
        }
        guard isFirst else { return }
        Task {
            defer { lock.withLock { upkeep.isCheckingMembership = false } }
            guard let uid = try? await identity() else { return }
            let wasIn = savedLock.withLock {
                store.due(groupID: groupID, memberID: uid) != nil || !store.ledger(groupID: groupID, memberID: uid).written.isEmpty
            }
            guard wasIn, let fields = try? await server.fields(collection(FirestoreLayout.members).document(uid)),
                  fields.isEmpty, !isGone else { return }
            await onRemoved?(groupID)
        }
    }
}

/// Whether a listener was live the last time it said something.
private final class LastLive: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Bool?

    /// True the first time and at every change.
    func isNews(_ isLive: Bool) -> Bool {
        lock.withLock {
            defer { last = isLive }
            return last != isLive
        }
    }
}
