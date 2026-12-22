import Foundation
import FirebaseAuth
import FirebaseFirestore
import ClassDomain
import ClassSync

/// Anonymous Firebase Auth: one invisible account per install, kept in the keychain by Firebase.
/// Deleting the app can lose it, which makes this phone a new member (see docs/firebase.md).
enum FirebaseIdentity {
    static var currentUID: String? { Auth.auth().currentUser?.uid }

    static func uid() async throws -> String {
        if let user = Auth.auth().currentUser { return user.uid }
        let result = try await Auth.auth().signInAnonymously()
        TrackingLog.write("sync.signed_in", ["uid": result.user.uid])
        return result.user.uid
    }
}

enum FirebaseSyncError: Error, LocalizedError {
    case photoTooLarge(Int)
    case pictureTooLarge(Int)

    var errorDescription: String? {
        switch self {
        case .photoTooLarge(let bytes): return "Photo is \(bytes / 1000) KB; the limit is \(FirestoreLayout.maxPhotoBytes / 1000) KB."
        case .pictureTooLarge(let bytes):
            return "Picture is \(bytes / 1000) KB; the limit is \(FirestoreLayout.maxProfilePictureBytes / 1000) KB."
        }
    }
}


/// `SyncService` on Firestore for the friends test week. One instance per Crew I'm in.
///
/// Writes are offline-first: they land in Firestore's on-device cache at once and reach the server
/// whenever the phone is online, even after a relaunch. Methods therefore return without waiting for
/// the server; a rejected write is logged (`sync.write_failed`).
///
/// **Rules run here, not on the server.** Every social command runs through the shared
/// `GroupSnapshot` reducer (`GroupSnapshot+Social.swift`, the same one `FakeSync` uses) against the
/// latest observed snapshot, and only the objects it returns are written. The security rules
/// (`firebase/firestore.rules`) only check that each write is the writer's own; docs/firebase.md lists
/// what they can't check.
///
/// One listener pipeline per instance (`SnapshotHub`), started by the first `observeGroup()` or
/// command, shared by every observer, removed when the instance goes away. How much it listens to
/// is its `listenerSet` (`CrewListenerPlan`): full for the Crew on screen, light for the others.
final class FirebaseSync: SyncService, @unchecked Sendable {
    let groupID: String
    private let db: Firestore
    private let store: CircleStore
    /// Name to use if the member doc can't be read (offline before it was ever cached).
    private let fallbackDisplayName: String
    private let calendar: Calendar
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private let hub = SnapshotHub()
    private let photoCache: SharedPhotoCache
    private var listenerSetValue: ListenerSet = .full

    /// How long a command waits for the first snapshot (from the cache it is near-instant; only a
    /// phone that never synced this circle and is offline runs into it).
    static let firstSnapshotTimeout: TimeInterval = 15

    init(groupID: String, fallbackDisplayName: String, db: Firestore = Firestore.firestore(),
         store: CircleStore = CircleStore(), calendar: Calendar = .current,
         photoCache: SharedPhotoCache = .shared,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.groupID = groupID
        self.fallbackDisplayName = fallbackDisplayName
        self.db = db
        self.store = store
        self.calendar = calendar
        self.clock = now
        self.photoCache = photoCache
    }

    deinit { hub.stop() }

    /// True once this Crew's listeners are attached (one set at a time).
    var isListening: Bool { hub.isStarted }
    /// How many `observeGroup()` streams are open (Home and the social screens: two).
    var observerCount: Int { hub.observerCount }

    /// Full (the Crew on screen) or light (every other Crew), see `CrewListenerPlan`.
    var listenerSet: ListenerSet { lock.withLock { listenerSetValue } }

    /// Switches the listener set. If listeners are attached, the old set is removed and the new
    /// one attached; observers stay subscribed and get the new set's snapshots.
    func useListenerSet(_ set: ListenerSet) {
        let changed: Bool = lock.withLock {
            guard listenerSetValue != set else { return false }
            listenerSetValue = set
            return true
        }
        guard changed, hub.isStarted else { return }
        TrackingLog.write("sync.listener_set", ["group": groupID, "set": set.rawValue])
        hub.detachListeners()
        startListening()
    }

    /// Removes the listeners (observers stay subscribed, without updates). For a Crew no longer
    /// watched: the next `observeGroup()` or command attaches them again.
    func stopListening() {
        guard hub.isStarted else { return }
        TrackingLog.write("sync.listeners_released", ["group": groupID])
        hub.detachListeners()
    }

