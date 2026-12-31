import Foundation
import FirebaseFirestore
import ClassDomain
import ClassSync

/// What can go wrong around a Crew that isn't the server's doing; the rest is a `SyncProblem`.
enum CircleError: Error, LocalizedError, Equatable {
    case invalidCode
    case invalidName
    case codeNotFound
    case couldNotPickCode
    /// It was sent, and the server didn't answer in time.
    case noAnswer
    /// The server keeps the code there was.
    case couldNotChangeCode
    /// Someone was removed, and the server keeps the code there was.
    case removedButSameCode

    var errorDescription: String? {
        switch self {
        case .invalidCode: return "A code is 6 letters and numbers, like K7M 4QX."
        case .invalidName: return "Names are 1 to \(CircleNames.maxDisplayName) characters (Crew names up to \(CircleNames.maxGroupName))."
        case .codeNotFound: return "No Crew has that code. Check it with the friend who sent it."
        case .couldNotPickCode: return "Couldn't pick a free invite code. Try again."
        case .noAnswer: return "There’s no answer yet. Check your connection and try again. Nothing happens twice."
        case .couldNotChangeCode: return "The invite code couldn’t be changed. The one you have still works. Try again later."
        case .removedButSameCode: return "They’re out, but the invite code couldn’t be changed. Anyone with it can still join."
        }
    }
}

/// Create, join and leave a Crew (a group) on Firestore. Create and join need the network (they check the code
/// with the server first, which fails fast offline); leave and rename are queued offline like summaries.
enum CircleService {
    private static var db: Firestore { Firestore.firestore() }
    /// Always first: nothing is saved or sent before it. Replaceable for tests.
    static var signIn: @Sendable () async throws -> String = { try await FirebaseIdentity.uid() }

    private static func memberRef(groupID: String, uid: String) -> DocumentReference {
        db.collection(FirestoreLayout.groups).document(groupID).collection(FirestoreLayout.members).document(uid)
    }

    static func signedIn(for what: String) async throws -> String {
        do { return try await signIn() } catch { throw SyncTrouble.explain(error, what: what) }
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
            let uid = try await signIn()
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
                start.send(as: groupName)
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
            throw SyncTrouble.explain(error, what: "create")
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
        sendName(name, groupID: start.groupID)
        return crew
    }

