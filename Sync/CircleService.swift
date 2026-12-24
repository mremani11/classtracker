import Foundation
import FirebaseFirestore
import ClassDomain
import ClassSync

enum CircleError: Error, LocalizedError, Equatable {
    case invalidCode
    case invalidName
    case codeNotFound
    case couldNotPickCode
    /// The server couldn't be asked; nothing new was sent.
    case offline
    /// It was sent, and the server didn't answer in time.
    case noAnswer
    case refused

    var errorDescription: String? {
        switch self {
        case .invalidCode: return "A code is 6 letters and numbers, like K7M 4QX."
        case .invalidName: return "Names are 1 to \(CircleNames.maxDisplayName) characters (Crew names up to \(CircleNames.maxGroupName))."
        case .codeNotFound: return "No Crew has that code. Check it with the friend who sent it."
        case .couldNotPickCode: return "Couldn't pick a free invite code. Try again."
        case .offline: return "You’re offline, or the connection is too weak. Try again when you’re back online."
        case .noAnswer: return "There’s no answer yet. Check your connection and try again. Nothing happens twice."
        case .refused: return "That didn’t work: the server said no. Try again in a moment."
        }
    }

    /// What to tell the user about an error from Firebase; other errors stay as they are.
    static func explaining(_ error: Error) -> Error {
        let e = error as NSError
        switch e.domain {
        case FirestoreErrorDomain:
            switch e.code {
            case FirestoreErrorCode.unavailable.rawValue, FirestoreErrorCode.deadlineExceeded.rawValue: return CircleError.offline
            case FirestoreErrorCode.permissionDenied.rawValue: return CircleError.refused
            default: return error
            }
        case "FIRAuthErrorDomain":   // signing in the first time; 17020 = no network
            return e.code == 17020 ? CircleError.offline : error
        case NSURLErrorDomain:
            return CircleError.offline
        default:
            return error
        }
    }
}

/// Create, join and leave a Crew (a group) on Firestore. Create and join need the network (they check the code
/// with the server first, which fails fast offline); leave and rename are queued offline like summaries.
enum CircleService {
    private static var db: Firestore { Firestore.firestore() }

    private static func memberRef(groupID: String, uid: String) -> DocumentReference {
        db.collection(FirestoreLayout.groups).document(groupID).collection(FirestoreLayout.members).document(uid)
    }

    /// How long to wait for the server before saying there's no answer. The write stays in Firestore's queue.
    private static let patience: TimeInterval = 30

    /// Creates the group, its invite code and my member doc in one batch, so the rules can check
    /// them together (`getAfter`). A code already taken is skipped before writing.
    ///
    /// Never two Crews for one: what is being made is saved first (`CircleStore.crewStart`; the caller
    /// clears it once the Crew is in the list). If there was no answer, the next try asks the server
    /// whether that one arrived, and else sends the same one again, under the same id.
    static func create(groupName rawGroupName: String, displayName rawName: String, store: CircleStore) async throws -> CircleMembership {
        guard let groupName = CircleNames.groupName(rawGroupName),
              let displayName = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        do {
            let uid = try await FirebaseIdentity.uid()
            var start: CrewStart
            if let earlier = store.crewStart, earlier.memberID == uid {
                start = earlier
                var state = try await look(for: start)
                if state == .onItsWay {
                    try await answer(to: { db.waitForPendingWrites(completion: $0) })
                    state = try await look(for: start)
                }
                switch state {
                case .arrived: return named(start, groupName)
                case .onItsWay: throw CircleError.noAnswer
                case .codeTaken: start.inviteCode = try await freeCode()
                case .nowhere: break
                }
                start.groupName = groupName
            } else {
                start = CrewStart(groupID: db.collection(FirestoreLayout.groups).document().documentID, memberID: uid,
                                  groupName: groupName, inviteCode: try await freeCode())
            }
            store.crewStart = start
            do {
                try await send(start, displayName: displayName)
            } catch let error as CircleError {
                throw error   // no answer
            } catch {
                // Refused: perhaps because an earlier try arrived in the meantime.
                guard (try? await look(for: start)) == .arrived else { throw error }
            }
            TrackingLog.write("circle.created", ["group": start.groupID])
            return start.membership
        } catch {
            throw CircleError.explaining(error)
        }
    }

    /// Whether a Crew I started, whose answer never came, is there after all.
    static func hasArrived(_ start: CrewStart) async -> Bool {
        (try? await look(for: start)) == .arrived
    }

