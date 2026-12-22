import XCTest
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Several Crews in the app target: the Firestore mapping of the new fields, the single-circle →
/// list migration, the listener plan and the profile picture cap.
final class CrewLayoutTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_768_298_400)

    private func summary(photo: String? = nil, fact: Bool = false) -> SessionSummary {
        SessionSummary(id: "bio#r0#d3:20260113", memberID: "uidA", classID: "bio#r0#d3", classLabel: "Bio 101",
                       scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                       minutesPresent: 0, status: .verified, isTest: false, isCancelled: false,
                       photoID: photo, classPhotoTaken: fact)
    }

    func testClassPhotoFactRoundTrips() throws {
        let s = summary(fact: true)
        let f = FirestoreLayout.summaryFields(s)
        XCTAssertEqual(f["hasClassPhoto"] as? Bool, true)
        XCTAssertNil(f["photoId"])
        let back = try XCTUnwrap(FirestoreLayout.summary(fields: f))
        XCTAssertEqual(back, s)
        XCTAssertTrue(back.hasClassPhoto)
    }

    func testOldSummaryDocsDecodeWithoutTheFact() throws {
        // A doc written before several Crews has no hasClassPhoto field.
        var f = FirestoreLayout.summaryFields(summary(photo: "p1"))
        XCTAssertNil(f["hasClassPhoto"], "a summary with a photo id keeps the old shape (old rules accept it)")
        f["hasClassPhoto"] = nil
        let withPhoto = try XCTUnwrap(FirestoreLayout.summary(fields: f))
        XCTAssertFalse(withPhoto.classPhotoTaken)
        XCTAssertTrue(withPhoto.hasClassPhoto, "a photo id still means a class photo")

        let plain = try XCTUnwrap(FirestoreLayout.summary(fields: FirestoreLayout.summaryFields(summary())))
        XCTAssertFalse(plain.hasClassPhoto)

        // Firestore hands bools back as NSNumber.
        var g = FirestoreLayout.summaryFields(summary())
        g["hasClassPhoto"] = NSNumber(value: true)
        XCTAssertEqual(FirestoreLayout.summary(fields: g)?.classPhotoTaken, true)
    }

    func testFanoutSummariesMapToTheirCrews() throws {
        let mine = [summary(photo: "local-1")]
        let shared = CrewPhoto(archiveID: "local-1", sessionID: mine[0].id, takenAt: start, sharedID: "uidA_1")
        let f1 = FirestoreLayout.summaryFields(CrewFanout.summaries(mine, photos: [shared])[0])
        let f2 = FirestoreLayout.summaryFields(CrewFanout.summaries(mine, photos: [])[0])
        XCTAssertEqual(f1["photoId"] as? String, "uidA_1", "the photo's id in that Crew")
        XCTAssertNil(f1["hasClassPhoto"])
        XCTAssertNil(f2["photoId"], "another Crew never gets the photo's link")
        XCTAssertEqual(f2["hasClassPhoto"] as? Bool, true)
    }

    func testMemberProfilePictureMapping() {
        let jpeg = Data(repeating: 7, count: 1_000)
        let m = FirestoreLayout.member(id: "uidA", fields: ["displayName": "Alex", "profilePicture": jpeg])
        XCTAssertEqual(m.profilePicture, jpeg)

        // Old member docs have no picture.
        let old = FirestoreLayout.member(id: "uidA", fields: ["displayName": "Alex", "joinCode": "ABCDEF"])
        XCTAssertNil(old.profilePicture)
        XCTAssertEqual(old.displayName, "Alex")

        // Too big, empty or the wrong type: ignored.
        let huge = Data(repeating: 1, count: FirestoreLayout.maxProfilePictureBytes + 1)
        XCTAssertNil(FirestoreLayout.member(id: "u", fields: ["profilePicture": huge]).profilePicture)
        XCTAssertNil(FirestoreLayout.member(id: "u", fields: ["profilePicture": Data()]).profilePicture)
        XCTAssertNil(FirestoreLayout.member(id: "u", fields: ["profilePicture": "not bytes"]).profilePicture)
    }

    func testRulesAllowTheNewFields() throws {
        let rules = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/firestore.rules"), encoding: .utf8)
        XCTAssertTrue(rules.contains("'hasClassPhoto'"))
        XCTAssertTrue(rules.contains("d.hasClassPhoto is bool"))
        XCTAssertTrue(rules.contains("'profilePicture'"))
        XCTAssertTrue(rules.contains("incoming().profilePicture.size() <= \(FirestoreLayout.maxProfilePictureBytes)"))
        XCTAssertLessThanOrEqual(ProfilePicture.maxBytes, FirestoreLayout.maxProfilePictureBytes)
    }
}