    private var groupRef: DocumentReference { db.collection(FirestoreLayout.groups).document(groupID) }
    private func collection(_ name: String) -> CollectionReference { groupRef.collection(name) }

    // MARK: - SyncService: sessions and photos

    func currentMember() async throws -> Member {
        let uid = try await FirebaseIdentity.uid()
        let doc = try? await collection(FirestoreLayout.members).document(uid).getDocument()
        if let fields = doc?.data() { return FirestoreLayout.member(id: uid, fields: Self.plain(fields)) }
        return Member(id: uid, displayName: fallbackDisplayName)
    }

    func publish(_ summaries: [SessionSummary]) async throws {
        let uid = try await FirebaseIdentity.uid()
        if let foreign = summaries.first(where: { $0.memberID != uid }) {
            throw SyncError.notCurrentMember(foreign.memberID)
        }
        let todo: [SessionSummary] = lock.withLock {
            var ledger = store.ledger(groupID: groupID, memberID: uid)
            let todo = ledger.changed(summaries)
            ledger.record(todo)
            store.saveLedger(ledger, groupID: groupID, memberID: uid)
            return todo
        }
        guard !todo.isEmpty else { return }
        TrackingLog.write("sync.publish", ["count": todo.count])
        // Same reducer step as FakeSync; skipped before the first snapshot (the listener brings it).
        _ = try? hub.apply { $0.upsert(todo) }

        let summariesRef = collection(FirestoreLayout.summaries)
        for s in todo {
            var fields = FirestoreLayout.summaryFields(s)
            fields["updatedAt"] = FieldValue.serverTimestamp()
            let docID = FirestoreLayout.summaryDocID(memberID: uid, occurrenceID: s.id)
            let key = s.key
            summariesRef.document(docID).setData(fields) { [weak self] error in
                guard let error, let self else { return }
                TrackingLog.write("sync.write_failed", ["doc": docID, "err": "\(error)"])
                self.lock.withLock {
                    var ledger = self.store.ledger(groupID: self.groupID, memberID: uid)
                    ledger.forget(key: key)
                    self.store.saveLedger(ledger, groupID: self.groupID, memberID: uid)
                }
            }
        }
    }

    /// Writes the photo (with its selfie, if any) and its feed post in one batch (the rules check the
    /// post against the photo). The post goes through the reducer's `addPost` like FakeSync's; if this
    /// phone has no snapshot yet it is written anyway and the rules decide (members only).
    ///
    /// If the batch with a selfie is refused (rules from before stage 5 not replaced yet), it is
    /// written again without the selfie, so the photo still reaches the Crew.
    func publishPhoto(_ data: Data, selfie: Data?, metadata: PhotoMetadata) async throws -> String {
        guard !data.isEmpty else { throw SyncError.emptyPhoto }
        guard data.count <= FirestoreLayout.maxPhotoBytes else { throw FirebaseSyncError.photoTooLarge(data.count) }
        try PhotoBudget.check(main: data, selfie: selfie)
        let caption = try Captions.validate(metadata.caption)
        let uid = try await FirebaseIdentity.uid()
        let id = FirestoreLayout.newPhotoDocID(memberID: uid)
        let post = FeedItem(id: FeedItem.photoID(id), memberID: uid, createdAt: metadata.takenAt,
                            kind: .photo(photoID: id, sessionID: metadata.sessionID, caption: caption))
        startListening()
        var sharePost = true
        if await hub.firstSnapshot(timeout: 2) != nil {
            sharePost = (try? hub.apply { try $0.addPost(post) }) != nil
        }

        let photoRef = collection(FirestoreLayout.photos).document(id)
        let feedRef = collection(FirestoreLayout.feed).document(id)
        let postFields = sharePost ? FirestoreLayout.postFields(post) : nil
        let db = self.db
        let write: (Data?, @escaping (Error?) -> Void) -> Void = { selfie, completion in
            var fields = FirestoreLayout.photoFields(memberID: uid, jpeg: data, selfie: selfie, metadata: metadata)
            fields["createdAt"] = FieldValue.serverTimestamp()
            let batch = db.batch()
            batch.setData(fields, forDocument: photoRef)
            if let postFields { batch.setData(postFields, forDocument: feedRef) }
            batch.commit(completion: completion)
        }
        let cache = photoCache
        let selfieKey = FirestoreLayout.selfieCacheKey(id)
        cache.store(selfie ?? FirestoreLayout.noSelfie, for: selfieKey)
        if let selfie {
            write(selfie) { error in
                guard let error else { return }
                TrackingLog.write("sync.write_failed", ["what": "photo+selfie \(id)", "err": "\(error)"])
                cache.store(FirestoreLayout.noSelfie, for: selfieKey)
                write(nil, Self.logFailure("photo \(id)"))
            }
        } else {
            write(nil, Self.logFailure("photo \(id)"))
        }
        photoCache.store(data, for: id)
        TrackingLog.write("sync.photo", ["id": id, "bytes": data.count, "selfie": selfie?.count ?? 0, "post": sharePost])
        return id
    }

