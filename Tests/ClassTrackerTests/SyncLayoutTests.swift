import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Deterministic RNG so generated codes are repeatable.
private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class InviteCodeTests: XCTestCase {
    func testAlphabetHasNoLookAlikes() {
        XCTAssertEqual(InviteCode.alphabet.count, 31)
        XCTAssertEqual(Set(InviteCode.alphabet).count, 31)
        for c in "IL1O0" { XCTAssertFalse(InviteCode.alphabet.contains(c), "\(c) should be excluded") }
    }

    func testGeneratedCodesAreValidAndVaried() {
        var rng = SeededRNG(state: 42)
        var seen = Set<String>()
        for _ in 0..<2_000 {
            let code = InviteCode.generate(using: &rng)
            XCTAssertEqual(code.count, 6)
            XCTAssertEqual(InviteCode.normalize(code), code)
            seen.insert(code)
        }
        XCTAssertGreaterThan(seen.count, 1_990)
        XCTAssertEqual(InviteCode.normalize(InviteCode.generate())?.count, 6)
    }

    func testSameSeedSameCode() {
        var a = SeededRNG(state: 7), b = SeededRNG(state: 7)
        XCTAssertEqual(InviteCode.generate(using: &a), InviteCode.generate(using: &b))
    }

    func testEveryLetterCanAppear() {
        var rng = SeededRNG(state: 1)
        var used = Set<Character>()
        for _ in 0..<500 { used.formUnion(InviteCode.generate(using: &rng)) }
        XCTAssertEqual(used, Set(InviteCode.alphabet))
    }

    func testNormalizeAcceptsCaseSpacesAndDashes() {
        XCTAssertEqual(InviteCode.normalize("abc-def"), "ABCDEF")
        XCTAssertEqual(InviteCode.normalize(" ABC DEF "), "ABCDEF")
        XCTAssertEqual(InviteCode.normalize("k7m-2pq"), "K7M2PQ")
    }

    func testNormalizeRejectsBadCodes() {
        XCTAssertNil(InviteCode.normalize(""))
        XCTAssertNil(InviteCode.normalize("ABCDE"))
        XCTAssertNil(InviteCode.normalize("ABCDEFG"))
        XCTAssertNil(InviteCode.normalize("ABCDE0")) // zero
        XCTAssertNil(InviteCode.normalize("ABCDEO")) // letter O
        XCTAssertNil(InviteCode.normalize("ABCDE1"))
        XCTAssertNil(InviteCode.normalize("ABCDEI"))
        XCTAssertNil(InviteCode.normalize("ABCDEL"))
        XCTAssertNil(InviteCode.normalize("ABC_DE"))
        XCTAssertNil(InviteCode.normalize("ÄBCDEF"))
    }

    func testDisplay() {
        XCTAssertEqual(InviteCode.display("ABCDEF"), "ABC DEF")
        XCTAssertEqual(InviteCode.display("ABC"), "ABC")
    }

    /// The rules file checks the same shape; this keeps the two in step.
    func testRulesRegexMatchesAlphabet() throws {
        let regex = try NSRegularExpression(pattern: "^[A-HJKMNP-Z2-9]{6}$")
        var rng = SeededRNG(state: 3)
        for _ in 0..<500 {
            let code = InviteCode.generate(using: &rng)
            XCTAssertNotNil(regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)), code)
        }
        for bad in ["ABCDEI", "ABCDEL", "ABCDEO", "ABCDE0", "ABCDE1"] {
            XCTAssertNil(regex.firstMatch(in: bad, range: NSRange(bad.startIndex..., in: bad)), bad)
        }
    }
}

final class CircleNamesTests: XCTestCase {
    func testDisplayName() {
        XCTAssertEqual(CircleNames.displayName("  Sam   Lee \n"), "Sam Lee")
        XCTAssertNil(CircleNames.displayName("   "))
        XCTAssertNil(CircleNames.displayName(String(repeating: "a", count: 25)))
        XCTAssertEqual(CircleNames.displayName(String(repeating: "a", count: 24))?.count, 24)
        XCTAssertEqual(CircleNames.displayName("🦊 Fox"), "🦊 Fox")
    }

    func testGroupName() {
        XCTAssertEqual(CircleNames.groupName("Flat 4"), "Flat 4")
        XCTAssertNil(CircleNames.groupName(""))
        XCTAssertNil(CircleNames.groupName(String(repeating: "x", count: 41)))
    }
}

