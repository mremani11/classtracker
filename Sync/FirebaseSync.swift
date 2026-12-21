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

    var errorDescription: String? {
        switch self {
        case .photoTooLarge(let bytes): return "Photo is \(bytes / 1000) KB; the limit is \(FirestoreLayout.maxPhotoBytes / 1000) KB."
        }
    }
}

/// `SyncService` on Firestore for the friends test week. One instance per joined circle.
///
/// Writes are offline-first: they land in Firestore's on-device cache at once and reach the server
/// whenever the phone is online, even after a relaunch. `publish` and `publishPhoto` therefore return
/// without waiting for the server; a rejected write is logged (`sync.write_failed`).
///
/// Social parts of the protocol (reactions, comments, votes, agreements) are not here yet: they go
/// in as subcollections of `groups/{groupId}` (planned layout in docs/firebase.md).
final class FirebaseSync: SyncService, @unchecked Sendable {
    let groupID: String
    private let db: Firestore
    private let store: CircleStore
    /// Name to use if the member doc can't be read (offline before it was ever cached).
    private let fallbackDisplayName: String
    private let lock = NSLock()

    init(groupID: String, fallbackDisplayName: String, db: Firestore = Firestore.firestore(),
         store: CircleStore = CircleStore()) {
        self.groupID = groupID
        self.fallbackDisplayName = fallbackDisplayName
        self.db = db
        self.store = store
    }

    private var groupRef: DocumentReference { db.collection(FirestoreLayout.groups).document(groupID) }

    // MARK: - SyncService

    func currentMember() async throws -> Member {
        let uid = try await FirebaseIdentity.uid()
        let doc = try? await groupRef.collection(FirestoreLayout.members).document(uid).getDocument()
        if let fields = doc?.data() { return FirestoreLayout.member(id: uid, fields: fields) }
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

        let summariesRef = groupRef.collection(FirestoreLayout.summaries)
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

    func publishPhoto(_ data: Data, metadata: PhotoMetadata) async throws -> String {
        guard !data.isEmpty else { throw SyncError.emptyPhoto }
        guard data.count <= FirestoreLayout.maxPhotoBytes else { throw FirebaseSyncError.photoTooLarge(data.count) }
        let uid = try await FirebaseIdentity.uid()
        let id = FirestoreLayout.newPhotoDocID(memberID: uid)
        var fields = FirestoreLayout.photoFields(memberID: uid, jpeg: data, metadata: metadata)
        fields["createdAt"] = FieldValue.serverTimestamp()
        groupRef.collection(FirestoreLayout.photos).document(id).setData(fields) { error in
            if let error { TrackingLog.write("sync.write_failed", ["doc": id, "err": "\(error)"]) }
        }
        TrackingLog.write("sync.photo", ["id": id, "bytes": data.count])
        return id
    }

    /// Three snapshot listeners (group doc, members, summaries). The first snapshot is yielded once all
    /// three have answered (from the cache when offline), then one per change.
    ///
    /// Each new listener reads every summary doc once, so keep one long-lived observer (AppDataModel's)
    /// rather than one per screen: the free tier allows 50 000 reads a day.
    func observeGroup() async -> AsyncStream<GroupSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: GroupSnapshot.self,
                                                            bufferingPolicy: .bufferingNewest(1))
        let assembler = SnapshotAssembler(groupID: groupID)
        let groupID = self.groupID

        let groupListener = groupRef.addSnapshotListener { snap, error in
            if let error { TrackingLog.write("sync.listen_failed", ["what": "group", "err": "\(error)"]); return }
            guard let fields = snap?.data() else { return }
            if let s = assembler.update(groupFields: Self.plain(fields)) { continuation.yield(s) }
        }
        let membersListener = groupRef.collection(FirestoreLayout.members).addSnapshotListener { snap, error in
            if let error { TrackingLog.write("sync.listen_failed", ["what": "members", "err": "\(error)"]); return }
            guard let snap else { return }
            let members = snap.documents.map { FirestoreLayout.member(id: $0.documentID, fields: $0.data()) }
            if let s = assembler.update(members: members) { continuation.yield(s) }
        }
        let summariesListener = groupRef.collection(FirestoreLayout.summaries).addSnapshotListener { snap, error in
            if let error { TrackingLog.write("sync.listen_failed", ["what": "summaries", "err": "\(error)"]); return }
            guard let snap else { return }
            let summaries = snap.documents.compactMap { FirestoreLayout.summary(fields: Self.plain($0.data())) }
            if let s = assembler.update(summaries: summaries) { continuation.yield(s) }
        }
        TrackingLog.write("sync.observe", ["group": groupID])
        continuation.onTermination = { _ in
            groupListener.remove()
            membersListener.remove()
            summariesListener.remove()
        }
        return stream
    }

    /// Firestore hands back Timestamps; the pure layout code works with `Date`.
    static func plain(_ fields: [String: Any]) -> [String: Any] {
        fields.mapValues { ($0 as? Timestamp)?.dateValue() ?? $0 }
    }
}

/// Joins the three listeners' latest values into one snapshot (listeners call back on the main queue,
/// but the lock keeps this safe if that ever changes).
final class SnapshotAssembler: @unchecked Sendable {
    private let groupID: String
    private let lock = NSLock()
    private var groupFields: [String: Any]?
    private var members: [Member]?
    private var summaries: [SessionSummary]?

    init(groupID: String) { self.groupID = groupID }

    func update(groupFields: [String: Any]) -> GroupSnapshot? { lock.withLock { self.groupFields = groupFields; return current() } }
    func update(members: [Member]) -> GroupSnapshot? { lock.withLock { self.members = members; return current() } }
    func update(summaries: [SessionSummary]) -> GroupSnapshot? { lock.withLock { self.summaries = summaries; return current() } }

    private func current() -> GroupSnapshot? {
        guard let groupFields, let members, let summaries else { return nil }
        return FirestoreLayout.snapshot(groupID: groupID, groupFields: groupFields, members: members,
                                        summaries: summaries)
    }
}
