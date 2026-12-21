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

    private static func offlineFirestore() async throws -> Firestore {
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