final class FirestoreLayoutTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_768_298_400)

    private func summary(member: String = "uidA", id: String = "bio#r0#d3:20260113",
                         status: SessionStatus = .verified, photo: String? = nil, note: String? = nil) -> SessionSummary {
        SessionSummary(id: id, memberID: member, classID: "bio#r0#d3", classLabel: "Bio 101",
                       scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                       minutesPresent: 45, status: status, isTest: false, isCancelled: false,
                       photoID: photo, resolutionNote: note)
    }

    func testSummaryRoundTripsEveryStatus() {
        for status in SessionStatus.allCases {
            let s = summary(status: status, photo: "p1", note: "was there")
            XCTAssertEqual(FirestoreLayout.summary(fields: FirestoreLayout.summaryFields(s)), s)
        }
    }

    func testSummaryWithoutOptionals() {
        let s = summary()
        let f = FirestoreLayout.summaryFields(s)
        XCTAssertNil(f["photoId"])
        XCTAssertNil(f["resolutionNote"])
        XCTAssertEqual(FirestoreLayout.summary(fields: f), s)
    }

    func testFirestoreNumberTypesDecode() {
        // Firestore hands back NSNumber (Int64 / Bool) rather than Swift Int / Bool.
        var f = FirestoreLayout.summaryFields(summary())
        f["minutesPresent"] = NSNumber(value: Int64(45))
        f["isTest"] = NSNumber(value: true)
        let s = FirestoreLayout.summary(fields: f)
        XCTAssertEqual(s?.minutesPresent, 45)
        XCTAssertEqual(s?.isTest, true)
    }

    func testBadSummaryIsDropped() {
        var f = FirestoreLayout.summaryFields(summary())
        f["status"] = "teleported"
        XCTAssertNil(FirestoreLayout.summary(fields: f))
        f = FirestoreLayout.summaryFields(summary())
        f["scheduledStart"] = "yesterday"
        XCTAssertNil(FirestoreLayout.summary(fields: f))
    }

    func testDocIDsArePrefixedWithMember() {
        XCTAssertEqual(FirestoreLayout.summaryDocID(memberID: "uidA", occurrenceID: "bio#r0#d3:20260113"),
                       "uidA_bio#r0#d3:20260113")
        XCTAssertEqual(FirestoreLayout.summaryDocID(memberID: "u", occurrenceID: "a/b"), "u_a_b")
        XCTAssertTrue(FirestoreLayout.newPhotoDocID(memberID: "uidA").hasPrefix("uidA_"))
    }

    func testSnapshotKeepsCurrentMembersOnlyAndSorts() {
        let members = [Member(id: "uidB", displayName: "Sam"), Member(id: "uidA", displayName: "Alex")]
        let later = SessionSummary(id: "x:20260114", memberID: "uidB", classID: "x", classLabel: "X",
                                   scheduledStart: start.addingTimeInterval(86_400),
                                   scheduledEnd: start.addingTimeInterval(86_400 + 3000),
                                   minutesPresent: 50, status: .verified)
        let leaver = summary(member: "uidGone")
        let snap = FirestoreLayout.snapshot(groupID: "g1", groupFields: ["name": "Flat 4", "agreement": "Loser buys pizza"],
                                            members: members, summaries: [later, leaver, summary()])
        XCTAssertEqual(snap.group.id, "g1")
        XCTAssertEqual(snap.group.name, "Flat 4")
        XCTAssertEqual(snap.group.agreement, "Loser buys pizza")
        XCTAssertEqual(snap.members.map(\.displayName), ["Alex", "Sam"])
        XCTAssertEqual(snap.group.memberIDs, ["uidA", "uidB"])
        XCTAssertEqual(snap.summaries.map(\.memberID), ["uidA", "uidB"])
    }

    func testAssemblerYieldsOnceEveryListenerAnswered() {
        let a = SnapshotAssembler(groupID: "g1")
        XCTAssertNil(a.update(groupFields: ["name": "Flat 4"]))
        XCTAssertNil(a.update(members: [Member(id: "uidA", displayName: "Alex")]))
        XCTAssertNil(a.update(summaries: [summary()]))
        XCTAssertNil(a.update(posts: []))
        XCTAssertNil(a.update(reactions: []))
        XCTAssertNil(a.update(comments: []))
        XCTAssertNil(a.update(proposals: []))
        let snap = a.update(cancellations: [])
        XCTAssertEqual(snap?.summaries.count, 1)
        XCTAssertEqual(a.update(summaries: [])?.summaries.count, 0)
    }

    func testPhotoFields() {
        let meta = PhotoMetadata(sessionID: "occ1", classID: "bio", takenAt: start)
        let f = FirestoreLayout.photoFields(memberID: "uidA", jpeg: Data([1, 2, 3]), metadata: meta)
        XCTAssertEqual(f["jpeg"] as? Data, Data([1, 2, 3]))
        XCTAssertEqual(f["sessionId"] as? String, "occ1")
        XCTAssertEqual(f["takenAt"] as? Date, start)
        XCTAssertEqual(f["memberId"] as? String, "uidA")
    }
}

