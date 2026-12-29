import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Real Crews that take their time: while one is being loaded in full, both it and the one that left the screen can
/// still be read, so the Board never empties. Made-up Crews are always there, so screens with fake data don't show it.
@MainActor
final class CrewStaysReadableTests: XCTestCase {
    private var suite = ""
    private var fakeData: Any?
    private var liveSync: (@MainActor () -> (any SyncService)?)!

    override func setUp() async throws {
        suite = "CrewStaysReadableTests-\(UUID().uuidString)"
        fakeData = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        liveSync = SocialModel.liveSync
        DataFlags.useFakeData = false
    }

    override func tearDown() async throws {
        SocialModel.liveSync = liveSync
        UserDefaults.standard.set(fakeData, forKey: DataFlags.useFakeDataKey)
        UserDefaults().removePersistentDomain(forName: suite)
        SocialModel.shared.refresh()   // the app's own followed along
    }

    func testBothCrewsStayWhileTheNewOneLoads() async throws {
        let db = try await FirestoreSelfTest.offlineFirestore()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = CircleStore(defaults: defaults)
        let seeds = SeedData.crews(now: .now, calendar: .current)
        let a = seeds[0], b = seeds[1]
        var list = CrewList()
        for seed in seeds { try list.add(CrewMembership(groupID: seed.group.id, groupName: seed.group.name, inviteCode: "ABCDEF")) }
        list.select(a.group.id)
        store.crews = list
        // Offline and never signed in: nothing ever answers.
        let provider = SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { nil }, makeSync: { id, name, store in
            FirebaseSync(groupID: id, fallbackDisplayName: name, db: db, store: store,
                         archive: SharedPhotoArchive(jpeg: { _ in nil }, notShared: { _, _ in }),
                         identity: {
                             try await Task.sleep(for: .seconds(600))
                             return "me"
                         })
        })
        let social = SocialModel(provider: provider)
        social.patience = .milliseconds(300)

        // On screen: the first, all of it. The other has what its light set brought: this week, without the bet.
        let full = FakeSync(seed: a, calendar: .current, now: { Date() })
        SocialModel.liveSync = { full }
        social.refresh()
        for _ in 0..<250 where social.snapshot == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(social.snapshot?.group.id, a.group.id)
        var light = b.snapshot
        light.loaded = []
        provider.keep(light)

        provider.select(b.group.id)
        SocialModel.liveSync = { provider.firebaseSync }
        social.refresh()
        XCTAssertNil(social.snapshot, "it hasn't answered")
        XCTAssertEqual(social.crewSnapshots[b.group.id]?.summaries, light.summaries, "its board is still there")
        XCTAssertEqual(social.crewSnapshots[a.group.id]?.group.id, a.group.id, "and so is the one it takes over from")
        // Nothing to sign with: the bet's page goes by the Crew's own full state only.
        XCTAssertFalse(social.inGroup)
        XCTAssertFalse(social.hasNoCrew, "the bet's page waits, it doesn't say I have no Crew")
        XCTAssertFalse(social.isLate, "not a word in the first moments")
        XCTAssertNil(social.settings(at: .now))
        XCTAssertEqual(social.crewSnapshots[b.group.id]?.loaded.contains(.bet), false)

        // Reloads in between change nothing.
        provider.observeOtherCrews()
        social.refresh()
        XCTAssertEqual(Set(social.crewSnapshots.keys), [a.group.id, b.group.id])

