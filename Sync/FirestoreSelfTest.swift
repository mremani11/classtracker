#if DEBUG
import Foundation
import FirebaseCore
import FirebaseFirestore
import ClassDomain
import ClassSync

/// Debug-only: proves on the CI simulator that the Firebase SDK links and runs, and that our field
/// mapping survives a real Firestore round trip (Date ↔ Timestamp, Data ↔ Bytes), with no project,
/// no network and no GoogleService-Info.plist. Uses a separate, offline Firebase app named "selftest".
enum FirestoreSelfTest {
    static func roundTrip(_ summary: SessionSummary, photo: Data, metadata: PhotoMetadata)
        async throws -> (summary: SessionSummary?, photo: Data?, takenAt: Date?) {
        let db = try await offlineFirestore()
        let group = db.collection(FirestoreLayout.groups).document("selftest-group")

        let summaryRef = group.collection(FirestoreLayout.summaries)
            .document(FirestoreLayout.summaryDocID(memberID: summary.memberID, occurrenceID: summary.id))
        var fields = FirestoreLayout.summaryFields(summary)
        fields["updatedAt"] = FieldValue.serverTimestamp()
        summaryRef.setData(fields, completion: { _ in }) // never acknowledged offline; visible in the local cache at once

        let photoRef = group.collection(FirestoreLayout.photos).document("selftest-photo")
        photoRef.setData(FirestoreLayout.photoFields(memberID: summary.memberID, jpeg: photo, metadata: metadata),
                         completion: { _ in })

        let readSummary = try await summaryRef.getDocument(source: .cache).data().map(FirebaseSync.plain)
        let readPhoto = try await photoRef.getDocument(source: .cache).data().map(FirebaseSync.plain)
        return (readSummary.flatMap { FirestoreLayout.summary(fields: $0) },
                readPhoto?["jpeg"] as? Data,
                readPhoto?["takenAt"] as? Date)
    }

    struct SocialResult {
        var post: FeedItem?
        var reaction: Reaction?
        var comment: Comment?
        var proposal: SettingProposal?
        var proposalAcceptedAt: Date?
        var cancellation: Cancellation?
    }

    /// Writes each social doc the way `FirebaseSync` does (full doc on create, then the dotted-path
    /// update a second member's command produces) and decodes what the offline cache returns.
    static func socialRoundTrip(post: FeedItem, reaction: Reaction,
                                comment: (created: Comment, reported: Comment),
                                proposal: (created: SettingProposal, accepted: SettingProposal, at: Date),
                                cancellation: (posted: Cancellation, challenged: Cancellation))
        async throws -> SocialResult {
        let db = try await offlineFirestore()
        let group = db.collection(FirestoreLayout.groups).document("selftest-group")
        func read(_ ref: DocumentReference) async throws -> [String: Any]? {
            try await ref.getDocument(source: .cache).data().map(FirebaseSync.plain)
        }

        guard case .photo(let photoID, _, _) = post.kind, let postFields = FirestoreLayout.postFields(post) else {
            return SocialResult()
        }
        let postRef = group.collection(FirestoreLayout.feed).document(photoID)
        postRef.setData(postFields, completion: { _ in })

        let reactionRef = group.collection(FirestoreLayout.reactions).document(FirestoreLayout.reactionDocID(reaction))
        reactionRef.setData(FirestoreLayout.reactionFields(reaction), completion: { _ in })

        let commentRef = group.collection(FirestoreLayout.comments).document(comment.created.id)
        commentRef.setData(FirestoreLayout.commentFields(comment.created), completion: { _ in })
        commentRef.updateData(FirestoreLayout.commentUpdate(from: comment.created, to: comment.reported),
                              completion: { _ in })

        let proposalRef = group.collection(FirestoreLayout.proposals).document(proposal.created.id)
        proposalRef.setData(FirestoreLayout.proposalFields(proposal.created), completion: { _ in })
        proposalRef.updateData(FirestoreLayout.proposalUpdate(from: proposal.created, to: proposal.accepted,
                                                              at: proposal.at), completion: { _ in })

        let cancellationRef = group.collection(FirestoreLayout.cancellations).document(cancellation.posted.id)
        cancellationRef.setData(FirestoreLayout.cancellationFields(cancellation.posted), completion: { _ in })
        cancellationRef.updateData(FirestoreLayout.cancellationUpdate(from: cancellation.posted,
                                                                      to: cancellation.challenged),
                                   completion: { _ in })

        var out = SocialResult()
        out.post = try await read(postRef).flatMap { FirestoreLayout.post(id: photoID, fields: $0) }
        out.reaction = try await read(reactionRef).flatMap { FirestoreLayout.reaction(fields: $0) }
        out.comment = try await read(commentRef).flatMap { FirestoreLayout.comment(id: comment.created.id, fields: $0) }
        let proposalFields = try await read(proposalRef)
        out.proposal = proposalFields.flatMap { FirestoreLayout.proposal(id: proposal.created.id, fields: $0) }
        out.proposalAcceptedAt = proposalFields.flatMap { FirestoreLayout.lastAcceptance(fields: $0) }
        out.cancellation = try await read(cancellationRef).flatMap {
            FirestoreLayout.cancellation(id: cancellation.posted.id, fields: $0)
        }
        return out
    }