    private static func freeCode() async throws -> String {
        for _ in 0..<5 {
            let candidate = InviteCode.generate()
            let existing = try await db.collection(FirestoreLayout.inviteCodes).document(candidate)
                .getDocument(source: .server)
            if !existing.exists { return candidate }
        }
        throw CircleError.couldNotPickCode
    }

    /// Asks the server; fails offline.
    private static func look(for start: CrewStart) async throws -> CrewStart.State {
        let invite = try await db.collection(FirestoreLayout.inviteCodes).document(start.inviteCode).getDocument(source: .server)
        return start.state(codeLeadsTo: invite.data()?["groupId"] as? String, isWaiting: invite.metadata.hasPendingWrites)
    }

    private static func send(_ start: CrewStart, displayName: String) async throws {
        let groupRef = db.collection(FirestoreLayout.groups).document(start.groupID)
        var group = FirestoreLayout.groupFields(name: start.groupName, inviteCode: start.inviteCode, createdBy: start.memberID)
        group["createdAt"] = FieldValue.serverTimestamp()
        var invite = FirestoreLayout.inviteCodeFields(groupID: start.groupID, createdBy: start.memberID)
        invite["createdAt"] = FieldValue.serverTimestamp()
        var member = FirestoreLayout.memberFields(displayName: displayName, joinCode: start.inviteCode)
        member["joinedAt"] = FieldValue.serverTimestamp()

        let batch = db.batch()
        batch.setData(group, forDocument: groupRef)
        batch.setData(invite, forDocument: db.collection(FirestoreLayout.inviteCodes).document(start.inviteCode))
        batch.setData(member, forDocument: memberRef(groupID: start.groupID, uid: start.memberID))
        try await answer(to: { batch.commit(completion: $0) })
    }

    /// The Crew that arrived, under the name typed last (its creator may rename it).
    private static func named(_ start: CrewStart, _ name: String) -> CircleMembership {
        var crew = start.membership
        guard crew.groupName != name else { return crew }
        crew.groupName = name
        db.collection(FirestoreLayout.groups).document(start.groupID).updateData(["name": name]) { error in
            if let error { TrackingLog.write("sync.write_failed", ["what": "groupName", "err": "\(error)"]) }
        }
        return crew
    }

    /// Waits for the server's answer to a write, but not forever: offline it never comes.
    private static func answer(to write: (@escaping @Sendable (Error?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OneAnswer(continuation)
            write { once.give($0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + patience) { once.give(CircleError.noAnswer) }
        }
    }

    /// The Crew a code leads to. Anyone signed in may read one code, nobody may list them, and that is all
    /// somebody outside a Crew can read about it (no name, no members).
    static func groupID(forCode rawCode: String) async throws -> String {
        guard let code = InviteCode.normalize(rawCode) else { throw CircleError.invalidCode }
        do {
            _ = try await FirebaseIdentity.uid()
            let invite = try await db.collection(FirestoreLayout.inviteCodes).document(code).getDocument(source: .server)
            guard let groupID = invite.data()?["groupId"] as? String else { throw CircleError.codeNotFound }
            return groupID
        } catch {
            throw CircleError.explaining(error)
        }
    }

    /// Looks the code up, then adds my member doc carrying the code, which is what the rules check.
    static func join(code rawCode: String, displayName rawName: String) async throws -> CircleMembership {
        guard let code = InviteCode.normalize(rawCode) else { throw CircleError.invalidCode }
        guard let displayName = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        let groupID = try await self.groupID(forCode: code)
        do {
            let uid = try await FirebaseIdentity.uid()
            let me = memberRef(groupID: groupID, uid: uid)
            var member = FirestoreLayout.memberFields(displayName: displayName, joinCode: code)
            member["joinedAt"] = FieldValue.serverTimestamp()
            do {
                try await answer(to: { me.setData(member, completion: $0) })
            } catch let error as CircleError {
                throw error   // no answer
            } catch {
                // The rules refuse a second member doc. Only a member may read theirs, so if I can, I'm in
                // already: an earlier try arrived, or the app was deleted and installed again.
                guard let mine = try? await me.getDocument(source: .server), mine.exists else { throw error }
                try await setDisplayName(displayName, groupID: groupID)
            }
        } catch {
            throw CircleError.explaining(error)
        }

        let group = try? await db.collection(FirestoreLayout.groups).document(groupID).getDocument()
        let name = group?.data()?["name"] as? String ?? "Crew"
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

    /// Members of one Crew as they change (Your Crews screen). Small: one doc per person.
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

/// Hands on the first answer only.
private final class OneAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }

    func give(_ error: Error?) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
    }
}