    /// Latest-only stream of the circle; the current snapshot first once every listener answered.
    /// All observers share one pipeline (see `startListening`).
    func observeGroup() async -> AsyncStream<GroupSnapshot> {
        startListening()
        return hub.subscribe()
    }

    /// A shared photo's JPEG: from the cache (memory, then disk), else its `photos/{id}` doc (Firestore
    /// serves it from its own offline cache when it can). Nil for an unknown or deleted photo.
    func photoData(_ photoID: String) async throws -> Data? {
        if let cached = photoCache.data(for: photoID) { return cached }
        return try await fetchPhotoDoc(photoID)?.jpeg
    }

    /// A shared photo's selfie (stage 5): from the cache, else its photo doc (the same doc as the
    /// photo, so the first of the two calls downloads both). Nil when the photo has none.
    func selfieData(_ photoID: String) async throws -> Data? {
        if let cached = photoCache.data(for: FirestoreLayout.selfieCacheKey(photoID)) {
            return cached == FirestoreLayout.noSelfie ? nil : cached
        }
        return try await fetchPhotoDoc(photoID)?.selfie
    }

    /// Reads `photos/{id}` once and caches its JPEG and selfie (or that it has none).
    private func fetchPhotoDoc(_ photoID: String) async throws -> (jpeg: Data, selfie: Data?)? {
        guard FirestoreLayout.isValidDocID(photoID) else { return nil }
        let doc = try await collection(FirestoreLayout.photos).document(photoID).getDocument()
        guard let fields = doc.data(), let jpeg = FirestoreLayout.photoJPEG(fields: fields) else { return nil }
        photoCache.store(jpeg, for: photoID)
        let selfie = FirestoreLayout.photoSelfie(fields: fields)
        photoCache.store(selfie ?? FirestoreLayout.noSelfie, for: FirestoreLayout.selfieCacheKey(photoID))
        return (jpeg, selfie)
    }

    /// Replaces my profile pins on my member doc (through the reducer). The weekly
    /// pin cap is the phone's (`PinPolicy`); the doc keeps the newest `maxPinnedPhotos`.
    func setPinnedPhotos(_ pins: [PinnedPhoto]) async throws {
        let r = try await run { s, me, _ in
            (s.member(me)?.pinnedPhotos, try s.setPinnedPhotos(pins, for: me))
        }
        guard r.result.0 != r.result.1.pinnedPhotos else { return }
        update(collection(FirestoreLayout.members).document(r.me),
               FirestoreLayout.pinnedPhotosUpdate(r.result.1.pinnedPhotos), what: "pins")
    }

    /// Replaces (nil: removes) my picture on my member doc in this Crew. Offline-first like the
    /// other writes, and it needs no snapshot: only I write my doc. Before the owner pastes the
    /// rules that allow it, the write is refused and logged (`sync.write_failed`); nothing else breaks.
    func setProfilePicture(_ jpeg: Data?) async throws {
        if let jpeg, jpeg.count > FirestoreLayout.maxProfilePictureBytes {
            throw FirebaseSyncError.pictureTooLarge(jpeg.count)
        }
        let uid = try await FirebaseIdentity.uid()
        _ = try? hub.apply { try $0.setProfilePicture(jpeg, for: uid) }
        let value: Any
        if let jpeg { value = jpeg } else { value = FieldValue.delete() }
        update(collection(FirestoreLayout.members).document(uid),
               [FirestoreLayout.profilePictureField: value], what: "profilePicture")
    }