        for _ in 0..<250 where !social.isLate { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(social.isLate, "then the Board says it's an older copy")
        // Back to the first one, which answers.
        provider.select(a.group.id)
        SocialModel.liveSync = { full }
        social.refresh()
        XCTAssertFalse(social.isLate)
        for _ in 0..<250 where social.snapshot == nil { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(social.isLate, "a quick answer is never announced")
        XCTAssertFalse(social.hasNoCrew)

        // Not mine, or fake data: nothing is kept.
        XCTAssertTrue(SocialModel(provider: SyncProvider(isFirebaseConfigured: false, store: CircleStore(defaults: UserDefaults(suiteName: suite + "-none")!))).hasNoCrew)
        var strange = light
        strange.group.id = "not-mine"
        provider.keep(strange)
        XCTAssertNil(provider.otherCrewSnapshots["not-mine"])
        DataFlags.useFakeData = true
        provider.observeOtherCrews()
        XCTAssertTrue(provider.otherCrewSnapshots.isEmpty)
    }

    // MARK: Posting before the Crew has loaded

    private struct NoAnswer: Error {}

    /// Two Crews that never load. `signsIn`: whether this phone still knows who I am.
    private func loading(signsIn: Bool) async throws -> (social: SocialModel, provider: SyncProvider, record: PhotoRecord) {
        let db = try await FirestoreSelfTest.offlineFirestore()
        let store = CircleStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        // Their own ids: nothing another test wrote is in them.
        store.crews = CrewList(crews: ["lab", "room"].map { CrewMembership(groupID: "\($0)-\(suite)", groupName: $0, inviteCode: "ABCDEF") })
        let provider = SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { "me" }, makeSync: { id, name, store in
            FirebaseSync(groupID: id, fallbackDisplayName: name, db: db, store: store,
                         archive: SharedPhotoArchive(jpeg: { _ in nil }, notShared: { _, _ in }),
                         identity: {
                             if !signsIn { throw NoAnswer() }
                             return "me"
                         })
        })
        let social = SocialModel(provider: provider)
        SocialModel.liveSync = { provider.firebaseSync }
        social.refresh()

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        social.myPhotos = PhotoStore(directory: directory)
        let now = Date.now, start = now.addingTimeInterval(-60)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600, endMinute: 650,
                                   termStart: .distantPast, termEnd: .distantFuture)
        let record = try social.myPhotos.add(ProcessedPhoto(archive: Data([1]), share: Data([2])),
                                             occurrence: ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000)),
                                             takenAt: now)
        return (social, provider, record)
    }

    func testAPhotoPostedWhileTheCrewLoadsGoesOutOnceAndOnlyThere() async throws {
        let (social, provider, record) = try await loading(signsIn: true)
        let lab = provider.crews.groupIDs[0], room = provider.crews.groupIDs[1]
        XCTAssertNil(social.snapshot, "nothing has loaded")
        XCTAssertEqual(social.crewChoices.map(\.groupID), [lab, room], "the caption and the Crews are there to choose")

        // Picked: only the one that isn't even on screen.
        let result = await social.publishPhoto(record, caption: "Front row", to: [room])
        XCTAssertNil(result.failure)
        XCTAssertEqual(result.posted, [room])
        XCTAssertEqual(provider.crewsAwaitingPhoto(takenAt: record.takenAt), [room], "kept on the phone until its server has it")
        let store = CircleStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(store.pending(groupID: room, memberID: "me").entries.count, 1)
        XCTAssertTrue(store.pending(groupID: lab, memberID: "me").isEmpty, "never to one I didn't pick")

        // Posting again from Me: that Crew counts as having it, also after a restart.
        let now = try XCTUnwrap(social.myPhotos.record(id: record.id))
        XCTAssertEqual(PostLater.crewsHaving(now, legacyGroupID: nil, me: "me", posts: [:]), [room])
        let restarted = SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { "me" })
        XCTAssertEqual(restarted.crewsAwaitingPhoto(takenAt: record.takenAt), [room])
    }

    func testAPhotoThatCantBePostedYetSaysSoAndStaysMine() async throws {
        let (social, provider, record) = try await loading(signsIn: false)
        let ids = provider.crews.groupIDs
        let result = await social.publishPhoto(record, to: ids)
        XCTAssertEqual(result.posted, [])
        let said = try XCTUnwrap(result.failure)
        XCTAssertTrue(said.hasPrefix("Not posted to lab, room"), said)
        XCTAssertFalse(said.contains("Join"), "I'm in a Crew: \(said)")
        XCTAssertEqual(provider.crewsAwaitingPhoto(takenAt: record.takenAt), [], "nothing goes out later by surprise")
        let still = try XCTUnwrap(social.myPhotos.record(id: record.id))
        XCTAssertEqual(PostLater.crewsHaving(still, legacyGroupID: nil, me: "me", posts: [:]), [], "so Me offers it again")
    }

    func testWithoutACrewThereIsNothingToPostTo() async throws {
        let (_, _, record) = try await loading(signsIn: true)
        let nobody = SocialModel(provider: SyncProvider(isFirebaseConfigured: true, store: CircleStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite + "-none")))))
        let result = await nobody.publishPhoto(record, to: [])
        XCTAssertEqual(result.failure, SocialErrorText.notInCircle)
    }

    /// Season in Settings: what I typed stays while a Crew loads and when it's there; an untouched form is filled in.
    @MainActor
    func testWhatITypedForASeasonStays() {
        let fall = Season(id: "fall", name: "Fall", start: .now, end: .now.addingTimeInterval(100 * 86_400))
        var form = SeasonForm()
        form.show(fall)
        XCTAssertEqual(form.fields.name, "Fall", "nothing typed: the season that runs")
        form.show(nil)   // another Crew, still loading
        XCTAssertEqual(form.fields.name, "")
        XCTAssertNil(form.existing)
        form.fields.name = "Second semester"
        form.show(fall)
        XCTAssertEqual(form.fields.name, "Second semester")
        XCTAssertEqual(form.existing, fall, "it can still be taken away")
    }
}