final class CrewStoreTests: XCTestCase {
    private func store() -> CircleStore {
        CircleStore(defaults: UserDefaults(suiteName: "CrewStoreTests-\(UUID().uuidString)")!)
    }

    func testSingleCircleMigratesIntoTheList() {
        let s = store()
        XCTAssertTrue(s.crews.crews.isEmpty, "no circle, no Crews")

        let old = CircleMembership(groupID: "g1", groupName: "Flat 4", inviteCode: "ABCDEF")
        s.membership = old  // what the build before several Crews saved
        XCTAssertEqual(s.crews.crews, [old])
        XCTAssertEqual(s.crews.selectedID, "g1")
        XCTAssertEqual(s.legacyGroupID, "g1")
    }

    func testSavedListWinsAndTheOldKeyIsLeftAlone() throws {
        let s = store()
        let old = CircleMembership(groupID: "g1", groupName: "Flat 4", inviteCode: "ABCDEF")
        s.membership = old
        let before = try XCTUnwrap(s.defaults.data(forKey: CircleStore.membershipKey))

        var list = s.crews
        try list.add(CrewMembership(groupID: "g2", groupName: "Lab Rats", inviteCode: "GHJKMN"))
        s.crews = list
        XCTAssertEqual(s.crews.groupIDs, ["g1", "g2"])
        XCTAssertEqual(s.crews.selectedID, "g2")

        // Leaving the old circle doesn't bring it back, and its key isn't rewritten.
        list.remove("g1")
        s.crews = list
        XCTAssertEqual(CircleStore(defaults: s.defaults).crews.groupIDs, ["g2"])
        XCTAssertEqual(s.defaults.data(forKey: CircleStore.membershipKey), before)
        XCTAssertEqual(s.legacyGroupID, "g1", "still says where old photos went")

        list.remove("g2")
        s.crews = list
        XCTAssertTrue(CircleStore(defaults: s.defaults).crews.crews.isEmpty, "an empty saved list stays empty")
    }

    func testLastPhotoChoiceIsRemembered() {
        let s = store()
        XCTAssertNil(s.lastPhotoCrews)
        var choice = PhotoCrewChoice(crewIDs: ["g1", "g2"], remembered: s.lastPhotoCrews)
        XCTAssertTrue(choice.isAll, "default: all Crews")
        choice.toggle("g1")
        s.lastPhotoCrews = choice.remembered
        XCTAssertEqual(PhotoCrewChoice(crewIDs: ["g1", "g2"], remembered: s.lastPhotoCrews).chosen, ["g2"])
        s.lastPhotoCrews = nil
        XCTAssertNil(s.lastPhotoCrews)
    }

    @MainActor
    func testJoiningACrewImAlreadyInNeedsNoNetwork() async throws {
        let s = store()
        let old = CircleMembership(groupID: "g1", groupName: "Flat 4", inviteCode: "ABCDEF")
        s.membership = old
        // Not configured: a network join would fail, so getting through proves there was none.
        let provider = SyncProvider(isFirebaseConfigured: false, store: s)
        try await provider.join(code: "abc-def")
        XCTAssertEqual(provider.crews.crews, [old])
        XCTAssertEqual(provider.crews.selectedID, "g1")
    }

