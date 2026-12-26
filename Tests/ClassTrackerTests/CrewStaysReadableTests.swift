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
}
