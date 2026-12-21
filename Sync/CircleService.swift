import Foundation
import FirebaseFirestore
import ClassDomain

enum CircleError: Error, LocalizedError {
    case invalidCode
    case invalidName
    case codeNotFound
    case couldNotPickCode

    var errorDescription: String? {
        switch self {
        case .invalidCode: return "A code is 6 letters and numbers, like ABC-DEF."
        case .invalidName: return "Names are 1 to \(CircleNames.maxDisplayName) characters (circle names up to \(CircleNames.maxGroupName))."
        case .codeNotFound: return "No circle has that code. Check it with the friend who sent it."
        case .couldNotPickCode: return "Couldn't pick a free invite code. Try again."
        }
    }
}

/// Create, join and leave a circle on Firestore. Create and join need the network (they check the code
/// with the server first, which fails fast offline); leave and rename are queued offline like summaries.
enum CircleService {
    private static var db: Firestore { Firestore.firestore() }

    private static func memberRef(groupID: String, uid: String) -> DocumentReference {
        db.collection(FirestoreLayout.groups).document(groupID).collection(FirestoreLayout.members).document(uid)
    }

    /// Creates the group, its invite code and my member doc in one batch, so the rules can check
    /// them together (`getAfter`). A code already taken is skipped before writing.
    static func create(groupName rawGroupName: String, displayName rawName: String) async throws -> CircleMembership {
        guard let groupName = CircleNames.groupName(rawGroupName),
              let displayName = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        let uid = try await FirebaseIdentity.uid()

        var code: String?
        for _ in 0..<5 {
            let candidate = InviteCode.generate()
            let existing = try await db.collection(FirestoreLayout.inviteCodes).document(candidate)
                .getDocument(source: .server)
            if !existing.exists { code = candidate; break }
        }
        guard let code else { throw CircleError.couldNotPickCode }

        let groupRef = db.collection(FirestoreLayout.groups).document()
        var group = FirestoreLayout.groupFields(name: groupName, inviteCode: code, createdBy: uid)
        group["createdAt"] = FieldValue.serverTimestamp()
        var invite = FirestoreLayout.inviteCodeFields(groupID: groupRef.documentID, createdBy: uid)
        invite["createdAt"] = FieldValue.serverTimestamp()
        var member = FirestoreLayout.memberFields(displayName: displayName, joinCode: code)
        member["joinedAt"] = FieldValue.serverTimestamp()

        let batch = db.batch()
        batch.setData(group, forDocument: groupRef)
        batch.setData(invite, forDocument: db.collection(FirestoreLayout.inviteCodes).document(code))
        batch.setData(member, forDocument: memberRef(groupID: groupRef.documentID, uid: uid))
        try await batch.commit()

        TrackingLog.write("circle.created", ["group": groupRef.documentID])
        return CircleMembership(groupID: groupRef.documentID, groupName: groupName, inviteCode: code)
    }

    /// Looks the code up (anyone signed in may read one code, nobody may list them), then adds my
    /// member doc carrying the code, which is what the rules check.
    static func join(code rawCode: String, displayName rawName: String) async throws -> CircleMembership {
        guard let code = InviteCode.normalize(rawCode) else { throw CircleError.invalidCode }
        guard let displayName = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        let uid = try await FirebaseIdentity.uid()

        let invite = try await db.collection(FirestoreLayout.inviteCodes).document(code).getDocument(source: .server)
        guard let groupID = invite.data()?["groupId"] as? String else { throw CircleError.codeNotFound }

        var member = FirestoreLayout.memberFields(displayName: displayName, joinCode: code)
        member["joinedAt"] = FieldValue.serverTimestamp()
        try await memberRef(groupID: groupID, uid: uid).setData(member)

        let group = try? await db.collection(FirestoreLayout.groups).document(groupID).getDocument()
        let name = group?.data()?["name"] as? String ?? "Circle"
        TrackingLog.write("circle.joined", ["group": groupID])
        return CircleMembership(groupID: groupID, groupName: name, inviteCode: code)
    }

    /// Deletes my member doc. My old summaries and photos stay in the group (see docs/firebase.md)
    /// but are no longer shown, since snapshots keep only current members.
    /// Offline-first like summary writes: queued locally, sent when online, so it never hangs.
    static func leave(groupID: String) async throws {
        let uid = try await FirebaseIdentity.uid()
        memberRef(groupID: groupID, uid: uid).delete { error in
            if let error { TrackingLog.write("sync.write_failed", ["what": "leave", "err": "\(error)"]) }
        }
        TrackingLog.write("circle.left", ["group": groupID])
    }

    /// Offline-first, like `leave`.
    static func setDisplayName(_ rawName: String, groupID: String) async throws {
        guard let name = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        let uid = try await FirebaseIdentity.uid()
        memberRef(groupID: groupID, uid: uid).updateData(["displayName": name]) { error in
            if let error { TrackingLog.write("sync.write_failed", ["what": "displayName", "err": "\(error)"]) }
        }
    }

    /// Members of one circle as they change (Your circle screen). Small: one doc per person.
    static func observeMembers(groupID: String) -> AsyncStream<[Member]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [Member].self, bufferingPolicy: .bufferingNewest(1))
        let listener = db.collection(FirestoreLayout.groups).document(groupID)
            .collection(FirestoreLayout.members).addSnapshotListener { snap, error in
                if let error { TrackingLog.write("sync.listen_failed", ["what": "members", "err": "\(error)"]); return }
                guard let snap else { return }
                let members = snap.documents.map { FirestoreLayout.member(id: $0.documentID, fields: FirebaseSync.plain($0.data())) }
                continuation.yield(members.sorted { ($0.displayName, $0.id) < ($1.displayName, $1.id) })
            }
        continuation.onTermination = { _ in listener.remove() }
        return stream
    }
}