    @MainActor
    func testProviderListsMigratedCrew() {
        let s = store()
        let old = CircleMembership(groupID: "g1", groupName: "Flat 4", inviteCode: "ABCDEF")
        s.membership = old
        let provider = SyncProvider(isFirebaseConfigured: false, store: s)
        XCTAssertEqual(provider.crews.crews, [old])
        XCTAssertEqual(provider.membership, old)
        XCTAssertEqual(provider.legacyGroupID, "g1")
    }
}

final class CrewListenerPlanTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        c.firstWeekday = 2
        return c
    }

    /// Thursday 15 Jan 2026, 12:00 London.
    private let now = Date(timeIntervalSince1970: 1_768_478_400)

    func testSelectedCrewGetsFullOthersLight() {
        let sets = CrewListenerPlan.sets(crewIDs: ["a", "b", "c"], selectedID: "b")
        XCTAssertEqual(sets, ["a": .light, "b": .full, "c": .light])
        XCTAssertEqual(CrewListenerPlan.sets(crewIDs: ["a"], selectedID: nil), ["a": .light])
    }

    func testFullSetIsEveryListener() {
        XCTAssertEqual(CrewListenerPlan.listeners(.full), CrewListener.allCases)
        let queries = CrewListenerPlan.queries(.full, now: now, calendar: calendar)
        let social = FirestoreLayout.socialWindowStart(now: now, calendar: calendar)
        for q in queries {
            switch q.listener {
            case .feed, .reactions, .comments:
                XCTAssertEqual(q.field, "createdAt")
                XCTAssertEqual(q.since, social)
            default:
                XCTAssertNil(q.field, "\(q.listener) reads every doc")
                XCTAssertNil(q.since)
            }
        }
    }

    func testLightSetIsSmallAndThisWeekOnly() throws {
        XCTAssertEqual(CrewListenerPlan.listeners(.light), [.group, .members, .summaries, .cancellations, .feed])
        let queries = CrewListenerPlan.queries(.light, now: now, calendar: calendar)
        XCTAssertEqual(queries.map(\.listener), CrewListenerPlan.listeners(.light))

        let monday = Scoring.weekInterval(containing: now, calendar: calendar).start
        let lightStart = monday.addingTimeInterval(-2 * 86_400)
        XCTAssertEqual(CrewListenerPlan.lightWindowStart(now: now, calendar: calendar), lightStart)

        let summaries = try XCTUnwrap(queries.first { $0.listener == .summaries })
        XCTAssertEqual(summaries.field, "scheduledStart")
        XCTAssertEqual(summaries.since, lightStart)
        let feed = try XCTUnwrap(queries.first { $0.listener == .feed })
        XCTAssertEqual(feed.field, "createdAt")
        XCTAssertEqual(feed.since, lightStart)
        XCTAssertGreaterThan(lightStart, FirestoreLayout.socialWindowStart(now: now, calendar: calendar),
                             "the light feed reaches back less far than the full one")

        // On demand, for the photos the light feed has.
        let conversations = CrewListenerPlan.conversationQueries(now: now, calendar: calendar)
        XCTAssertEqual(conversations.map(\.listener), [.reactions, .comments])
        XCTAssertEqual(Set(conversations.map(\.since)), [lightStart])
    }

    /// Posted a day after the class, challenged at the last minute, still open on Monday: the vote card
    /// needs it, although the class was last week.
    func testLightSetHasEveryCancellationStillOpenForAVote() throws {
        let monday = Scoring.weekInterval(containing: now, calendar: calendar).start
        let q = try XCTUnwrap(CrewListenerPlan.queries(.light, now: monday, calendar: calendar).first { $0.listener == .cancellations })
        XCTAssertEqual(q.field, "scheduledStart")
        let end = monday.addingTimeInterval(-5 * 86_400 + 60), start = end.addingTimeInterval(-3 * 3600)
        let posted = end.addingTimeInterval(Cancellations.postAfterWindow)
        let challenged = posted.addingTimeInterval(Cancellations.challengeWindow - 1)
        let c = Cancellation(id: "c", posterID: "a", sessionID: "s", classID: "c", classLabel: "Bio", scheduledStart: start,
                             scheduledEnd: end, postedAt: posted,
                             challenge: .init(challengerID: "b", challengedAt: challenged,
                                              votes: [.init(memberID: "b", keepCancellation: false, votedAt: challenged)]))
        guard case .voting = Cancellations.status(of: c, memberIDs: ["a", "b", "c", "d"], at: monday) else { return XCTFail("still open") }
        XCTAssertGreaterThanOrEqual(start, try XCTUnwrap(q.since))
    }

    func testLightAssemblerYieldsWithoutSocialListeners() {
        let a = SnapshotAssembler(groupID: "g1", set: .light)
        XCTAssertNil(a.update(groupFields: ["name": "Flat 4"]))
        XCTAssertNil(a.update(members: [Member(id: "uidA", displayName: "Alex")]))
        XCTAssertNil(a.update(summaries: []))
        XCTAssertNil(a.update(posts: []))
        XCTAssertNotNil(a.update(cancellations: []), "a light set has no reactions, comments or proposals to wait for")
    }

    func testHubDropsSnapshotsFromADetachedSet() throws {
        let hub = SnapshotHub()
        let first = try XCTUnwrap(hub.claimAttachment())
        hub.onStop {}
        let snap = GroupSnapshot(group: FriendGroup(id: "g1", name: "Flat 4", memberIDs: [], agreement: ""),
                                 members: [], summaries: [])
        hub.receive(snap, attachment: first)
        XCTAssertNotNil(hub.current)

        hub.detachListeners()
        XCTAssertNil(hub.current)
        XCTAssertFalse(hub.isStarted)
        let second = try XCTUnwrap(hub.claimAttachment())
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(hub.isCurrent(first), "its pipeline must not replace the newer one's")
        XCTAssertTrue(hub.isCurrent(second))
        hub.receive(snap, attachment: first)
        XCTAssertNil(hub.current, "late callback from the old set is ignored")
        hub.receive(snap, attachment: second)
        XCTAssertNotNil(hub.current)
        hub.stop()
    }

    func testStopFromADetachedSetRunsAtOnce() throws {
        // A set detached between claiming and handing over its stop: its registrations go at once,
        // and the newer set's stop is kept.
        let hub = SnapshotHub()
        let first = try XCTUnwrap(hub.claimAttachment())
        hub.detachListeners()
        let second = try XCTUnwrap(hub.claimAttachment())
        var removed: [String] = []
        hub.onStop({ removed.append("second") }, attachment: second)
        hub.onStop({ removed.append("first") }, attachment: first)
        XCTAssertEqual(removed, ["first"])
        hub.detachListeners()
        XCTAssertEqual(removed, ["first", "second"])
        hub.stop()
    }
}