    /// Replaces the badges I wear on my member doc in this Crew (stage 8). Like the profile picture
    /// it needs no snapshot (only I write my doc). Before the owner pastes the stage 8 rules the
    /// write is refused and logged; nothing else breaks.
    func setWornBadges(_ kinds: [BadgeKind]) async throws {
        let worn = try WornBadges.validate(kinds)
        let uid = try await FirebaseIdentity.uid()
        _ = try? hub.apply { try $0.setWornBadges(worn, for: uid) }
        update(collection(FirestoreLayout.members).document(uid),
               FirestoreLayout.wornBadgesUpdate(worn), what: "wornBadges")
    }

    /// Withdraws my summaries with these occurrence ids from this Crew (stage 7: "Not on this week"
    /// undone before the class had a result): their docs are deleted and the ledger forgets them,
    /// so a later publish writes them again.
    func unpublish(_ summaryIDs: [String]) async throws {
        guard !summaryIDs.isEmpty else { return }
        let uid = try await FirebaseIdentity.uid()
        _ = try? hub.apply { $0.removeSummaries(summaryIDs, of: uid) }
        lock.withLock {
            var ledger = store.ledger(groupID: groupID, memberID: uid)
            for id in summaryIDs { ledger.forget(key: "\(uid)|\(id)") }
            store.saveLedger(ledger, groupID: groupID, memberID: uid)
        }
        let summariesRef = collection(FirestoreLayout.summaries)
        for id in summaryIDs {
            let docID = FirestoreLayout.summaryDocID(memberID: uid, occurrenceID: id)
            guard FirestoreLayout.isValidDocID(docID) else { continue }
            summariesRef.document(docID).delete(completion: Self.logFailure("unpublish"))
        }
        TrackingLog.write("sync.unpublish", ["count": summaryIDs.count])
    }

    /// Withdraws "Not on this week" summaries this Crew got that are gone from `mine` (all my current
    /// summaries): the mark was undone. Works from the ledger, so an undo made offline, or just before
    /// the app was closed, still reaches the Crew on the next reload.
    func withdrawUndoneNotOn(mine: [SessionSummary]) async throws {
        let uid = try await FirebaseIdentity.uid()
        let ids = lock.withLock { store.ledger(groupID: groupID, memberID: uid).undoneNotOn(mine: mine) }
        guard !ids.isEmpty else { return }
        try await unpublish(ids)
    }

    // MARK: - SyncService: social commands

    func react(_ emoji: String, to itemID: String) async throws {
        let calendar = self.calendar
        let r = try await run { s, me, now in try s.react(emoji, to: itemID, by: me, at: now, calendar: calendar) }
        guard let added = r.result else { return }
        collection(FirestoreLayout.reactions).document(FirestoreLayout.reactionDocID(added))
            .setData(FirestoreLayout.reactionFields(added), completion: Self.logFailure("reaction"))
    }

    func unreact(_ emoji: String, from itemID: String) async throws {
        let r = try await run { s, me, now in try s.unreact(emoji, from: itemID, by: me, at: now) }
        guard let removed = r.result else { return }
        collection(FirestoreLayout.reactions).document(FirestoreLayout.reactionDocID(removed))
            .delete(completion: Self.logFailure("unreact"))
    }

    func comment(_ text: String, on itemID: String) async throws -> Comment {
        let calendar = self.calendar
        guard FirestoreLayout.isValidDocID(itemID) else { throw SocialError.itemNotInFeed(itemID) }
        let r = try await run { s, me, now in
            try s.comment(id: FirestoreLayout.commentDocID(memberID: me, itemID: itemID), text: text, on: itemID,
                          by: me, at: now, calendar: calendar)
        }
        collection(FirestoreLayout.comments).document(r.result.id)
            .setData(FirestoreLayout.commentFields(r.result), completion: Self.logFailure("comment"))
        return r.result
    }

    func reply(_ text: String, to commentID: String) async throws -> Comment {
        let calendar = self.calendar
        guard FirestoreLayout.isValidDocID(commentID) else { throw SocialError.commentNotFound(commentID) }
        let r = try await run { s, me, now in
            try s.reply(id: FirestoreLayout.replyDocID(memberID: me, parentID: commentID), text: text,
                        to: commentID, by: me, at: now, calendar: calendar)
        }
        collection(FirestoreLayout.comments).document(r.result.id)
            .setData(FirestoreLayout.commentFields(r.result), completion: Self.logFailure("reply"))
        return r.result
    }

