import XCTest
import FirebaseFirestore
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Errors on their way to a screen, and trying again after them.
final class SyncTroubleTests: XCTestCase {
    /// As FirebaseAuth 13.3 gives it when anonymous sign-in or new sign-ups are off.
    private static let setupOff = NSError(domain: SyncProblem.authDomain, code: 17085,
                                          userInfo: [NSLocalizedDescriptionKey: "This operation is restricted to administrators only."])
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        suite = "ct-trouble-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { UserDefaults().removePersistentDomain(forName: suite) }

    private func kind(_ error: Error) -> SyncProblem.Kind? {
        (SyncTrouble.explain(error, what: "test", defaults: defaults) as? SyncProblem)?.kind
    }

    func testFirebasesErrorsInWords() {
        XCTAssertEqual(SyncProblem.databaseDomain, FirestoreErrorDomain)
        func firestore(_ code: FirestoreErrorCode.Code) -> Error { NSError(domain: FirestoreErrorDomain, code: code.rawValue) }
        XCTAssertEqual(kind(Self.setupOff), .setupOff)
        XCTAssertEqual(kind(firestore(.unavailable)), .offline)
        XCTAssertEqual(kind(firestore(.deadlineExceeded)), .offline)
        XCTAssertEqual(kind(firestore(.permissionDenied)), .noPermission)
        XCTAssertEqual(kind(firestore(.resourceExhausted)), .dailyLimit)
        XCTAssertEqual(kind(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(kind(CocoaError(.fileReadUnknown)), .unknown)
        XCTAssertFalse(SyncTrouble.message(for: Self.setupOff, what: "test", defaults: defaults).contains("administrators"))
    }

    /// FirebaseAuth has no code for this one and hides the server's word in an underlying error.
    func testAuthenticationNeverSetUp() {
        let inside = NSError(domain: "FIRAuthInternalErrorDomain", code: 3,
                             userInfo: ["FIRAuthErrorUserInfoDeserializedResponseKey": ["code": 400, "message": "CONFIGURATION_NOT_FOUND"]])
        XCTAssertEqual(kind(NSError(domain: SyncProblem.authDomain, code: 17999, userInfo: [NSUnderlyingErrorKey: inside])), .setupOff)
    }

    func testOurOwnWordsStay() {
        XCTAssertEqual(SyncTrouble.explain(CircleError.codeNotFound, what: "test", defaults: defaults) as? CircleError, .codeNotFound)
        XCTAssertEqual(SyncTrouble.message(for: CircleError.noAnswer, what: "test", defaults: defaults), CircleError.noAnswer.errorDescription)
        XCTAssertEqual(SyncTrouble.message(for: SocialError.votingClosed, what: "test", defaults: defaults), SocialError.votingClosed.message)
        XCTAssertEqual(SyncTrouble.message(for: SnapshotHubError.notSyncedYet, what: "test", defaults: defaults),
                       SnapshotHubError.notSyncedYet.errorDescription)
        XCTAssertNil(SyncTrouble.last(in: defaults), "nothing for the owner to fix")
    }

    func testTheLastProblemIsKeptForDebugSettings() {
        let now = Date(timeIntervalSince1970: 1_768_400_000)
        _ = SyncTrouble.explain(Self.setupOff, what: "create", defaults: defaults, now: now)
        XCTAssertEqual(SyncTrouble.last(in: defaults),
                       SyncTrouble.Last(what: "create", problem: SyncProblem(domain: SyncProblem.authDomain, code: 17085), date: now))
    }

    // MARK: Signing in

    private actor Server {
        private(set) var calls = 0
        private var error: Error?
        init(_ error: Error?) { self.error = error }
        func switchOn() { error = nil }
        func signIn() async throws -> String {
            calls += 1
            let person = "uid\(calls)"
            try await Task.sleep(for: .milliseconds(50))
            if let error { throw error }
            return person
        }
    }

    func testSigningInAgainAsksAfresh() async throws {
        let server = Server(Self.setupOff)
        let signIn = SignIn(current: { nil }) { try await server.signIn() }
        for _ in 0..<2 {
            do {
                _ = try await signIn.uid()
                XCTFail("should throw")
            } catch { XCTAssertEqual((error as NSError).code, 17085) }
        }
        await server.switchOn()
        let uid = try await signIn.uid()
        XCTAssertEqual(uid, "uid3")
    }

    func testTwoAtOnceAreOnePerson() async throws {
        let server = Server(nil)
        let signIn = SignIn(current: { nil }) { try await server.signIn() }
        async let one = signIn.uid()
        async let two = signIn.uid()
        let both = try await [one, two]
        XCTAssertEqual(both, ["uid1", "uid1"])
        let calls = await server.calls
        XCTAssertEqual(calls, 1)
    }

    /// The real create and join, up to the point where they'd need a server. Nothing is left behind, so the next
    /// try starts clean.
    func testNothingIsStartedWhenSigningInFails() async throws {
        let signIn = CircleService.signIn
        defer { CircleService.signIn = signIn }
        CircleService.signIn = { throw Self.setupOff }
        let store = CircleStore(defaults: defaults)
        func fails(_ what: String, _ action: () async throws -> Void) async {
            do {
                try await action()
                XCTFail("\(what) should throw")
            } catch { XCTAssertEqual((error as? SyncProblem)?.code, "AUTH-17085", what) }
        }
        await fails("create") { _ = try await CircleService.create(groupName: "Lab Rats", displayName: "Ana", store: store) }
        XCTAssertNil(store.crewStart, "no half-made Crew")
        await fails("code") { _ = try await CircleService.groupID(forCode: "K7M4QX") }
        await fails("join") { _ = try await CircleService.join(code: "K7M4QX", displayName: "Ana") }
        await fails("leave") { try await CircleService.leave(groupID: "lab") }
        await fails("rename") { try await CircleService.setDisplayName("Ana", groupID: "lab") }
    }

    // MARK: Refused reads

    func testARefusedCrewSaysSoInsteadOfBlamingTheConnection() async {
        let hub = SnapshotHub(), refused = SyncProblem(domain: SyncProblem.databaseDomain, code: 7)
        let old = hub.claimAttachment()!
        hub.fail(refused, attachment: old)
        XCTAssertEqual(hub.failure, refused)
        let asked = Date()
        let none = await hub.firstSnapshot(timeout: 10)
        XCTAssertNil(none)
        XCTAssertLessThan(Date().timeIntervalSince(asked), 5, "no waiting for what won't come")
        hub.detachListeners()
        XCTAssertNil(hub.failure, "new listeners, new chance")
        _ = hub.claimAttachment()
        hub.fail(refused, attachment: old)
        XCTAssertNil(hub.failure, "from listeners that are gone")
    }

    /// An old copy is on screen, but not with what a command needs: listen once more, for that command only.
    func testAnOldCopyWithoutThePartsNeedsNewListeners() {
        let hub = SnapshotHub(), refused = SyncProblem(domain: SyncProblem.databaseDomain, code: 7)
        let first = hub.claimAttachment()!
        hub.receive(GroupSnapshot(group: FriendGroup(id: "g", name: "G", memberIDs: [], agreement: ""), members: [],
                                  summaries: [], loaded: []), attachment: first)
        XCTAssertFalse(hub.needsNewListeners(for: .conversations), "still coming")
        hub.fail(refused, attachment: first)
        XCTAssertTrue(hub.needsNewListeners(for: .conversations))
        XCTAssertFalse(hub.needsNewListeners(for: []), "the old copy will do")
        hub.detachListeners()
        _ = hub.claimAttachment()
        XCTAssertFalse(hub.needsNewListeners(for: .conversations), "asked again, no answer yet")
    }

    // MARK: Every social command

    @MainActor
    func testEverySocialCommandSaysItPlainlyAndWorksLater() async throws {
        let db = try await FirestoreSelfTest.offlineFirestore()
        let server = Server(Self.setupOff)
        let sync = FirebaseSync(groupID: "selftest-\(UUID().uuidString)", fallbackDisplayName: "Ana", db: db,
                                store: CircleStore(defaults: defaults),
                                archive: SharedPhotoArchive(jpeg: { _ in nil }, notShared: { _, _ in }),
                                identity: {
                                    _ = try await server.signIn()
                                    return "me"
                                })
        let liveSync = SocialModel.liveSync, fakeData = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        defer {
            SocialModel.liveSync = liveSync
            UserDefaults.standard.set(fakeData, forKey: DataFlags.useFakeDataKey)
        }
        SocialModel.liveSync = { sync }
        DataFlags.useFakeData = false
        let social = SocialModel()
        social.refresh()

        let request = CancellationRequest(sessionID: "bio:20261218", classID: "bio", classLabel: "Bio",
                                          scheduledStart: .now, scheduledEnd: .now.addingTimeInterval(3000))
        let answers: [(String, String?)] = [
            ("react", await social.run { try await $0.react("🔥", to: "photo:x") }),
            ("comment", await social.comment("Nice", on: "x")),
            ("reply", await social.reply("Thanks", to: "x")),
            ("vote", await social.vote("x", keep: true)),
            ("challenge", await social.challenge("x", reason: nil)),
            ("cancellation", await social.postCancellation(request)),
            ("sign", await social.signAgreement()),
            ("write the bet", await social.proposeAgreement("Loser sings")),
            ("accept", await social.accept("x")),
            ("post", await social.run { _ = try await $0.publishPhoto(Data([1]), metadata: PhotoMetadata(takenAt: .now)) }),
            ("delete a photo", await social.run { try await $0.deletePhoto("me_x") }),
        ]
        let words = SyncProblem(domain: SyncProblem.authDomain, code: 17085).message
        for (what, said) in answers { XCTAssertEqual(said, words, what) }

        await server.switchOn()
        let later = await social.run { try await $0.deletePhoto("me_x") }
        XCTAssertNil(later, "the same app, without a restart")
    }
}