final class CrewPhotoTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_768_478_400)

    private func record(_ id: String, crews: [String: String]?, sharedID: String? = nil) -> PhotoRecord {
        PhotoRecord(id: id, occurrenceID: "o", classID: "c", className: "Bio", takenAt: now,
                    archiveBytes: 1, shareBytes: 1, sharedPhotoID: sharedID ?? crews?.values.first,
                    sharedCrewPhotoIDs: crews)
    }

    private func summary(photo: String) -> SessionSummary {
        SessionSummary(id: "o", memberID: "me", classID: "c", classLabel: "Bio",
                       scheduledStart: now, scheduledEnd: now.addingTimeInterval(3000),
                       minutesPresent: 0, status: .verified, photoID: photo)
    }

    func testWhichPhotosACrewHas() {
        let records = [record("old", crews: nil, sharedID: "me_0"), record("never", crews: nil),
                       record("new", crews: ["g2": "me_2", "g3": "me_3"]), record("mine", crews: [:])]
        func inCrew(_ id: String) -> [String: String] {
            let photos = CrewPhotoSharing.photos(in: id, records: records, legacyGroupID: "g1")
            return Dictionary(uniqueKeysWithValues: photos.map { ($0.archiveID, $0.sharedID) })
        }
        XCTAssertEqual(inCrew("g1"), ["old": "me_0"], "a photo from before several Crews stays with the circle of the time")
        XCTAssertEqual(inCrew("g2"), ["new": "me_2"])
        XCTAssertEqual(inCrew("g3"), ["new": "me_3"])
        XCTAssertEqual(inCrew("g4"), [:])
    }

    /// Photo 1 went to Crew A, photo 2 to Crew B, and a third Crew got none.
    func testEachCrewGetsTheIDOfThePhotoItHas() {
        let records = [record("1", crews: ["a": "me_A"]), record("2", crews: ["b": "me_B"])]
        let mine = [summary(photo: "1")]
        func inCrew(_ id: String) -> SessionSummary {
            CrewFanout.summaries(mine, photos: CrewPhotoSharing.photos(in: id, records: records, legacyGroupID: nil))[0]
        }
        XCTAssertEqual(inCrew("a").photoID, "me_A")
        XCTAssertEqual(inCrew("b").photoID, "me_B")
        XCTAssertNil(inCrew("c").photoID)
        XCTAssertTrue(inCrew("c").classPhotoTaken)
        for id in ["a", "b", "c"] {
            XCTAssertEqual(inCrew(id).scoringState(at: now), mine[0].scoringState(at: now))
            XCTAssertTrue(inCrew(id).hasVerifiedSeal)
        }
    }
}