    /// A member doc as `CircleService` creates it, then `FirebaseSync.setPinnedPhotos`'s update
    /// (a list of maps holding Timestamps), decoded the way the listeners do.
    static func memberPinsRoundTrip(memberID: String, pins: [PinnedPhoto]) async throws -> Member? {
        let db = try await offlineFirestore()
        let ref = db.collection(FirestoreLayout.groups).document("selftest-group")
            .collection(FirestoreLayout.members).document(memberID)
        ref.setData(FirestoreLayout.memberFields(displayName: "Sam", joinCode: "ABCDEF"), completion: { _ in })
        ref.updateData(FirestoreLayout.pinnedPhotosUpdate(pins), completion: { _ in })
        let fields = try await ref.getDocument(source: .cache).data().map(FirebaseSync.plain)
        return fields.map { FirestoreLayout.member(id: memberID, fields: $0) }
    }

    /// Puts a photo doc, as `FirebaseSync.publishPhoto` writes it, in the offline cache.
    static func cachePhoto(_ photoID: String, groupID: String, jpeg: Data, selfie: Data?, takenAt: Date) async throws {
        let db = try await offlineFirestore()
        let ref = db.collection(FirestoreLayout.groups).document(groupID)
            .collection(FirestoreLayout.photos).document(photoID)
        ref.setData(FirestoreLayout.photoFields(memberID: "uidB", jpeg: jpeg, selfie: selfie,
                                                metadata: PhotoMetadata(takenAt: takenAt)), completion: { _ in })
    }

    /// The offline "selftest" Firestore (network disabled, memory cache), for tests that need a
    /// real `Firestore` (e.g. a `FirebaseSync` that must not touch the network).
    static func offlineFirestore() async throws -> Firestore {
        let name = "selftest"
        let app: FirebaseApp
        if let existing = FirebaseApp.app(name: name) {
            app = existing
        } else {
            let options = FirebaseOptions(googleAppID: "1:1234567890:ios:0123456789abcdef", gcmSenderID: "1234567890")
            options.apiKey = "AIzaSyA-selftest-selftest-selftest-0000"
            options.projectID = "demo-classtracker"
            FirebaseApp.configure(name: name, options: options)
            app = FirebaseApp.app(name: name)!
            let db = Firestore.firestore(app: app)
            let settings = FirestoreSettings()
            settings.cacheSettings = MemoryCacheSettings()
            db.settings = settings
        }
        let db = Firestore.firestore(app: app)
        try await db.disableNetwork()
        return db
    }
}
#endif
