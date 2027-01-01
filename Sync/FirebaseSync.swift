import Foundation
import FirebaseAuth
import FirebaseFirestore
import ClassDomain
import ClassSync

/// Anonymous Firebase Auth: one invisible account per install, kept in the keychain by Firebase.
/// Deleting the app can lose it, which makes this phone a new member (see docs/firebase.md).
enum FirebaseIdentity {
    static var currentUID: String? { Auth.auth().currentUser?.uid }

    private static let signIn = SignIn(current: { FirebaseIdentity.currentUID }) {
        let result = try await Auth.auth().signInAnonymously()
        TrackingLog.write("sync.signed_in", ["uid": result.user.uid])
        return result.user.uid
    }

    static func uid() async throws -> String { try await signIn.uid() }
}

enum FirebaseSyncError: Error, LocalizedError {
    case photoTooLarge(Int)
    case pictureTooLarge(Int)

    var errorDescription: String? {
        switch self {
        case .photoTooLarge: return "That photo is too large to share. Take it again."
        case .pictureTooLarge: return "That picture is too large. Try another one."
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
/// is its `listenerSet` (`CrewListenerPlan`): full for the Crew on screen, light for the others, plus
/// reactions and comments while somebody holds them (`holdConversations`).
///
/// **Refused writes.** Rules from before stages 5, 7 and 8 refuse a selfie, drawn strokes and the "Not
/// on this week" flag. Those writes are remembered (`PendingWrites`) until the server has them; a
/// refused one is sent again without its optional part, in this run or after a relaunch
/// (`settlePending`), so the photo or the signature itself is never lost. Rules from before songs refuse a post
/// with one: it goes out without the song, and once the server has it the author is told
/// (`SharedPhotoArchive.songLeftOut`). A photo I delete is remembered the
/// same way until the server says it's gone.
final class FirebaseSync: SyncService, @unchecked Sendable {
    let groupID: String
    private let db: Firestore
    let store: CircleStore
    /// Name to use if the member doc can't be read (offline before it was ever cached).
    private let fallbackDisplayName: String
    let calendar: Calendar
    let clock: @Sendable () -> Date
    /// Guards what's in memory here: the listeners and `hasLeft`. Screens take it while they are being drawn
    /// (`useListenerSet`), so whoever holds it must not call anything that can wait for a screen. Writing to
    /// `UserDefaults` does: it tells SwiftUI's `@AppStorage` before it returns.
    let lock = NSLock()
    /// Guards the lists kept in `store` (`PublishLedger`, `PendingWrites`), `inFlight` and `isSettling`, also
    /// while they are written. Never take it on the main thread, not even in Firestore's completion handlers:
    /// whoever holds it can be waiting for SwiftUI, and SwiftUI for the main thread. Nor while holding `lock`
    /// (the other way round is fine).
    let savedLock = NSLock()
    private let hub = SnapshotHub()
    private let photoCache: SharedPhotoCache
    private var listenerSetValue: ListenerSet = .full
    private var pipeline: Pipeline?
    /// How many want this Crew's reactions and comments right now.
    private var conversationHolds = 0
    /// Pending writes sent in this run and not answered yet: their completion handler settles them.
    private var inFlight: Set<String> = []
    private var isSettling = false
    /// I left this Crew (`markLeft`).
    private(set) var hasLeft = false
    /// `FirebaseSync+Upkeep`. Guarded by `lock`.
    var upkeep = Upkeep()
    /// Told when the server says I'm no longer in this Crew, though I didn't leave. Set right after it's made.
    var onRemoved: (@Sendable (_ groupID: String) async -> Void)?
    /// Told the invite code the Crew has, each time its document is read. Set right after it's made.
    var onInviteCode: (@Sendable (_ groupID: String, _ code: String) async -> Void)?
    var isGone: Bool { lock.withLock { hasLeft } }
    let identity: @Sendable () async throws -> String
    let server: ServerLookup
    private let archive: SharedPhotoArchive

    /// How long a command waits for the first snapshot (from the cache it is near-instant; only a
    /// phone that never synced this circle and is offline runs into it).
    static let firstSnapshotTimeout: TimeInterval = 15

    init(groupID: String, fallbackDisplayName: String, db: Firestore = Firestore.firestore(),
         store: CircleStore = CircleStore(), calendar: Calendar = .current,
         photoCache: SharedPhotoCache = .shared, archive: SharedPhotoArchive = .phone,
         identity: @escaping @Sendable () async throws -> String = { try await FirebaseIdentity.uid() },
         server: ServerLookup = ServerLookup(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.groupID = groupID
        self.fallbackDisplayName = fallbackDisplayName
        self.db = db
        self.store = store
        self.calendar = calendar
        self.clock = now
        self.photoCache = photoCache
        self.archive = archive
        self.identity = identity
        self.server = server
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

    /// I left this Crew. From here on this instance saves and publishes nothing, whatever it was in the
    /// middle of: a write it was settling can't come back and go out after I rejoin (that gets a new
    /// instance). The caller then clears what was saved (`clearSaved`).
    func markLeft() { lock.withLock { hasLeft = true } }

    /// Forgets what this phone kept for this Crew, after `markLeft`. It waits for a save that had already
    /// begun, which would otherwise come after it. Async, like everything that takes `savedLock`: that keeps
    /// it off the main thread, as long as the build doesn't turn on `NonisolatedNonsendingByDefault`.
    func clearSaved(uid: String) async {
        savedLock.withLock {
            store.clear(groupID: groupID, memberID: uid)
        }
        await archive.forgetSongNotice(nil, groupID)
    }

    /// Returns once the server has answered everything sent so far. Offline: not before there is a connection.
    func waitUntilSent() async { try? await server.waitForQueue(db) }

    private var groupRef: DocumentReference { db.collection(FirestoreLayout.groups).document(groupID) }
    func collection(_ name: String) -> CollectionReference { groupRef.collection(name) }

    // MARK: - SyncService: sessions and photos

    func currentMember() async throws -> Member {
        let uid = try await identity()
        let doc = try? await collection(FirestoreLayout.members).document(uid).getDocument()
        if let fields = doc?.data() { return FirestoreLayout.member(id: uid, fields: Self.plain(fields)) }
        return Member(id: uid, displayName: fallbackDisplayName)
    }

    func publish(_ summaries: [SessionSummary]) async throws {
        let uid = try await identity()
        if let foreign = summaries.first(where: { $0.memberID != uid }) {
            throw SyncError.notCurrentMember(foreign.memberID)
        }
        let todo: [SessionSummary] = savedLock.withLock {
            guard !isGone else { return [] }
            var ledger = store.ledger(groupID: groupID, memberID: uid)
            let week = Scoring.weekInterval(containing: clock(), calendar: calendar)
            let todo = ledger.changed(summaries, weekStart: week.start)
            // A "Not on this week" flag is remembered until the server has it; any other version of
            // that class's summary replaces it.
            var pending = store.pending(groupID: groupID, memberID: uid)
            for s in todo {
                if s.notOnThisWeek {
                    pending.put(PendingWrite(notOnSummaryID: s.id))
                    inFlight.insert(PendingWrite.notOnID(s.id))
                } else {
                    pending.remove(PendingWrite.notOnID(s.id))
                }
            }
            store.savePending(pending, groupID: groupID, memberID: uid)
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
            let flagID = s.notOnThisWeek ? PendingWrite.notOnID(s.id) : nil
            summariesRef.document(docID).setData(fields) { [weak self] error in
                guard let self else { return }
                if let error {
                    TrackingLog.write("sync.write_failed", ["doc": docID, "err": "\(error)"])
                    _ = SyncTrouble.explain(error, what: "class")
                }
                let isRefused = error != nil
                guard isRefused || flagID != nil else { return }
                // Not here: this is the main thread (`savedLock`).
                Task {
                    if isRefused { self.forgetPublished(key, uid: uid) }
                    if let flagID { self.forgetPending(flagID, uid: uid) }
                }
            }
        }
    }

    /// Writes the photo (with its selfie, if any) and its feed post in one batch (the rules check the
    /// post against the photo). The post goes through the reducer's `addPost` like FakeSync's; if this
    /// phone has no snapshot yet it is written anyway and the rules decide (members only).
    ///
    /// Remembered until the server has it. If the batch with a selfie is refused (rules from before
    /// stage 5 not replaced yet), it is written again without the selfie under the same ids, also when
    /// the app was closed in between (`settlePending`), so the photo still reaches the Crew. The same goes for a
    /// song, which is left out first (`PendingWrite`).
    func publishPhoto(_ data: Data, selfie: Data?, metadata: PhotoMetadata) async throws -> String {
        guard !data.isEmpty else { throw SyncError.emptyPhoto }
        guard data.count <= FirestoreLayout.maxPhotoBytes else { throw FirebaseSyncError.photoTooLarge(data.count) }
        try PhotoBudget.check(main: data, selfie: selfie)
        var metadata = metadata
        metadata.caption = try Captions.validate(metadata.caption)
        let uid = try await identity()
        let id = FirestoreLayout.newPhotoDocID(memberID: uid)
        let post = Self.photoPost(id, uid: uid, metadata: metadata)
        startListening()
        var sharePost = true
        if await hub.firstSnapshot(timeout: 2) != nil {
            sharePost = (try? hub.apply { try $0.addPost(post) }) != nil
        }

        photoCache.store(data, for: id)
        photoCache.store(selfie ?? FirestoreLayout.noSelfie, for: FirestoreLayout.selfieCacheKey(id))
        let pending = PendingWrite(photoID: id, metadata: metadata, hasPost: sharePost)
        remember(pending, uid: uid)
        writePhoto(id, uid: uid, jpeg: data, selfie: selfie, metadata: metadata, hasPost: sharePost,
                   completion: answer(to: pending, uid: uid))
        TrackingLog.write("sync.photo", ["id": id, "bytes": data.count, "selfie": selfie?.count ?? 0, "post": sharePost,
                                         "song": metadata.song != nil])
        return id
    }

    /// Deletes my photo here: its feed post first (that's what friends see), then the photo with its selfie. My
    /// own photo is known by its id (it starts with my uid), so this needs no snapshot and works offline.
    ///
    /// Remembered until the server has neither any more, also after a relaunch (`settlePending`), and it takes
    /// the place of a post that was still waiting, so that one is never sent again. The archive then stops
    /// counting the photo as posted here, and the reload that comes with it publishes my summary without its id.
    func deletePhoto(_ photoID: String) async throws {
        let uid = try await identity()
        guard FirestoreLayout.isValidDocID(photoID), photoID.hasPrefix("\(uid)_") else { throw SocialError.notYourPhoto }
        guard !isGone else { throw SocialError.notAMember(uid) }
        let deletion = PendingWrite(deletingPhotoID: photoID)
        remember(deletion, uid: uid)   // first: from here on nothing sends the photo again
        _ = try? hub.apply { try $0.deletePhoto(photoID, by: uid) }
        sendDeletion(deletion, of: photoID, uid: uid)
        forgetCached(photoID)
        TrackingLog.write("sync.photo_deleted", ["group": groupID, "id": photoID])
        await archive.notShared(photoID, groupID)
        await archive.forgetSongNotice(photoID, groupID)
    }

    /// Two writes, not a batch: the rules refuse deleting a doc that isn't there, and one of the two may not be
    /// (a photo without a post, or one that never arrived). Refused or not, `settle` then looks what's left.
    private func sendDeletion(_ deletion: PendingWrite, of photoID: String, uid: String) {
        let answers = BothAnswers(answer(to: deletion, uid: uid))
        collection(FirestoreLayout.feed).document(photoID).delete { answers.add($0) }
        collection(FirestoreLayout.photos).document(photoID).delete { answers.add($0) }
    }

    /// Waits for the answers to two writes, then passes on the first error, if any.
    private final class BothAnswers: @unchecked Sendable {
        private let lock = NSLock()
        private var left = 2
        private var error: Error?
        private let completion: @Sendable (Error?) -> Void

        init(_ completion: @escaping @Sendable (Error?) -> Void) { self.completion = completion }

        func add(_ error: Error?) {
            let (isLast, first): (Bool, Error?) = lock.withLock {
                left -= 1
                self.error = self.error ?? error
                return (left == 0, self.error)
            }
            if isLast { completion(first) }
        }
    }

    private func forgetCached(_ photoID: String) {
        photoCache.remove(photoID)
        photoCache.remove(FirestoreLayout.selfieCacheKey(photoID))
    }

    /// Friends deleted these photos: this phone lets go of its copies. Not of mine: a photo of my own also
    /// leaves the list when the server refuses it, and then it's sent again from here.
    private func forgetFriendsPhotos(_ photoIDs: [String]) async {
        guard let uid = try? await identity() else { return }
        for id in photoIDs where !id.hasPrefix("\(uid)_") { forgetCached(id) }
    }

    private static func photoPost(_ id: String, uid: String, metadata: PhotoMetadata) -> FeedItem {
        FeedItem(id: FeedItem.photoID(id), memberID: uid, createdAt: metadata.takenAt,
                 kind: .photo(photoID: id, sessionID: metadata.sessionID, caption: metadata.caption),
                 song: metadata.song)
    }

    private func writePhoto(_ id: String, uid: String, jpeg: Data, selfie: Data?, metadata: PhotoMetadata,
                            hasPost: Bool, completion: @escaping @Sendable (Error?) -> Void) {
        var fields = FirestoreLayout.photoFields(memberID: uid, jpeg: jpeg, selfie: selfie, metadata: metadata)
        fields["createdAt"] = FieldValue.serverTimestamp()
        let batch = db.batch()
        batch.setData(fields, forDocument: collection(FirestoreLayout.photos).document(id))
        if hasPost, let post = FirestoreLayout.postFields(Self.photoPost(id, uid: uid, metadata: metadata)) {
            batch.setData(post, forDocument: collection(FirestoreLayout.feed).document(id))
        }
        batch.commit(completion: completion)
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
        let uid = try await identity()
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
        let uid = try await identity()
        _ = try? hub.apply { try $0.setWornBadges(worn, for: uid) }
        update(collection(FirestoreLayout.members).document(uid),
               FirestoreLayout.wornBadgesUpdate(worn), what: "wornBadges")
    }

    /// Withdraws my summaries with these occurrence ids from this Crew (stage 7: "Not on this week"
    /// undone before the class had a result): their docs are deleted and the ledger forgets them,
    /// so a later publish writes them again.
    func unpublish(_ summaryIDs: [String]) async throws {
        guard !summaryIDs.isEmpty else { return }
        let uid = try await identity()
        guard !isGone else { return }
        _ = try? hub.apply { $0.removeSummaries(summaryIDs, of: uid) }
        for id in summaryIDs { forgetPending(PendingWrite.notOnID(id), uid: uid) }
        let isMine: Bool = savedLock.withLock {
            guard !isGone else { return false }   // left meanwhile, and maybe joined again
            var ledger = store.ledger(groupID: groupID, memberID: uid)
            for id in summaryIDs { ledger.forget(key: "\(uid)|\(id)") }
            store.saveLedger(ledger, groupID: groupID, memberID: uid)
            return true
        }
        guard isMine else { return }
        let summariesRef = collection(FirestoreLayout.summaries)
        for id in summaryIDs {
            let docID = FirestoreLayout.summaryDocID(memberID: uid, occurrenceID: id)
            guard FirestoreLayout.isValidDocID(docID) else { continue }
            summariesRef.document(docID).delete(completion: Self.logFailure("unpublish"))
        }
        TrackingLog.write("sync.unpublish", ["count": summaryIDs.count])
    }

    /// What this Crew was sent last about each of my classes, by `SessionSummary.key`.
    func sentSummaries() async throws -> [String: SessionSummary] {
        let uid = try await identity()
        return savedLock.withLock { store.ledger(groupID: groupID, memberID: uid).written }
    }

    /// Withdraws "Not on this week" summaries this Crew got that are gone from `mine` (all my current
    /// summaries): the mark was undone. Works from the ledger, so an undo made offline, or just before
    /// the app was closed, still reaches the Crew on the next reload.
    func withdrawUndoneNotOn(mine: [SessionSummary]) async throws {
        let uid = try await identity()
        let ids = savedLock.withLock { store.ledger(groupID: groupID, memberID: uid).undoneNotOn(mine: mine) }
        guard !ids.isEmpty else { return }
        try await unpublish(ids)
    }

    // MARK: - SyncService: social commands

    func react(_ emoji: String, to itemID: String) async throws {
        let calendar = self.calendar
        let r = try await run(needs: .conversations) { s, me, now in
            try s.react(emoji, to: itemID, by: me, at: now, calendar: calendar)
        }
        guard let added = r.result else { return }
        collection(FirestoreLayout.reactions).document(FirestoreLayout.reactionDocID(added))
            .setData(FirestoreLayout.reactionFields(added), completion: Self.logFailure("reaction"))
    }

    func unreact(_ emoji: String, from itemID: String) async throws {
        let r = try await run(needs: .conversations) { s, me, now in try s.unreact(emoji, from: itemID, by: me, at: now) }
        guard let removed = r.result else { return }
        collection(FirestoreLayout.reactions).document(FirestoreLayout.reactionDocID(removed))
            .delete(completion: Self.logFailure("unreact"))
    }

    func comment(_ text: String, on itemID: String) async throws -> Comment {
        let calendar = self.calendar
        guard FirestoreLayout.isValidDocID(itemID) else { throw SocialError.itemNotInFeed(itemID) }
        let r = try await run(needs: .conversations) { s, me, now in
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
        let r = try await run(needs: .conversations) { s, me, now in
            try s.reply(id: FirestoreLayout.replyDocID(memberID: me, parentID: commentID), text: text,
                        to: commentID, by: me, at: now, calendar: calendar)
        }
        collection(FirestoreLayout.comments).document(r.result.id)
            .setData(FirestoreLayout.commentFields(r.result), completion: Self.logFailure("reply"))
        return r.result
    }

    func editComment(_ commentID: String, text: String) async throws {
        let r = try await run(needs: .conversations) { s, me, now in
            (s.comments.first { $0.id == commentID }, try s.editComment(commentID, text: text, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.comments).document(commentID),
               FirestoreLayout.commentUpdate(from: before, to: r.result.1), what: "editComment")
    }

    func deleteComment(_ commentID: String) async throws {
        let r = try await run(needs: .conversations) { s, me, now in
            (s.comments.first { $0.id == commentID }, try s.deleteComment(commentID, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.comments).document(commentID),
               FirestoreLayout.commentUpdate(from: before, to: r.result.1), what: "deleteComment")
    }

    func reportComment(_ commentID: String) async throws {
        let r = try await run(needs: .conversations) { s, me, now in
            (s.comments.first { $0.id == commentID }, try s.reportComment(commentID, by: me, at: now))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.comments).document(commentID),
               FirestoreLayout.commentUpdate(from: before, to: r.result.1), what: "reportComment")
    }

    /// The proposal and, when it signs me in, my signature go in one batch. If that is refused with
    /// strokes (rules from before stage 8), it is written again with a date-only signature, so the bet
    /// itself always goes through.
    /// `seen` is checked by the reducer against what this phone has right now; nothing is written then.
    func proposeAgreement(_ text: String, strokes: SignatureStrokes?, seen: String?) async throws -> SettingProposal {
        try await propose(.agreement(text: text), strokes: strokes, seen: seen)
    }

    func proposeSeason(_ season: Season?) async throws -> SettingProposal {
        try await propose(.season(season))
    }

    func acceptProposal(_ proposalID: String) async throws {
        let calendar = self.calendar
        let r = try await run(needs: .bet) { s, me, now in
            (s.proposal(proposalID), try s.acceptProposal(proposalID, by: me, at: now, calendar: calendar))
        }
        guard let before = r.result.0 else { return }
        update(collection(FirestoreLayout.proposals).document(proposalID),
               FirestoreLayout.proposalUpdate(from: before, to: r.result.1, at: r.now), what: "accept")
    }

    /// Writes `signatures/{my uid}` once, with my drawn signature when there is one. Signing twice is
    /// a no-op, or `SocialError.alreadySigned` with strokes. If the write is refused (rules from before
    /// stage 8), it is written again without the strokes, so I'm still in the bet. `seen` is checked by
    /// the reducer against what this phone has right now; nothing is written then.
    func signAgreement(strokes: SignatureStrokes?, seen: String?) async throws {
        let calendar = self.calendar
        let r = try await run(needs: .bet) { s, me, now in
            try s.signAgreement(by: me, strokes: strokes, seen: seen, at: now, calendar: calendar)
        }
        guard let signature = r.result else { return }
        let pending = PendingWrite(signature: signature)
        remember(pending, uid: r.me)
        collection(FirestoreLayout.signatures).document(r.me)
            .setData(FirestoreLayout.signatureFields(signature), completion: answer(to: pending, uid: r.me))
    }

    /// Shows a badge on my own photo post, at `position` (nil: the default corner); a nil badge
    /// removes both. It updates only those two fields of the post, which the rules allow its author
    /// alone.
    ///
    /// My own photo is known by its id (it starts with my uid), so this needs no snapshot: a badge
    /// earned on Monday also reaches last week's photo in a Crew that is only followed from this Monday.
    func setPostBadge(_ badge: BadgeKind?, at position: BadgePosition?, on itemID: String) async throws {
        let uid = try await identity()
        guard let docID = FirestoreLayout.photoDocID(itemID: itemID), docID.hasPrefix("\(uid)_") else {
            // Not mine, or not a photo: the reducer says which.
            _ = try await run { s, me, _ in try s.setPostBadge(badge, at: position, on: itemID, by: me) }
            return
        }
        _ = try? hub.apply { try $0.setPostBadge(badge, at: position, on: itemID, by: uid) }
        var fields: [String: Any] = [FirestoreLayout.postBadgeField: FieldValue.delete(),
                                     FirestoreLayout.badgePositionField: FieldValue.delete()]
        if let badge {
            fields[FirestoreLayout.postBadgeField] = badge.rawValue
            if let position { fields[FirestoreLayout.badgePositionField] = FirestoreLayout.badgePositionFields(position) }
        }
        update(collection(FirestoreLayout.feed).document(docID), fields, what: "postBadge")
    }

    func declineProposal(_ proposalID: String) async throws {
        let r = try await run(needs: .bet) { s, me, now in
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

    /// Signs in, waits for the first snapshot that has `parts`, then runs `command` on it through the
    /// hub (as me, at the injected clock). Throws the reducer's `SocialError`, or
    /// `SnapshotHubError.notSyncedYet`.
    ///
    /// In a Crew that isn't on screen the reactions and comments are loaded for the command if nobody
    /// holds them already. The bet isn't: its commands are for the Crew on screen and throw
    /// `SocialError.notLoaded` elsewhere.
    private func run<T>(needs parts: SnapshotParts = [],
                        _ command: (inout GroupSnapshot, _ me: String, _ now: Date) throws -> T)
        async throws -> (result: T, me: String, now: Date) {
        let me = try await identity()
        if parts.contains(.bet), listenerSet == .light { throw SocialError.notLoaded }
        // A listener that was refused never answers again: try with new ones.
        if hub.needsNewListeners(for: parts) { hub.detachListeners() }
        if parts.contains(.conversations) { holdConversations() }
        defer { if parts.contains(.conversations) { releaseConversations() } }
        startListening()
        guard await hub.firstSnapshot(timeout: Self.firstSnapshotTimeout, with: parts) != nil else {
            throw hub.failure ?? SnapshotHubError.notSyncedYet
        }
        let now = clock()
        let result = try hub.apply { try command(&$0, me, now) }
        return (result, me, now)
    }

    private func propose(_ change: SettingProposal.Change, strokes: SignatureStrokes? = nil,
                         seen: String? = nil) async throws -> SettingProposal {
        let calendar = self.calendar
        let r = try await run(needs: .bet) { s, me, now in
            (s.signature(me),
             try s.propose(id: FirestoreLayout.newDocID(memberID: me), change: change, by: me, strokes: strokes,
                           seen: seen, at: now, calendar: calendar), s.signature(me))
        }
        let (signedBefore, changed, signedAfter) = r.result
        let proposal = changed[0], superseded = Array(changed.dropFirst())
        // The first Agreement in a Crew with no bet: proposing it signs it (`Bet` rule 5).
        let signature = signedBefore == nil ? signedAfter : nil
        let completion: @Sendable (Error?) -> Void
        if let signature, signature.strokes != nil {
            let pending = PendingWrite(proposal: proposal, superseded: superseded, signature: signature)
            remember(pending, uid: r.me)
            completion = answer(to: pending, uid: r.me)
        } else {
            completion = Self.logFailure("proposal")
        }
        writeProposal(proposal, superseded: superseded, signature: signature, uid: r.me, completion: completion)
        return proposal
    }

    private func writeProposal(_ proposal: SettingProposal, superseded: [SettingProposal], signature: AgreementSignature?,
                               uid: String, completion: @escaping @Sendable (Error?) -> Void) {
        let batch = db.batch()
        if let signature {
            batch.setData(FirestoreLayout.signatureFields(signature),
                          forDocument: collection(FirestoreLayout.signatures).document(uid))
        }
        let proposals = collection(FirestoreLayout.proposals)
        batch.setData(FirestoreLayout.proposalFields(proposal), forDocument: proposals.document(proposal.id))
        for p in superseded {
            // Only `outcome` and `closedAt` change.
            var open = p
            open.outcome = .open
            open.closedAt = nil
            batch.updateData(FirestoreLayout.proposalUpdate(from: open, to: p, at: proposal.createdAt),
                             forDocument: proposals.document(p.id))
        }
        batch.commit(completion: completion)
    }

    // MARK: - Writes the server hasn't answered yet (`PendingWrites`)

    /// Checks what was still waiting when the app was closed (or couldn't be checked at the time), and
    /// sends again what the server doesn't have, without its optional part (`PendingWrite.next`). Call at
    /// launch and on foreground; costs nothing when nothing waits, else one read per write. Offline it waits for the
    /// network. Returns true when a "Not on this week" flag has to be published again (reload).
    func settlePending() async -> Bool {
        guard let uid = try? await identity() else { return false }
        let start: Bool = savedLock.withLock {
            let waiting = store.pending(groupID: groupID, memberID: uid).entries.contains { !inFlight.contains($0.id) }
            guard waiting, !isSettling else { return false }
            isSettling = true
            return true
        }
        guard start else { return false }
        defer { savedLock.withLock { isSettling = false } }
        do {
            // Firestore's own queue first: it may still be sending what the last run left.
            try await server.waitForQueue(db)
        } catch {
            TrackingLog.write("sync.settle_failed", ["group": groupID, "err": "\(error)"])
            return false
        }
        let left: [String] = savedLock.withLock {
            let ids = store.pending(groupID: groupID, memberID: uid).entries.map(\.id).filter { !inFlight.contains($0) }
            inFlight.formUnion(ids)
            return ids
        }
        var publishAgain = false
        for id in left where await settle(id, uid: uid, refused: false) { publishAgain = true }
        return publishAgain
    }

    /// Asks the server about one pending write and does what `PendingWrite.next(after:)` says.
    /// `refused`: its completion handler just said so. Returns true when the summary has to be published again.
    @discardableResult
    private func settle(_ id: String, uid: String, refused: Bool) async -> Bool {
        let stored = savedLock.withLock { store.pending(groupID: groupID, memberID: uid).entry(id) }
        guard let write = stored else {
            forgetPending(id, uid: uid)
            return false
        }
        let answer = await serverAnswer(write, uid: uid)
        guard !isGone else { return false }   // left the Crew while asking
        let step = write.next(after: answer, refused: refused)
        TrackingLog.write("sync.settle", ["group": groupID, "what": id, "try": write.tries, "refused": refused, "step": Self.name(step)])
        switch step {
        case .done, .drop:
            if forgetPending(id, uid: uid), step == .done { await tellSongLeftOut(write, uid: uid) }
            // Again, in case the app was closed before the archive heard of it.
            if case .deletePhoto(let photoID) = write.payload { await archive.notShared(photoID, groupID) }
        case .askAgain(let asked):
            _ = replacePending(asked, uid: uid)
            _ = savedLock.withLock { inFlight.remove(id) }
        case .wait:
            _ = savedLock.withLock { inFlight.remove(id) }
        case .publishAgain:
            if case .notOn(let summaryID) = write.payload { forgetPublished("\(uid)|\(summaryID)", uid: uid) }
            forgetPending(id, uid: uid)
            return true
        case .resend(let again):
            await resend(again, uid: uid)
        case .giveUp:
            await giveUp(write, uid: uid)
        }
        return false
    }

    /// Is it on the server? A flag counts only when the doc there carries it, a deletion only when neither doc
    /// is there.
    private func serverAnswer(_ write: PendingWrite, uid: String) async -> PendingWrite.Answer {
        let ref: DocumentReference
        switch write.payload {
        case .photo(_, let hasPost):   // same batch: the post is the small one to read
            ref = collection(hasPost ? FirestoreLayout.feed : FirestoreLayout.photos).document(write.id)
        case .signature:
            ref = collection(FirestoreLayout.signatures).document(uid)
        case .proposal(let proposal, _, _):
            ref = collection(FirestoreLayout.proposals).document(proposal.id)
        case .notOn(let summaryID):
            ref = collection(FirestoreLayout.summaries)
                .document(FirestoreLayout.summaryDocID(memberID: uid, occurrenceID: summaryID))
        case .deletePhoto(let photoID):
            return await deletionAnswer(photoID)
        }
        let fields: [String: Any]
        do {
            guard let found = try await server.fields(ref) else { return .unknown }
            fields = found
        } catch {
            return ServerLookup.isDenied(error) ? .denied : .unknown
        }
        if case .notOn = write.payload { return (fields["notOn"] as? NSNumber)?.boolValue == true ? .stored : .missing }
        return fields.isEmpty ? .missing : .stored
    }

    private func deletionAnswer(_ photoID: String) async -> PendingWrite.Answer {
        do {
            for name in [FirestoreLayout.feed, FirestoreLayout.photos] {
                guard let fields = try await server.fields(collection(name).document(photoID)) else { return .unknown }
                if !fields.isEmpty { return .missing }
            }
            return .stored
        } catch {
            return ServerLookup.isDenied(error) ? .denied : .unknown
        }
    }

    /// Sends a write the server doesn't have again (`PendingWrite.next` says with what), under the same ids.
    /// Not when its entry is gone by now (I left the Crew, or withdrew it).
    private func resend(_ write: PendingWrite, uid: String) async {
        var jpeg: Data?, selfie: Data?
        if case .photo = write.payload {
            jpeg = photoCache.data(for: write.id)
            if jpeg == nil { jpeg = await archive.jpeg(write.id) }
            guard jpeg != nil else { await giveUp(write, uid: uid); return }
            if write.keepsSelfie {
                selfie = photoCache.data(for: FirestoreLayout.selfieCacheKey(write.id))
                if selfie == nil { selfie = await archive.selfie(write.id) }
                if selfie == FirestoreLayout.noSelfie { selfie = nil }
            }
        }
        // Nothing to wait for between this check and the write.
        guard replacePending(write, uid: uid) else {
            _ = savedLock.withLock { inFlight.remove(write.id) }
            return
        }
        let completion = answer(to: write, uid: uid)
        switch write.payload {
        case .photo(let metadata, let hasPost):
            guard let jpeg else { return }   // fetched above
            photoCache.store(selfie ?? FirestoreLayout.noSelfie, for: FirestoreLayout.selfieCacheKey(write.id))
            writePhoto(write.id, uid: uid, jpeg: jpeg, selfie: selfie, metadata: metadata, hasPost: hasPost,
                       completion: completion)
            // Deleted at this very moment: that delete may have gone out just before this.
            let deletionID = PendingWrite.deletionID(write.id)
            if let deletion = savedLock.withLock({ store.pending(groupID: groupID, memberID: uid).entry(deletionID) }) {
                sendDeletion(deletion, of: write.id, uid: uid)
            }
        case .signature(let signature):
            collection(FirestoreLayout.signatures).document(uid)
                .setData(FirestoreLayout.signatureFields(signature), completion: completion)
        case .proposal(let proposal, let superseded, let signature):
            writeProposal(proposal, superseded: superseded, signature: signature, uid: uid, completion: completion)
        case .notOn:
            forgetPending(write.id, uid: uid)   // never resent here: the next publish writes it
        case .deletePhoto(let photoID):
            sendDeletion(write, of: photoID, uid: uid)
        }
    }

    /// The server won't take it. A photo then no longer counts as shared with this Crew, so my summary
    /// there says "photo taken" instead of pointing at a photo the Crew doesn't have.
    private func giveUp(_ write: PendingWrite, uid: String) async {
        TrackingLog.write("sync.gave_up", ["group": groupID, "what": write.id])
        forgetPending(write.id, uid: uid)
        if case .photo = write.payload { await archive.notShared(write.id, groupID) }
    }

    /// The server has the photo, but only since its song was left out: the author has to hear that.
    private func tellSongLeftOut(_ write: PendingWrite, uid: String) async {
        guard write.songLeftOut != nil, case .photo(let metadata, _) = write.payload else { return }
        TrackingLog.write("sync.song_left_out", ["group": groupID, "what": write.id])
        await archive.songLeftOut(write.id, groupID, metadata.takenAt)
        // Deleted, or left the Crew, at this very moment: that may have cleared the notice just before it came.
        let isDeleted = savedLock.withLock {
            store.pending(groupID: groupID, memberID: uid).entry(PendingWrite.deletionID(write.id)) != nil
        }
        if isGone || isDeleted { await archive.forgetSongNotice(write.id, groupID) }
    }

    /// Saved before the write is sent, so closing the app at any moment after can't lose it.
    private func remember(_ write: PendingWrite, uid: String) {
        savedLock.withLock {
            guard !isGone else { return }
            var pending = store.pending(groupID: groupID, memberID: uid)
            pending.put(write)
            store.savePending(pending, groupID: groupID, memberID: uid)
            inFlight.insert(write.id)
        }
    }

    /// Saves a newer version of a write that is still remembered. False when it isn't any more: it is
    /// never brought back.
    private func replacePending(_ write: PendingWrite, uid: String) -> Bool {
        savedLock.withLock {
            var pending = store.pending(groupID: groupID, memberID: uid)
            guard !isGone, pending.entry(write.id) != nil else { return false }
            pending.put(write)
            store.savePending(pending, groupID: groupID, memberID: uid)
            return true
        }
    }

    /// False when it wasn't remembered (any more).
    @discardableResult
    private func forgetPending(_ id: String, uid: String) -> Bool {
        savedLock.withLock {
            inFlight.remove(id)
            var pending = store.pending(groupID: groupID, memberID: uid)
            guard !isGone, pending.entry(id) != nil else { return false }
            pending.remove(id)
            store.savePending(pending, groupID: groupID, memberID: uid)
            return true
        }
    }

    /// Forgets that a summary was sent, so the next publish writes it again.
    private func forgetPublished(_ key: String, uid: String) {
        savedLock.withLock {
            guard !isGone else { return }
            var ledger = store.ledger(groupID: groupID, memberID: uid)
            ledger.forget(key: key)
            store.saveLedger(ledger, groupID: groupID, memberID: uid)
        }
    }

    /// The completion handler of a pending write: stored, or refused and settled at once.
    func answer(to write: PendingWrite, uid: String) -> @Sendable (Error?) -> Void {
        { [weak self] error in
            guard let self else { return }   // still remembered: checked at the next launch
            // Not here: this is the main thread (`savedLock`).
            guard let error else {
                Task { if self.forgetPending(write.id, uid: uid) { await self.tellSongLeftOut(write, uid: uid) } }
                return
            }
            TrackingLog.write("sync.write_failed", ["what": write.id, "try": write.tries, "err": "\(error)"])
            _ = SyncTrouble.explain(error, what: "write")
            Task { await self.settle(write.id, uid: uid, refused: true) }
        }
    }

    private static func name(_ step: PendingWrite.Step) -> String {
        switch step {
        case .done: return "done"
        case .resend: return "resend"
        case .publishAgain: return "publishAgain"
        case .giveUp: return "giveUp"
        case .wait: return "wait"
        case .askAgain: return "askAgain"
        case .drop: return "drop"
        }
    }

    /// Dotted keys are field paths, so the update touches only those map entries.
    private func update(_ ref: DocumentReference, _ fields: [String: Any], what: String) {
        guard !fields.isEmpty else { return }
        ref.updateData(fields, completion: Self.logFailure(what))
    }

    private static func logFailure(_ what: String) -> @Sendable (Error?) -> Void {
        { error in
            guard let error else { return }
            TrackingLog.write("sync.write_failed", ["what": what, "err": "\(error)"])
            _ = SyncTrouble.explain(error, what: what)   // too late to say so on a screen: for Debug settings
        }
    }

    // MARK: - Listeners

    /// One attached listener set.
    private struct Pipeline {
        var set: ListenerSet
        var assembler: SnapshotAssembler
        var deliver: (GroupSnapshot?) -> Void
        var listeners: StopBag
        /// The reactions and comments listeners added to a light set, while held.
        var conversations: StopBag?
    }

    /// Keeps this week's reactions and comments of a Crew that isn't on screen loaded until the
    /// matching `releaseConversations()` (they nest). On the Crew on screen they always are.
    func holdConversations() {
        lock.withLock { conversationHolds += 1 }
        updateConversations()
    }

    func releaseConversations() {
        lock.withLock { conversationHolds = max(0, conversationHolds - 1) }
        updateConversations()
    }

    private func updateConversations() {
        let change: (pipeline: Pipeline, bag: StopBag, attach: Bool)? = lock.withLock {
            guard let p = pipeline, p.set == .light else { return nil }
            if conversationHolds > 0, p.conversations == nil {
                let bag = StopBag()
                pipeline?.conversations = bag
                return (p, bag, true)
            }
            if conversationHolds == 0, let bag = p.conversations {
                pipeline?.conversations = nil
                return (p, bag, false)
            }
            return nil
        }
        guard let (p, bag, attach) = change else { return }
        guard attach else {
            bag.stop()
            p.deliver(p.assembler.followConversations(false))
            return
        }
        TrackingLog.write("sync.conversations", ["group": groupID])
        p.listeners.add { bag.stop() }   // they go with the set they were added to
        _ = p.assembler.followConversations(true)
        for q in CrewListenerPlan.conversationQueries(now: clock(), calendar: calendar) {
            let registration = register(q, assembler: p.assembler, deliver: p.deliver)
            bag.add { registration.remove() }
        }
    }

    /// The listeners of the current `listenerSet` (`CrewListenerPlan`) feeding one `SnapshotAssembler`:
    ///
    /// | listener | full set (the Crew on screen) | light set (every other Crew) |
    /// | --- | --- | --- |
    /// | group doc, members | all (one doc per person) | same |
    /// | summaries | all (scoring needs the whole term) | `scheduledStart` ≥ this Monday − 2 days |
    /// | cancellations | all (scoring needs the history; a few docs) | classes from late last week on (`lightCancellationsStart`) |
    /// | proposals, signatures | all (the settings in force and the bet need the history; a few docs) | none |
    /// | feed | `createdAt` ≥ last week's Monday − 2 days (the feed shows this week; the recap ranks last week's) | `createdAt` ≥ this Monday − 2 days |
    /// | reactions, comments | as the feed | none; as its feed while held (`holdConversations`) |
    ///
    /// Each listener reads its docs once when attached, then only changes, so keep this one pipeline
    /// alive (AppDataModel's observer) rather than re-creating it: the free tier allows 50 000 reads a
    /// day. A social listener that fails (e.g. the owner hasn't pasted the new rules yet) counts as
    /// empty, so sessions keep syncing.
    private func startListening() {
        guard let attachment = hub.claimAttachment() else { return }
        let set = listenerSet
        let assembler = SnapshotAssembler(groupID: groupID, calendar: calendar, set: set, now: clock(),
                                          lastHeard: { [store, groupID] in store.heardAt(groupID: groupID) })
        let hub = self.hub
        let deliver: (GroupSnapshot?) -> Void = { if let s = $0 { hub.receive(s, attachment: attachment) } }

        let listeners = StopBag()
        for q in CrewListenerPlan.queries(set, now: clock(), calendar: calendar) {
            let registration = register(q, assembler: assembler, deliver: deliver, fail: { hub.fail($0, attachment: attachment) })
            listeners.add { registration.remove() }
        }
        TrackingLog.write("sync.observe", ["group": groupID, "set": set.rawValue])
        // Checked under the same lock that stores it: if this set was replaced while it was being
        // attached, the newer one's pipeline stays.
        let isCurrent: Bool = lock.withLock {
            guard hub.isCurrent(attachment) else { return false }
            pipeline = Pipeline(set: set, assembler: assembler, deliver: deliver, listeners: listeners)
            return true
        }
        hub.onStop({ listeners.stop() }, attachment: attachment)   // not current: stopped at once
        if isCurrent { updateConversations() }   // held since before this set was attached
    }

    /// `name`, narrowed to `q`'s window when it has one.
    private func query(_ name: String, _ q: ListenerQuery) -> Query {
        let all: Query = collection(name)
        guard let field = q.field, let since = q.since else { return all }
        return all.whereField(field, isGreaterThanOrEqualTo: Timestamp(date: since))
    }

    private func register(_ q: ListenerQuery, assembler: SnapshotAssembler,
                          deliver: @escaping (GroupSnapshot?) -> Void,
                          fail: @escaping (SyncProblem) -> Void = { _ in }) -> ListenerRegistration {
        switch q.listener {
        case .group:
            return groupRef.addSnapshotListener { [weak self] snap, error in
                if let error {
                    if let problem = Self.listenFailed("group", error) { fail(problem) }
                    return
                }
                guard let snap, let fields = snap.data() else { return }
                if !snap.metadata.hasPendingWrites, let code = fields["inviteCode"] as? String, let self, let tell = self.onInviteCode {
                    let id = self.groupID
                    Task { await tell(id, code) }
                }
                deliver(assembler.update(groupFields: Self.plain(fields)))
            }
        case .members:
            return listenToMembers(query(FirestoreLayout.members, q), assembler: assembler, deliver: deliver, fail: fail)
        case .summaries:
            return listenToSummaries(query(FirestoreLayout.summaries, q), assembler: assembler, deliver: deliver, fail: fail)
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
            // A post only leaves this list when it's deleted: the list's start doesn't move.
            let forget: ([String]) -> Void = { [weak self] ids in Task { await self?.forgetFriendsPhotos(ids) } }
            return Self.listen(query(FirestoreLayout.feed, q), "feed", removed: forget, deliver: deliver) {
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

    /// Logged, and kept for Debug settings.
    static func listenFailed(_ what: String, _ error: Error) -> SyncProblem? {
        TrackingLog.write("sync.listen_failed", ["what": what, "err": "\(error)"])
        return SyncTrouble.explain(error, what: "reading \(what)") as? SyncProblem
    }

    /// `required`: told when it fails, for what a Crew can't be shown without; the rest then counts as empty.
    /// `removed`: told the ids of docs that left the list since the last time, also while the app was closed.
    private static func listen(_ query: Query, _ what: String, required: ((SyncProblem) -> Void)? = nil, removed: (([String]) -> Void)? = nil,
                               deliver: @escaping (GroupSnapshot?) -> Void,
                               _ decode: @escaping ([(id: String, fields: [String: Any])]) -> GroupSnapshot?)
        -> ListenerRegistration {
        query.addSnapshotListener { snap, error in
            if let error {
                let problem = listenFailed(what, error)
                if required == nil { deliver(decode([])) } else if let problem { required?(problem) }
                return
            }
            guard let snap else { return }
            if let removed {
                let gone = snap.documentChanges.filter { $0.type == .removed }.map(\.document.documentID)
                if !gone.isEmpty { removed(gone) }
            }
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

/// How `FirebaseSync.settlePending` finds out what became of a write. Replaceable for tests.
struct ServerLookup: Sendable {
    /// Returns once every write queued so far was answered, for better or worse. Offline: not before
    /// the phone is online again.
    var waitForQueue: @Sendable (Firestore) async throws -> Void = { try await $0.waitForPendingWrites() }

    /// The doc's fields on the server, empty when there is no such doc; nil when a newer write to it is
    /// still queued. Throws Firestore's error (offline, or not allowed to look: `isDenied`).
    var fields: @Sendable (DocumentReference) async throws -> [String: Any]? = { ref in
        do {
            let doc = try await ref.getDocument(source: .server)
            return doc.metadata.hasPendingWrites ? nil : doc.data() ?? [:]
        } catch {
            TrackingLog.write("sync.lookup_failed", ["err": "\(error)"])
            throw error
        }
    }

    /// The server's time. Nil: not known.
    var time: @Sendable () async -> Date? = { await ServerClock.shared.now() }

    /// The rules don't let me read that doc (as opposed to being offline).
    static func isDenied(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == FirestoreErrorDomain && e.code == FirestoreErrorCode.permissionDenied.rawValue
    }
}

/// My own shared photos as the phone keeps them (`PhotoStore`), by their id in a Crew. Replaceable for
/// tests.
struct SharedPhotoArchive: Sendable {
    /// The JPEG that was shared, to send it again.
    var jpeg: @Sendable (_ photoID: String) async -> Data?
    /// The server won't take this photo in this Crew.
    var notShared: @Sendable (_ photoID: String, _ groupID: String) async -> Void
    /// The selfie taken with it, to send it again.
    var selfie: @Sendable (_ photoID: String) async -> Data? = { _ in nil }
    /// The Crew has this photo, but the server refused its song.
    var songLeftOut: @Sendable (_ photoID: String, _ groupID: String, _ takenAt: Date) async -> Void = { _, _, _ in }
    /// Nothing to say any more about that photo's song, or about any in this Crew (nil: I left it).
    var forgetSongNotice: @Sendable (_ photoID: String?, _ groupID: String) async -> Void = { _, _ in }

    static let phone = SharedPhotoArchive(
        jpeg: { photoID in
            await MainActor.run {
                PhotoStore.shared.record(sharedPhotoID: photoID).flatMap { PhotoStore.shared.data(for: $0, variant: .share) }
            }
        },
        notShared: { photoID, groupID in
            await MainActor.run {
                PhotoStore.shared.markNotShared(photoID: photoID, groupID: groupID)
                AppDataModel.shared.reload()   // my summary there drops the photo's id
            }
        },
        selfie: { photoID in
            await MainActor.run {
                PhotoStore.shared.record(sharedPhotoID: photoID).flatMap { PhotoStore.shared.selfieData(for: $0) }
            }
        },
        songLeftOut: { photoID, groupID, takenAt in
            await SongNotices.shared.add(.init(photoID: photoID, crewID: groupID, takenAt: takenAt))
        },
        forgetSongNotice: { photoID, groupID in
            await SongNotices.shared.forget(photoID: photoID, crewID: groupID)
        })
}