final class ProfilePictureTests: XCTestCase {
    private func noiseImage(width: Int, height: Int) -> UIImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var generator = SystemRandomNumberGenerator()
        var i = 0
        while i < bytes.count {
            let r = generator.next() as UInt64
            withUnsafeBytes(of: r) { raw in
                for j in 0..<min(8, bytes.count - i) { bytes[i + j] = raw[j] }
            }
            i += 8
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    func testPictureIsSmallAndSquare() throws {
        // Noise is the worst case for JPEG.
        let jpeg = try XCTUnwrap(ProfilePicture.make(from: noiseImage(width: 1200, height: 900)))
        XCTAssertLessThanOrEqual(jpeg.count, ProfilePicture.maxBytes)
        XCTAssertTrue(ProfilePicture.isAcceptable(jpeg))
        let decoded = try XCTUnwrap(UIImage(data: jpeg))
        let w = decoded.size.width * decoded.scale
        let h = decoded.size.height * decoded.scale
        XCTAssertEqual(w, h, "square")
        XCTAssertLessThanOrEqual(w, ProfilePicture.side)
    }

    func testSquareCropUsesTheShortSide() {
        let square = ProfilePicture.squareCrop(noiseImage(width: 300, height: 200))
        XCTAssertEqual(square.size.width * square.scale, 200)
        XCTAssertEqual(square.size.height * square.scale, 200)
    }

    func testCapRejectsOversizeBytes() {
        XCTAssertFalse(ProfilePicture.isAcceptable(Data()))
        XCTAssertFalse(ProfilePicture.isAcceptable(Data(repeating: 0, count: FirestoreLayout.maxProfilePictureBytes + 1)))
        XCTAssertTrue(ProfilePicture.isAcceptable(Data(repeating: 0, count: ProfilePicture.maxBytes)))
    }

    func testOversizePictureErrorNamesTheLimit() {
        let error = FirebaseSyncError.pictureTooLarge(40_000)
        XCTAssertEqual(error.errorDescription, "Picture is 40 KB; the limit is 30 KB.")
    }
}