    /// Offline-first, like `leave`. Only for the Crew's creator.
    static func sendName(_ name: String, groupID: String) {
        db.collection(FirestoreLayout.groups).document(groupID).updateData(["name": name]) { error in
            if let error { _ = SyncTrouble.explain(error, what: "rename Crew") }
        }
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
            _ = try await signIn()
            let invite = try await db.collection(FirestoreLayout.inviteCodes).document(code).getDocument(source: .server)
            guard let groupID = invite.data()?["groupId"] as? String else { throw CircleError.codeNotFound }
            return groupID
        } catch {
            throw SyncTrouble.explain(error, what: "code")
        }
    }

    /// Looks the code up, then adds my member doc carrying the code, which is what the rules check.
    static func join(code rawCode: String, displayName rawName: String) async throws -> CircleMembership {
        guard let code = InviteCode.normalize(rawCode) else { throw CircleError.invalidCode }
        guard let displayName = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        let groupID = try await self.groupID(forCode: code)
        do {
            let uid = try await signIn()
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
            throw SyncTrouble.explain(error, what: "join")
        }

        let group = try? await db.collection(FirestoreLayout.groups).document(groupID).getDocument()
        let name = group?.data()?["name"] as? String ?? "Crew"
        TrackingLog.write("circle.joined", ["group": groupID])
        return CircleMembership(groupID: groupID, groupName: name, inviteCode: code)
    }

    /// Deletes my member doc. My old summaries and photos stay in the group (see docs/firebase.md)
    /// but are no longer shown, since snapshots keep only current members. To delete them too: `CrewLeaving`.
    /// Offline-first like summary writes: queued locally, sent when online, so it never hangs.
    static func leave(groupID: String) async throws {
        let uid = try await signedIn(for: "leave")
        memberRef(groupID: groupID, uid: uid).delete { error in
            if let error { _ = SyncTrouble.explain(error, what: "leave") }
        }
        TrackingLog.write("circle.left", ["group": groupID])
    }

    /// Takes somebody else off the list and gives the Crew another invite code, in one step. The rules let only whoever
    /// made the Crew do that. Waits for the server, so that the screen can say it didn't work. Returns the code there is
    /// now; `known` is the one this phone has.
    static func remove(_ memberID: String, groupID: String, known: String) async throws -> String {
        do {
            let uid = try await signIn()
            do {
                let code = try await changeCode(groupID: groupID, known: known, uid: uid, removing: memberID)
                TrackingLog.write("circle.removed", ["group": groupID])
                return code
            } catch where isRefused(error) {
                // Rules from before a code could change: they are taken off, as before.
                try await answer(to: { memberRef(groupID: groupID, uid: memberID).delete(completion: $0) })
                TrackingLog.write("circle.removed", ["group": groupID, "code": "kept"])
                throw CircleError.removedButSameCode
            }
        } catch {
            throw SyncTrouble.explain(error, what: "remove")
        }
    }

    /// Gives a Crew I made another invite code: the old one then leads nowhere, and everybody in it stays. Returns the
    /// code there is now; `known` is the one this phone has.
    static func changeCode(groupID: String, known: String) async throws -> String {
        do {
            let uid = try await signIn()
            let code = try await changeCode(groupID: groupID, known: known, uid: uid, removing: nil)
            TrackingLog.write("circle.code_changed", ["group": groupID])
            return code
        } catch {
            if isRefused(error) { throw CircleError.couldNotChangeCode }
            throw SyncTrouble.explain(error, what: "change code")
        }
    }

    /// All of it or nothing: a transaction, so the Crew always has exactly one working code, and nothing of it waits on
    /// this phone. Trying again after a lost answer finds what arrived and changes nothing twice.
    private static func changeCode(groupID: String, known: String, uid: String, removing memberID: String?) async throws -> String {
        let fresh = try await freeCode()
        let codes = db.collection(FirestoreLayout.inviteCodes), groupRef = db.collection(FirestoreLayout.groups).document(groupID)
        let member = memberID.map { memberRef(groupID: groupID, uid: $0) }
        let result = CodeBox()
        try await answer(to: { done in
            db.runTransaction({ transaction, failure -> Any? in
                do {
                    guard let current = try transaction.getDocument(groupRef).data()?["inviteCode"] as? String else {
                        throw CircleError.couldNotChangeCode
                    }
                    let isGone = try member.map { try !transaction.getDocument($0).exists } ?? true
                    if isGone, current != known { return current }   // an earlier try arrived
                    let old = codes.document(current)
                    let hadOld = try transaction.getDocument(old).exists
                    var invite = FirestoreLayout.inviteCodeFields(groupID: groupID, createdBy: uid)
                    invite["createdAt"] = FieldValue.serverTimestamp()
                    transaction.updateData(["inviteCode": fresh], forDocument: groupRef)
                    transaction.setData(invite, forDocument: codes.document(fresh))
                    if hadOld { transaction.deleteDocument(old) }
                    if let member { transaction.deleteDocument(member) }
                    return fresh
                } catch {
                    failure?.pointee = error as NSError
                    return nil
                }
            }, completion: { value, error in
                result.code = value as? String
                done(error)
            })
        })
        guard let code = result.code else { throw CircleError.couldNotChangeCode }
        return code
    }

    private static func isRefused(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == FirestoreErrorDomain && e.code == FirestoreErrorCode.permissionDenied.rawValue
    }

    /// Offline-first, like `leave`.
    static func setDisplayName(_ rawName: String, groupID: String) async throws {
        guard let name = CircleNames.displayName(rawName) else { throw CircleError.invalidName }
        let uid = try await signedIn(for: "rename")
        memberRef(groupID: groupID, uid: uid).updateData(["displayName": name]) { error in
            if let error { _ = SyncTrouble.explain(error, what: "rename") }
        }
    }

    /// Members of one Crew as they change (Your Crews screen). Small: one doc per person.
    static func observeMembers(groupID: String, failed: @escaping @MainActor (SyncProblem) -> Void) -> AsyncStream<[Member]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [Member].self, bufferingPolicy: .bufferingNewest(1))
        let listener = db.collection(FirestoreLayout.groups).document(groupID)
            .collection(FirestoreLayout.members).addSnapshotListener { snap, error in
                if let error {
                    TrackingLog.write("sync.listen_failed", ["what": "members", "err": "\(error)"])
                    if let problem = SyncTrouble.explain(error, what: "reading members") as? SyncProblem {
                        Task { @MainActor in failed(problem) }
                    }
                    return
                }
                guard let snap else { return }
                let members = snap.documents.map { FirestoreLayout.member(id: $0.documentID, fields: FirebaseSync.plain($0.data())) }
                continuation.yield(members.sorted { ($0.displayName, $0.id) < ($1.displayName, $1.id) })
            }
        continuation.onTermination = { _ in listener.remove() }
        return stream
    }
}

/// The code a transaction ended with. Written before its answer is given, read after.
private final class CodeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    var code: String? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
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
