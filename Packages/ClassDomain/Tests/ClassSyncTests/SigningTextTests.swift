import XCTest
import ClassDomain
@testable import ClassSync

/// A signature is permanent, so it only ever goes on the text its signer saw (stage 8, fix round 1).
final class SigningTextTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private func at(_ day: Int, _ hour: Int = 16) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }
    /// Thursday 17 Dec 2026.
    private var now: Date { at(17) }
    private let ink = SignatureStrokes(strokes: [[.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.4)]])

    private func crew(bet: String = "") -> GroupSnapshot {
        let ids = ["jo", "sam", "kim"]
        return GroupSnapshot(group: FriendGroup(id: "g", name: "G", memberIDs: ids, agreement: bet),
                             members: ids.map { Member(id: $0, displayName: $0) }, summaries: [])
    }

    private func refused<T>(_ expected: SocialError, _ s: inout GroupSnapshot, line: UInt = #line,
                            _ body: (inout GroupSnapshot) throws -> T) {
        let before = s
        XCTAssertThrowsError(try body(&s), line: line) { XCTAssertEqual($0 as? SocialError, expected, line: line) }
        XCTAssertEqual(s, before, "nothing is stored", line: line)
    }

    // MARK: The first bet

    func testMyFirstBetIsSignedWhenItReallyIsTheFirst() throws {
        var s = crew()
        try s.propose(id: "p", change: .agreement(text: " sings karaoke\n"), by: "sam", strokes: ink, seen: "sings karaoke",
                      at: now, calendar: calendar)
        XCTAssertEqual(s.signature("sam")?.strokes, ink)
        XCTAssertEqual(Bet.textToSign(s.settings(at: now)), "sings karaoke")
    }

    func testSomeoneElsesFirstBetCameIn() throws {
        var s = crew()
        try s.propose(id: "p", change: .agreement(text: "buys coffee"), by: "jo", strokes: ink, seen: "buys coffee", at: now, calendar: calendar)
        // Drawn, and with my name: neither may end up on Jo's bet, and neither may look as if it was signed.
        for strokes in [ink, nil] {
            refused(.notTheFirstBet, &s) {
                try $0.propose(id: "q", change: .agreement(text: "sings karaoke"), by: "sam", strokes: strokes, seen: "sings karaoke",
                               at: now, calendar: calendar)
            }
        }
        // Also when both wrote the same words: it's still Jo's paper.
        refused(.notTheFirstBet, &s) {
            try $0.propose(id: "q", change: .agreement(text: "buys coffee"), by: "sam", strokes: ink, seen: "buys coffee", at: now, calendar: calendar)
        }
        XCTAssertNil(s.signature("sam"))
        // As a change, without a signature, it still goes through.
        try s.propose(id: "q", change: .agreement(text: "sings karaoke"), by: "sam", at: now, calendar: calendar)
        XCTAssertEqual(s.proposal("q")?.isOpen, true)
        XCTAssertNil(s.signature("sam"))
    }

    func testTheProposedTextMustBeTheOneOnMyScreen() {
        var s = crew()
        refused(.betChanged, &s) {
            try $0.propose(id: "p", change: .agreement(text: "buys coffee"), by: "sam", strokes: ink, seen: "sings karaoke", at: now, calendar: calendar)
        }
    }

    func testAnotherBetThatStillWinsOnMondayIsntSigned() throws {
        // Everyone who signed left, but their agreed bet is still coming, and by its clock it was agreed later.
        var s = crew()
        s.proposals = [SettingProposal(id: "old", proposerID: "gone", createdAt: at(18), change: .agreement(text: "buys coffee"),
                                       acceptedBy: ["gone"], outcome: .agreed, closedAt: at(18), effectiveFrom: at(21, 0))]
        refused(.betChanged, &s) {
            try $0.propose(id: "p", change: .agreement(text: "sings karaoke"), by: "sam", strokes: ink, seen: "sings karaoke", at: now, calendar: calendar)
        }
    }

    // MARK: A bet that exists

    func testSigningTheBetThatIsShown() throws {
        var s = crew(bet: "buys coffee ")
        try s.signAgreement(by: "sam", strokes: ink, seen: "buys coffee", at: now, calendar: calendar)
        XCTAssertEqual(s.signature("sam")?.strokes, ink)
        // The old call, without a text, works as before.
        XCTAssertNotNil(try s.signAgreement(by: "kim", at: now, calendar: calendar))
    }

    func testTheBetChangedUnderMySignature() throws {
        var s = crew(bet: "buys coffee")
        try s.signAgreement(by: "jo", at: at(1), calendar: calendar)
        try s.propose(id: "p", change: .agreement(text: "sings karaoke"), by: "jo", at: now, calendar: calendar)
        // Coffee runs until Monday, karaoke starts then, and so does my signature: it's for karaoke.
        XCTAssertEqual(s.settings(at: now).agreement.text, "buys coffee")
        for strokes in [ink, nil] {
            refused(.betChanged, &s) { try $0.signAgreement(by: "sam", strokes: strokes, seen: "buys coffee", at: now, calendar: calendar) }
        }
        try s.signAgreement(by: "sam", strokes: ink, seen: "sings karaoke", at: now, calendar: calendar)
        XCTAssertEqual(s.signature("sam")?.effectiveFrom, at(21, 0))
        XCTAssertEqual(s.settings(at: at(21, 0)).agreement.text, "sings karaoke")
    }

    func testAnOpenChangeIsntWhatISign() throws {
        var s = crew(bet: "buys coffee")
        try s.signAgreement(by: "jo", at: at(1), calendar: calendar)
        try s.signAgreement(by: "kim", at: at(1), calendar: calendar)
        try s.propose(id: "p", change: .agreement(text: "sings karaoke"), by: "jo", at: now, calendar: calendar)
        refused(.betChanged, &s) { try $0.signAgreement(by: "sam", strokes: ink, seen: "sings karaoke", at: now, calendar: calendar) }
        try s.signAgreement(by: "sam", strokes: ink, seen: "buys coffee", at: now, calendar: calendar)
        XCTAssertEqual(s.waitingOn(s.proposal("p")!), ["kim", "sam"], "and now the change needs me too")
    }

    func testSigningTwiceSaysSo() throws {
        var s = crew(bet: "buys coffee")
        try s.signAgreement(by: "sam", strokes: ink, seen: "buys coffee", at: now, calendar: calendar)
        refused(.alreadySigned, &s) { try $0.signAgreement(by: "sam", seen: "buys coffee", at: now, calendar: calendar) }
        refused(.alreadySigned, &s) {
            try $0.propose(id: "p", change: .agreement(text: "x y"), by: "sam", seen: "x y", at: now, calendar: calendar)
        }
        XCTAssertNil(try s.signAgreement(by: "sam", at: now, calendar: calendar), "the old call stays a no-op")
    }

    func testNoBetAnyMore() {
        var s = crew()
        refused(.noAgreementToSign, &s) { try $0.signAgreement(by: "sam", strokes: ink, seen: "buys coffee", at: now, calendar: calendar) }
    }

    func testFakeSyncChecksTheTextToo() async throws {
        let now = self.now
        let s = crew()
        let sync = FakeSync(currentMember: s.members[1], group: s.group, members: s.members, calendar: calendar, now: { now })
        let calendar = self.calendar
        try await sync.simulateRemote {
            _ = try $0.propose(id: "p", change: .agreement(text: "buys coffee"), by: "jo", at: now, calendar: calendar)
        }
        func fails(_ expected: SocialError, _ body: () async throws -> Void) async {
            do { try await body(); XCTFail("should throw") } catch { XCTAssertEqual(error as? SocialError, expected) }
        }
        await fails(.notTheFirstBet) { _ = try await sync.proposeAgreement("sings", strokes: ink, seen: "sings") }
        await fails(.betChanged) { try await sync.signAgreement(strokes: ink, seen: "sings") }
        try await sync.signAgreement(strokes: ink, seen: "buys coffee")
        let signed = await sync.snapshot().signature("sam")
        XCTAssertEqual(signed?.strokes, ink)
    }
}