final class PublishLedgerTests: XCTestCase {
    private func s(_ id: String, minutes: Int = 45) -> SessionSummary {
        SessionSummary(id: id, memberID: "uidA", classID: "c", classLabel: "C",
                       scheduledStart: Date(timeIntervalSince1970: 0), scheduledEnd: Date(timeIntervalSince1970: 3000),
                       minutesPresent: minutes, status: .verified)
    }

    func testOnlyChangedSummariesAreWrittenAgain() {
        var ledger = PublishLedger()
        // Classes from long before this week.
        func changed(_ list: [SessionSummary]) -> [SessionSummary] { ledger.changed(list, weekStart: .distantFuture) }
        XCTAssertEqual(changed([s("a"), s("b")]).map(\.id), ["a", "b"])
        ledger.record([s("a"), s("b")])
        XCTAssertTrue(changed([s("a"), s("b")]).isEmpty)
        XCTAssertEqual(changed([s("a", minutes: 50), s("b"), s("c")]).map(\.id), ["a", "c"])
        ledger.forget(key: s("b").key)
        XCTAssertEqual(changed([s("b")]).map(\.id), ["b"])
    }

    func testCircleStorePersists() {
        let defaults = UserDefaults(suiteName: "CircleStoreTests-\(UUID().uuidString)")!
        let store = CircleStore(defaults: defaults)
        XCTAssertNil(store.membership)
        XCTAssertEqual(store.displayName, "")

        let m = CircleMembership(groupID: "g1", groupName: "Flat 4", inviteCode: "ABCDEF")
        store.membership = m
        store.displayName = "Sam"
        var ledger = PublishLedger()
        ledger.record([s("a")])
        store.saveLedger(ledger, groupID: "g1", memberID: "uidA")

        let again = CircleStore(defaults: defaults)
        XCTAssertEqual(again.membership, m)
        XCTAssertEqual(again.displayName, "Sam")
        XCTAssertEqual(again.ledger(groupID: "g1", memberID: "uidA"), ledger)
        XCTAssertEqual(again.ledger(groupID: "g2", memberID: "uidA"), PublishLedger())

        again.clearLedger(groupID: "g1", memberID: "uidA")
        again.membership = nil
        XCTAssertNil(CircleStore(defaults: defaults).membership)
        XCTAssertEqual(CircleStore(defaults: defaults).ledger(groupID: "g1", memberID: "uidA"), PublishLedger())
    }
}

/// Runs the real Firebase SDK offline (no project, no network): the SDK links, starts, and our mapping
/// survives Firestore's own types.
final class FirestoreSelfTestTests: XCTestCase {
    func testRoundTripThroughOfflineFirestore() async throws {
        let start = Date(timeIntervalSince1970: 1_768_298_400.5)
        let s = SessionSummary(id: "bio#r0#d3:20260113", memberID: "uidA", classID: "bio#r0#d3", classLabel: "Bio 101",
                               scheduledStart: start, scheduledEnd: start.addingTimeInterval(3000), minutesPresent: 45,
                               status: .lateCheckIn, isTest: true, isCancelled: false, photoID: "p1",
                               resolutionNote: nil)
        let jpeg = Data((0..<60_000).map { UInt8($0 % 251) })
        let result = try await FirestoreSelfTest.roundTrip(s, photo: jpeg,
                                                           metadata: PhotoMetadata(sessionID: s.id, classID: s.classID, takenAt: start))
        XCTAssertEqual(result.summary, s)
        XCTAssertEqual(result.photo, jpeg)
        XCTAssertEqual(result.takenAt, start)
    }
}
