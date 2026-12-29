import Foundation
import FirebaseFirestore

/// Deletes what I put in a Crew I left (decision D44). I stay on its list until that's done, because only members may
/// delete there; my member doc goes last. Whatever stops it (offline, the app closed), it starts again from what's
/// left the next time (`SyncProvider.finishLeaving`).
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
    /// - Returns: whether it's done, also when there is nothing I can do any more.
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
            for (name, author) in mine {
                try await deleteAll(group.collection(name), author: author, exit, archive: archive, isWanted: isWanted)
            }
            guard await isWanted() else { return false }
            try await group.collection(FirestoreLayout.signatures).document(exit.memberID).delete()
            guard await isWanted() else { return false }
            try await me.delete()
            TrackingLog.write("circle.things_deleted", ["group": exit.groupID])
            return true
        } catch {
            TrackingLog.write("circle.leaving_waits", ["group": exit.groupID, "err": "\(error)"])
            // Removed by somebody in the meantime: then I can't delete anything there any more.
            return (try? await server.fields(me))?.isEmpty == true
        }
    }

    private static func deleteAll(_ all: CollectionReference, author: String, _ exit: CrewExit, archive: SharedPhotoArchive,
                                  isWanted: @escaping @Sendable () async -> Bool) async throws {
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
                    // Older rules: a comment can only be marked as deleted. Nobody sees it then.
                    if doc.data()["deletedAt"] == nil {
                        try await doc.reference.updateData(["deletedAt": Timestamp(date: .now)])
                    }
                } catch let error where ServerLookup.isDenied(error) && name == FirestoreLayout.cancellations {
                    // Older rules: a cancelled class stays.
                }
                if isPhotos { await archive.notShared(doc.documentID, exit.groupID) }
            }
            guard isPhotos, found.count == photosAtOnce else { return }
        }
    }
}
