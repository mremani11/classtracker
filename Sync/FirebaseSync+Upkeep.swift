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
        /// What the Crew should get, until it's written.
        var wantedDue: WantedDue?
        var isSharingDue = false
        /// The connection came back, or a reload asked, while it was being shared.
        var isDueAskedAgain = false
        /// Photos being deleted, or that couldn't be, in this run.
        var deleting: Set<String> = []
        var isSweeping = false
        var isCheckingMembership = false
    }

    struct WantedDue: Equatable {
        var due: DueClasses
        var neededSince: CalendarDay?
        /// This phone's clock when it was counted. It may be set right before it's shared.
        var phone: Date
        var countedAt: ContinuousClock.Instant

        /// What that clock would say now.
        var phoneNow: Date {
            let passed = countedAt.duration(to: .now).components
            return phone.addingTimeInterval(TimeInterval(passed.seconds) + TimeInterval(passed.attoseconds) / 1e18)
        }
    }

    // MARK: How many classes are coming (D41)

    /// Shares my number of classes per day with this Crew when it changed: normally once a day, on the first run.
    /// Call after `publish`, since it says that every class before `due.from` has its result here. It can wait for the
    /// network, so screens don't wait for it.
    ///
    /// Nothing is shared while this phone's clock is wrong, or can't be compared with the server's, nor when what was
    /// shared before can't be read: the absences in it would be lost. It's tried again when the connection is back (`listenLive`) and at the next reload.
    /// - Parameter neededSince: absences over by then aren't shared any more (`DueClasses.neededSince`).
    func shareDue(_ due: DueClasses, neededSince: CalendarDay? = nil) async {
        wantDue(due, neededSince: neededSince)
        await shareWantedDue()
    }

    /// Says what to share; `shareWantedDue` does it. Apart, so that the latest count always wins.
    func wantDue(_ due: DueClasses, neededSince: CalendarDay? = nil) {
        let wanted = WantedDue(due: due, neededSince: neededSince, phone: clock(), countedAt: .now)
        lock.withLock { if !hasLeft { upkeep.wantedDue = wanted } }
    }

    /// One at a time. What can't be shared now stays wanted.
    func shareWantedDue() async {
        let isFirst: Bool = lock.withLock {
            guard upkeep.wantedDue != nil else { return false }
            guard !upkeep.isSharingDue else {
                upkeep.isDueAskedAgain = true
                return false
            }
            upkeep.isSharingDue = true
            return true
        }
        guard isFirst else { return }
        var goesOn = true
        while goesOn {
            let next: WantedDue? = lock.withLock {
                upkeep.isDueAskedAgain = false
                if upkeep.wantedDue == nil { upkeep.isSharingDue = false }
                return upkeep.wantedDue
            }
            guard let next else { return }
            let isDone = (try? await write(next)) ?? false
            goesOn = lock.withLock {
                if upkeep.wantedDue != next { return true }   // counted again meanwhile
                if isDone { upkeep.wantedDue = nil }
                if !isDone, upkeep.isDueAskedAgain { return true }
                upkeep.isSharingDue = false
                return false
            }
        }
    }

    /// False: not now.
    private func write(_ wanted: WantedDue) async throws -> Bool {
        let due = wanted.due, neededSince = wanted.neededSince
        let uid = try await identity()
        guard !isGone, !(lock.withLock { upkeep.isDueRefused }) else { return true }
        let saved = savedLock.withLock { store.due(groupID: groupID, memberID: uid) }
        if let saved, due.following(saved, neededSince: neededSince) == saved { return true }
        guard let time = await server.time(), DueClasses.canTrust(wanted.phoneNow, server: time) else {
            TrackingLog.write("sync.due_waits", ["group": groupID])
            return false
        }
        var before = saved
        if before == nil {   // a phone that forgot
            // Empty: I'm not in the list there yet. Nil: something I sent to it hasn't arrived.
            guard let fields = try await server.fields(collection(FirestoreLayout.members).document(uid)), !fields.isEmpty else { return false }
            before = FirestoreLayout.due(Self.plain(fields)[FirestoreLayout.dueField])
        }
        let next = due.following(before, neededSince: neededSince)
        let isNew: Bool = savedLock.withLock {
            guard !isGone, next != saved else { return false }
            store.saveDue(next, groupID: groupID, memberID: uid)
            return true
        }
        guard isNew, next != before else { return true }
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
        return true
    }

    // MARK: Old photos (D43)

    /// Deletes my photos here whose week is over for long enough, and once a week what others left behind. The feed
    /// post, its comments and my summary stay, and so does everything on this phone.
    ///
    /// Nothing goes on this phone's word alone, since its clock can be wrong: also by the server's time the week must be
    /// over, and the photo must have arrived there before that. Without the server's time nothing is deleted.
    func deleteOldPhotos(mine: [CrewPhoto]) async {
        guard let uid = try? await identity(), !isGone else { return }
        let phone = clock()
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
        let asked = lock.withLock { upkeep.deleting }
        func due(_ now: Date) -> [String] {
            PhotoCleanup.due(mine.map { (sharedID: $0.sharedID, takenAt: $0.takenAt) }, done: state.done.union(asked),
                             waiting: waiting, now: now, calendar: calendar)
                .filter { FirestoreLayout.isValidDocID($0) && $0.hasPrefix("\(uid)_") }
        }
        guard !due(phone).isEmpty || Self.isTimeToSweep(state, now: phone) else { return }
        guard let time = await server.time() else { return }
        let now = min(phone, time)
        let start: [String] = lock.withLock {
            let new = due(now).filter { !upkeep.deleting.contains($0) }
            upkeep.deleting.formUnion(new)
            return new
        }
        let before = PhotoCleanup.mineBefore(now, calendar: calendar)
        for id in start { await deletePhoto(id, ifArrivedBefore: before, uid: uid) }
        await sweepIfDue(state, uid: uid, now: now)
    }

    private func deletePhoto(_ id: String, ifArrivedBefore before: Date, uid: String) async {
        let ref = collection(FirestoreLayout.photos).document(id)
        switch await arrival(of: ref) {
        case .unknown: lock.withLock { _ = upkeep.deleting.remove(id) }   // the next reload asks again
        case .gone: noteCleanup(uid: uid) { $0.done.insert(id) }
        case .at(let date) where date < before && !isGone:
            TrackingLog.write("sync.old_photo", ["group": groupID])
            ref.delete { [weak self] error in
                guard let self else { return }
                Task {
                    // The rules also refuse to delete what isn't there: then it's done all the same.
                    var isDone = error == nil
                    if !isDone { isDone = (try? await self.server.fields(ref))?.isEmpty == true }
                    if isDone { self.noteCleanup(uid: uid) { $0.done.insert(id) } }
                }
            }
        case .at: break   // sent late: not in this run
        }
    }

    private enum Arrival { case at(Date), gone, unknown }

    /// When a photo reached the server, in the server's time. This phone's copy has that too, once it has arrived.
    private func arrival(of ref: DocumentReference) async -> Arrival {
        if let copy = try? await ref.getDocument(source: .cache), copy.exists, !copy.metadata.hasPendingWrites,
           let date = copy.data().map(Self.plain)?["createdAt"] as? Date { return .at(date) }
        guard let fields = try? await server.fields(ref) else { return .unknown }
        if fields.isEmpty { return .gone }
        return (Self.plain(fields)["createdAt"] as? Date).map(Arrival.at) ?? .unknown
    }

    private static func isTimeToSweep(_ state: PhotoCleanupState, now: Date) -> Bool {
        state.lookedAt.map { abs(now.timeIntervalSince($0)) >= 7 * 86_400 } ?? true
    }

    /// Photos nobody deleted: of someone who left, or who never opens the app. A look costs one read when there are
    /// none.
    /// - Parameter now: no later than the server's time.
    private func sweepIfDue(_ state: PhotoCleanupState, uid: String, now: Date) async {
        guard Self.isTimeToSweep(state, now: now) else { return }
        let isFirst: Bool = lock.withLock {
            guard !upkeep.isSweeping else { return false }
            upkeep.isSweeping = true
            return true
        }
        guard isFirst else { return }
        await sweep(uid: uid, now: now)
        lock.withLock { upkeep.isSweeping = false }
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
            let isNews = last.isNews(isLive)
            if isNews, isLive { Task { await self?.shareWantedDue() } }   // the connection is back
            guard isNews || !snap.documentChanges.isEmpty else { return }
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
