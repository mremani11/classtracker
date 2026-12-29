import Foundation
import FirebaseFirestore

/// Deletes what I put in a Crew I left (decision D44), or that I was removed from. After leaving I stay on its list until
/// that's done: older rules only let members delete there, so my member doc goes last. Whatever stops it (offline, the
/// app closed), it starts again from what's left the next time (`SyncProvider.finishLeaving`).
///
/// Rules from before 28 December 2026 refuse to delete comments and cancellations, and everything once I'm off the list.
/// Then the rest goes and this isn't done: it's tried again until newer rules take it.
enum CrewLeaving {
    /// Where my things are, and the field that says they're mine. The bet and proposals aren't in it: they belong to
    /// everyone in the Crew.
    static let mine: [(collection: String, author: String)] = [
        (FirestoreLayout.feed, "authorId"), (FirestoreLayout.photos, "memberId"), (FirestoreLayout.reactions, "memberId"),
        (FirestoreLayout.comments, "authorId"), (FirestoreLayout.cancellations, "posterId"), (FirestoreLayout.summaries, "memberId"),
    ]
    /// Each is about 80 KB to read.
    private static let photosAtOnce = 10

    enum Problem: Error { case stopped }

    /// - Parameter isWanted: false once I joined that Crew again. Asked before every step.
    /// - Returns: whether nothing of mine is left there.
    static func run(_ exit: CrewExit, db: Firestore = .firestore(), server: ServerLookup = ServerLookup(),
                    archive: SharedPhotoArchive = .phone, isWanted: @escaping @Sendable () async -> Bool) async -> Bool {
        let group = db.collection(FirestoreLayout.groups).document(exit.groupID)
        let me = group.collection(FirestoreLayout.members).document(exit.memberID)
        guard await isWanted() else { return false }
        // Not waited for: from here on no class without a result counts against me, whatever comes of the rest.
        me.updateData([FirestoreLayout.dueField: FieldValue.delete()]) { _ in }
        do {
            // What I was still sending must arrive first, or it would come after this.
            try await server.waitForQueue(db)
            var isAllGone = true
            for (name, author) in mine {
                do {
                    let isGone = try await deleteAll(group.collection(name), author: author, exit, archive: archive, isWanted: isWanted)
                    isAllGone = isGone && isAllGone
                } catch let error where ServerLookup.isDenied(error) && name == FirestoreLayout.reactions {
                    // Members may always. Not one any more: reactions stay, unseen.
                    guard try await server.fields(me)?.isEmpty == true else { throw error }
                }
            }
            guard await isWanted() else { return false }
            try await group.collection(FirestoreLayout.signatures).document(exit.memberID).delete()
            guard await isWanted() else { return false }
            try await me.delete()
            TrackingLog.write("circle.things_deleted", ["group": exit.groupID, "all": isAllGone])
            return isAllGone
        } catch {
            TrackingLog.write("circle.leaving_waits", ["group": exit.groupID, "err": "\(error)"])
            return false
        }
    }

    /// False: older rules kept some of it.
    private static func deleteAll(_ all: CollectionReference, author: String, _ exit: CrewExit, archive: SharedPhotoArchive,
                                  isWanted: @escaping @Sendable () async -> Bool) async throws -> Bool {
        var isAllGone = true
        let name = all.collectionID
        let isPhotos = name == FirestoreLayout.photos
        let mine = all.whereField(author, isEqualTo: exit.memberID)
        while true {
            let query = isPhotos ? mine.limit(to: photosAtOnce) : mine
            let found = try await query.getDocuments(source: .server).documents
            for doc in found {
                guard await isWanted() else { throw Problem.stopped }
                do {
                    try await doc.reference.delete()
                } catch let error where ServerLookup.isDenied(error) && name == FirestoreLayout.comments {
                    // A comment can only be marked as deleted then: nobody sees it meanwhile.
                    isAllGone = false
                    if doc.data()["deletedAt"] == nil {
                        try await doc.reference.updateData(["deletedAt": Timestamp(date: .now)])
                    }
                } catch let error where ServerLookup.isDenied(error) && name == FirestoreLayout.cancellations {
                    isAllGone = false
                }
                if isPhotos { await archive.notShared(doc.documentID, exit.groupID) }
            }
            guard isPhotos, found.count == photosAtOnce else { return isAllGone }
        }
    }
}