    func editComment(_ commentID: String, text: String) async throws {
        let r = try await run { s, me, now in
            (s.comments.first { $0.id == commentID }, try s.editComment(commentID, text: text, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.comments).document(commentID),
               FirestoreLayout.commentUpdate(from: before, to: r.result.1), what: "editComment")
    }

    func deleteComment(_ commentID: String) async throws {
        let r = try await run { s, me, now in
            (s.comments.first { $0.id == commentID }, try s.deleteComment(commentID, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.comments).document(commentID),
               FirestoreLayout.commentUpdate(from: before, to: r.result.1), what: "deleteComment")
    }

    func reportComment(_ commentID: String) async throws {
        let r = try await run { s, me, now in
            (s.comments.first { $0.id == commentID }, try s.reportComment(commentID, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.comments).document(commentID),
               FirestoreLayout.commentUpdate(from: before, to: r.result.1), what: "reportComment")
    }

    func proposeAgreement(_ text: String) async throws -> SettingProposal {
        try await propose(.agreement(text: text))
    }

    func proposeSeason(_ season: Season?) async throws -> SettingProposal {
        try await propose(.season(season))
    }

    func acceptProposal(_ proposalID: String) async throws {
        let calendar = self.calendar
        let r = try await run { s, me, now in
            (s.proposal(proposalID), try s.acceptProposal(proposalID, by: me, at: now, calendar: calendar))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.proposals).document(proposalID),
               FirestoreLayout.proposalUpdate(from: before, to: r.result.1, at: r.now), what: "accept")
    }

    /// Writes `signatures/{my uid}` once (the reducer makes signing twice a no-op), with my drawn
    /// signature when there is one. If that write is refused (rules from before stage 8), it is
    /// written again without the strokes, so I'm still in the bet.
    func signAgreement(strokes: SignatureStrokes?) async throws {
        let calendar = self.calendar
        let r = try await run { s, me, now in
            try s.signAgreement(by: me, strokes: strokes, at: now, calendar: calendar)
        }
        guard let signature = r.result else { return }
        let ref = collection(FirestoreLayout.signatures).document(r.me)
        guard signature.strokes != nil else {
            ref.setData(FirestoreLayout.signatureFields(signature), completion: Self.logFailure("sign"))
            return
        }
        var dateOnly = signature
        dateOnly.strokes = nil
        let fallback = FirestoreLayout.signatureFields(dateOnly)
        ref.setData(FirestoreLayout.signatureFields(signature)) { error in
            guard let error else { return }
            TrackingLog.write("sync.write_failed", ["what": "sign+strokes", "err": "\(error)"])
            ref.setData(fallback, completion: Self.logFailure("sign"))
        }
    }

    /// Shows a badge on my own photo post (nil removes it): an update of the post's `badge` field
    /// only, which the rules allow its author alone.
    func setPostBadge(_ badge: BadgeKind?, on itemID: String) async throws {
        let r = try await run { s, me, _ in try s.setPostBadge(badge, on: itemID, by: me) }
        guard let docID = FirestoreLayout.postDocID(r.result) else { return }
        let value: Any
        if let badge { value = badge.rawValue } else { value = FieldValue.delete() }
        update(collection(FirestoreLayout.feed).document(docID), [FirestoreLayout.postBadgeField: value],
               what: "postBadge")
    }

    func declineProposal(_ proposalID: String) async throws {
        let r = try await run { s, me, now in
            (s.proposal(proposalID), try s.declineProposal(proposalID, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.proposals).document(proposalID),
               FirestoreLayout.proposalUpdate(from: before, to: r.result.1, at: r.now), what: "decline")
    }

    func postCancellation(_ request: CancellationRequest) async throws -> Cancellation {
        let r = try await run { s, me, now in
            try s.postCancellation(id: FirestoreLayout.newDocID(memberID: me), request, by: me, at: now)
        }
        collection(FirestoreLayout.cancellations).document(r.result.id)
            .setData(FirestoreLayout.cancellationFields(r.result), completion: Self.logFailure("cancellation"))
        return r.result
    }

    func challengeCancellation(_ cancellationID: String, reason: String?) async throws {
        let r = try await run { s, me, now in
            (s.cancellation(cancellationID),
             try s.challengeCancellation(cancellationID, reason: reason, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.cancellations).document(cancellationID),
               FirestoreLayout.cancellationUpdate(from: before, to: r.result.1), what: "challenge")
    }

    func voteOnCancellation(_ cancellationID: String, keep: Bool) async throws {
        let r = try await run { s, me, now in
            (s.cancellation(cancellationID),
             try s.voteOnCancellation(cancellationID, keep: keep, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.cancellations).document(cancellationID),
               FirestoreLayout.cancellationUpdate(from: before, to: r.result.1), what: "vote")
    }

    // MARK: - Command plumbing

    /// Signs in, waits for the first snapshot, then runs `command` on it through the hub (as me, at
    /// the injected clock). Throws the reducer's `SocialError`, or `SnapshotHubError.notSyncedYet`.
    private func run<T>(_ command: (inout GroupSnapshot, _ me: String, _ now: Date) throws -> T)
        async throws -> (result: T, me: String, now: Date) {
        let me = try await FirebaseIdentity.uid()
        startListening()
        guard await hub.firstSnapshot(timeout: Self.firstSnapshotTimeout) != nil else {
            throw SnapshotHubError.notSyncedYet
        }
        let now = clock()
        let result = try hub.apply { try command(&$0, me, now) }
        return (result, me, now)
    }

    private func propose(_ change: SettingProposal.Change) async throws -> SettingProposal {
        let calendar = self.calendar
        let r = try await run { s, me, now in
            (s.proposals, s.signature(me),
             try s.propose(id: FirestoreLayout.newDocID(memberID: me), change: change, by: me,
                           at: now, calendar: calendar), s.signature(me))
        }
        let (before, signedBefore, changed, signedAfter) = r.result
        let batch = db.batch()
        // The first Agreement in a Crew with no bet: proposing it signs it (`Bet` rule 5).
        if signedBefore == nil, let signature = signedAfter {
            batch.setData(FirestoreLayout.signatureFields(signature),
                          forDocument: collection(FirestoreLayout.signatures).document(r.me))
        }
        for (i, p) in changed.enumerated() {
            let ref = collection(FirestoreLayout.proposals).document(p.id)
            if i == 0 {
                batch.setData(FirestoreLayout.proposalFields(p), forDocument: ref)
            } else if let old = before.first(where: { $0.id == p.id }) {
                // Superseded: only `outcome` and `closedAt` change.
                let u = FirestoreLayout.proposalUpdate(from: old, to: p, at: r.now)
                if !u.isEmpty { batch.updateData(u, forDocument: ref) }
            }
        }
        batch.commit(completion: Self.logFailure("proposal"))
        return changed[0]
    }

    /// Dotted keys are field paths, so the update touches only those map entries.
    private func update(_ ref: DocumentReference, _ fields: [String: Any], what: String) {
        guard !fields.isEmpty else { return }
        ref.updateData(fields, completion: Self.logFailure(what))
    }

    private static func logFailure(_ what: String) -> (Error?) -> Void {
        { error in
            if let error { TrackingLog.write("sync.write_failed", ["what": what, "err": "\(error)"]) }
        }
    }

    // MARK: - Listeners

    /// The listeners of the current `listenerSet` (`CrewListenerPlan`) feeding one `SnapshotAssembler`:
    ///
    /// | listener | full set (the Crew on screen) | light set (every other Crew) |
    /// | --- | --- | --- |
    /// | group doc, members | all (one doc per person) | same |
    /// | summaries | all (scoring needs the whole term) | `scheduledStart` ≥ this Monday − 2 days |
    /// | cancellations, proposals, signatures | all (scoring, the settings in force and the bet need the history; a few docs) | none |
    /// | feed | `createdAt` ≥ last week's Monday − 2 days (the feed shows this week; the recap ranks last week's) | `createdAt` ≥ this Monday − 2 days |
    /// | reactions, comments | as the feed | none |
    ///
    /// Each listener reads its docs once when attached, then only changes, so keep this one pipeline
    /// alive (AppDataModel's observer) rather than re-creating it: the free tier allows 50 000 reads a
    /// day. A social listener that fails (e.g. the owner hasn't pasted the new rules yet) counts as
    /// empty, so sessions keep syncing.
    private func startListening() {
        guard let attachment = hub.claimAttachment() else { return }
        let set = listenerSet
        let assembler = SnapshotAssembler(groupID: groupID, calendar: calendar, set: set)
        let hub = self.hub
        let deliver: (GroupSnapshot?) -> Void = { if let s = $0 { hub.receive(s, attachment: attachment) } }

        var regs: [ListenerRegistration] = []
        for q in CrewListenerPlan.queries(set, now: clock(), calendar: calendar) {
            regs.append(register(q, assembler: assembler, deliver: deliver))
        }
        TrackingLog.write("sync.observe", ["group": groupID, "set": set.rawValue])
        let all = regs
        hub.onStop({ all.forEach { $0.remove() } }, attachment: attachment)
    }

    /// `name`, narrowed to `q`'s window when it has one.
    private func query(_ name: String, _ q: ListenerQuery) -> Query {
        let all: Query = collection(name)
        guard let field = q.field, let since = q.since else { return all }
        return all.whereField(field, isGreaterThanOrEqualTo: Timestamp(date: since))
    }

    private func register(_ q: ListenerQuery, assembler: SnapshotAssembler,
                          deliver: @escaping (GroupSnapshot?) -> Void) -> ListenerRegistration {
        switch q.listener {
        case .group:
            return groupRef.addSnapshotListener { snap, error in
                if let error { TrackingLog.write("sync.listen_failed", ["what": "group", "err": "\(error)"]); return }
                guard let fields = snap?.data() else { return }
                deliver(assembler.update(groupFields: Self.plain(fields)))
            }
        case .members:
            return Self.listen(query(FirestoreLayout.members, q), "members", required: true, deliver: deliver) {
                assembler.update(members: $0.map { FirestoreLayout.member(id: $0.id, fields: $0.fields) })
            }
        case .summaries:
            return Self.listen(query(FirestoreLayout.summaries, q), "summaries", required: true, deliver: deliver) {
                assembler.update(summaries: $0.compactMap { FirestoreLayout.summary(fields: $0.fields) })
            }
        case .cancellations:
            return Self.listen(query(FirestoreLayout.cancellations, q), "cancellations", deliver: deliver) {
                assembler.update(cancellations: $0.compactMap { FirestoreLayout.cancellation(id: $0.id, fields: $0.fields) })
            }
        case .proposals:
            return Self.listen(query(FirestoreLayout.proposals, q), "proposals", deliver: deliver) { docs in
                var acceptedAt: [String: Date] = [:]
                let proposals = docs.compactMap { d -> SettingProposal? in
                    guard let p = FirestoreLayout.proposal(id: d.id, fields: d.fields) else { return nil }
                    acceptedAt[p.id] = FirestoreLayout.lastAcceptance(fields: d.fields)
                    return p
                }
                return assembler.update(proposals: proposals, acceptedAt: acceptedAt)
            }
        case .signatures:
            return Self.listen(query(FirestoreLayout.signatures, q), "signatures", deliver: deliver) {
                assembler.update(signatures: $0.compactMap { FirestoreLayout.signature(id: $0.id, fields: $0.fields) })
            }
        case .feed:
            return Self.listen(query(FirestoreLayout.feed, q), "feed", deliver: deliver) {
                assembler.update(posts: $0.compactMap { FirestoreLayout.post(id: $0.id, fields: $0.fields) })
            }
        case .reactions:
            return Self.listen(query(FirestoreLayout.reactions, q), "reactions", deliver: deliver) {
                assembler.update(reactions: $0.compactMap { FirestoreLayout.reaction(fields: $0.fields) })
            }
        case .comments:
            return Self.listen(query(FirestoreLayout.comments, q), "comments", deliver: deliver) {
                assembler.update(comments: $0.compactMap { FirestoreLayout.comment(id: $0.id, fields: $0.fields) })
            }
        }
    }

    private static func listen(_ query: Query, _ what: String, required: Bool = false,
                               deliver: @escaping (GroupSnapshot?) -> Void,
                               _ decode: @escaping ([(id: String, fields: [String: Any])]) -> GroupSnapshot?)
        -> ListenerRegistration {
        query.addSnapshotListener { snap, error in
            if let error {
                TrackingLog.write("sync.listen_failed", ["what": what, "err": "\(error)"])
                if !required { deliver(decode([])) }
                return
            }
            guard let snap else { return }
            deliver(decode(snap.documents.map { (id: $0.documentID, fields: plain($0.data())) }))
        }
    }

    /// Firestore hands back Timestamps (also inside maps); the pure layout code works with `Date`.
    static func plain(_ fields: [String: Any]) -> [String: Any] {
        fields.mapValues(plainValue)
    }

    private static func plainValue(_ value: Any) -> Any {
        if let t = value as? Timestamp { return t.dateValue() }
        if let m = value as? [String: Any] { return plain(m) }
        if let a = value as? [Any] { return a.map(plainValue) }
        return value
    }
}
