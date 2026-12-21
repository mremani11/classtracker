import XCTest
@testable import ClassDomain

final class ProposalTests: XCTestCase {
    let members = ["alex", "sam", "riley"]
    // Week of Mon 14 Dec 2026 (New York). Next Monday: 21 Dec.
    let wednesday = at(2026, 12, 16, 12)
    let nextMonday = at(2026, 12, 21)

    private func propose(_ text: String = "Loser buys pizza", by member: String = "alex",
                         at t: Date? = nil, existing: [SettingProposal] = [], id: String = "p1",
                         members: [String]? = nil) throws -> [SettingProposal] {
        try Proposals.propose(id: id, change: .agreement(text: text), by: member, memberIDs: members ?? self.members,
                              existing: existing, at: t ?? wednesday, calendar: newYork)
    }

    func testAppliesOnlyWhenEveryoneAgrees() throws {
        var p = try propose()[0]
        XCTAssertEqual(p.acceptedBy, ["alex"])
        XCTAssertTrue(p.isOpen)
        p = try Proposals.accept(p, by: "sam", memberIDs: members, at: wednesday.adding(hours: 1), calendar: newYork)
        XCTAssertTrue(p.isOpen)
        XCTAssertEqual(p.waitingOn(memberIDs: members), ["riley"])
        // Accepting twice changes nothing.
        XCTAssertEqual(try Proposals.accept(p, by: "sam", memberIDs: members, at: wednesday, calendar: newYork), p)
        let agreedAt = wednesday.adding(hours: 2)
        p = try Proposals.accept(p, by: "riley", memberIDs: members, at: agreedAt, calendar: newYork)
        XCTAssertEqual(p.outcome, .agreed)
        XCTAssertEqual(p.agreedAt, agreedAt)
        XCTAssertEqual(p.effectiveFrom, nextMonday)
        XCTAssertThrowsError(try Proposals.accept(p, by: "sam", memberIDs: members, at: agreedAt, calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .proposalClosed("p1"))
        }
    }

    func testWeekLockTakesEffectNextMonday() {
        // Agreed any time in the week → next Monday 00:00.
        XCTAssertEqual(Proposals.effectiveDate(agreedAt: at(2026, 12, 14, 0, 0), calendar: newYork), nextMonday,
                       "Monday 00:00 exactly: the week has started, so it waits a week")
        XCTAssertEqual(Proposals.effectiveDate(agreedAt: at(2026, 12, 14, 0, 1), calendar: newYork), nextMonday)
        XCTAssertEqual(Proposals.effectiveDate(agreedAt: wednesday, calendar: newYork), nextMonday)
        XCTAssertEqual(Proposals.effectiveDate(agreedAt: at(2026, 12, 20, 23, 59), calendar: newYork), nextMonday,
                       "Sunday 23:59 → one minute later")
        XCTAssertEqual(Proposals.effectiveDate(agreedAt: nextMonday, calendar: newYork), at(2026, 12, 28))
        // Local time: the same instant is a different week in Amsterdam.
        let sundayEveningNY = at(2026, 12, 20, 20) // = Monday 02:00 in Amsterdam
        XCTAssertEqual(Proposals.effectiveDate(agreedAt: sundayEveningNY, calendar: amsterdam), at(2026, 12, 28, 0, 0, amsterdam))
    }

    func testResolveKeepsTheLockedAgreementUntilMonday() throws {
        var p = try propose()[0]
        for m in ["sam", "riley"] {
            p = try Proposals.accept(p, by: m, memberIDs: members, at: wednesday, calendar: newYork)
        }
        let during = Proposals.resolve(baselineAgreement: "Old stakes", baselineSeason: nil, proposals: [p],
                                       at: at(2026, 12, 20, 23, 59))
        XCTAssertEqual(during.agreement, Agreement(text: "Old stakes"))
        XCTAssertEqual(during.upcoming, [p])
        let after = Proposals.resolve(baselineAgreement: "Old stakes", baselineSeason: nil, proposals: [p], at: nextMonday)
        XCTAssertEqual(after.agreement, Agreement(text: "Loser buys pizza", effectiveFrom: nextMonday, proposalID: "p1"))
        XCTAssertTrue(after.upcoming.isEmpty)
    }

    func testLaterAgreedWinsOnTheSameMonday() throws {
        var a = try propose("A")[0]
        a = try Proposals.accept(a, by: "sam", memberIDs: members, at: wednesday, calendar: newYork)
        a = try Proposals.accept(a, by: "riley", memberIDs: members, at: wednesday, calendar: newYork)
        var b = try propose("B", existing: [a], id: "p2")[0]
        b = try Proposals.accept(b, by: "sam", memberIDs: members, at: wednesday.adding(hours: 5), calendar: newYork)
        b = try Proposals.accept(b, by: "riley", memberIDs: members, at: wednesday.adding(hours: 5), calendar: newYork)
        XCTAssertEqual(a.outcome, .agreed, "an agreed proposal is not superseded")
        let s = Proposals.resolve(baselineAgreement: "base", baselineSeason: nil, proposals: [b, a], at: nextMonday)
        XCTAssertEqual(s.agreement.text, "B")
    }

    func testDeclineKillsIt() throws {
        let p = try propose()[0]
        let d = try Proposals.decline(p, by: "riley", memberIDs: members, at: wednesday)
        XCTAssertEqual(d.outcome, .declined)
        XCTAssertEqual(d.declinedBy, "riley")
        XCTAssertThrowsError(try Proposals.accept(d, by: "sam", memberIDs: members, at: wednesday, calendar: newYork))
        let s = Proposals.resolve(baselineAgreement: "base", baselineSeason: nil, proposals: [d], at: later)
        XCTAssertEqual(s.agreement.text, "base")
        XCTAssertTrue(s.open.isEmpty)
    }

    func testNewProposalSupersedesTheOpenOneOnTheSameSubject() throws {
        let first = try propose()[0]
        let season = try Proposals.propose(id: "s1", change: .season(nil), by: "sam", memberIDs: members,
                                           existing: [first], at: wednesday, calendar: newYork)
        XCTAssertEqual(season.count, 1, "different subject: nothing superseded")
        let changed = try propose("Newer", by: "sam", existing: [first, season[0]], id: "p2")
        XCTAssertEqual(changed.map(\.id), ["p2", "p1"])
        XCTAssertEqual(changed[1].outcome, .superseded)
    }

    func testMembershipIsCheckedAtAcceptance() throws {
        var p = try propose()[0]
        p = try Proposals.accept(p, by: "sam", memberIDs: members, at: wednesday, calendar: newYork)
        // Riley left: the remaining members have all accepted, so the next acceptance closes it.
        let left = ["alex", "sam"]
        let closed = try Proposals.accept(p, by: "alex", memberIDs: left, at: wednesday, calendar: newYork)
        XCTAssertEqual(closed.outcome, .agreed)
        // Someone joined: they must accept too.
        let joined = members + ["casey"]
        var q = try propose(id: "p2", members: joined)[0]
        for m in ["sam", "riley"] { q = try Proposals.accept(q, by: m, memberIDs: joined, at: wednesday, calendar: newYork) }
        XCTAssertTrue(q.isOpen)
        XCTAssertThrowsError(try Proposals.accept(q, by: "stranger", memberIDs: joined, at: wednesday, calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .notAMember("stranger"))
        }
    }

    func testSoloGroupAgreesOnProposing() throws {
        let p = try propose(members: ["alex"])[0]
        XCTAssertEqual(p.outcome, .agreed)
        XCTAssertEqual(p.effectiveFrom, nextMonday)
    }

    func testValidation() {
        XCTAssertThrowsError(try propose("   ")) { XCTAssertEqual($0 as? SocialError, .invalidAgreement(.empty)) }
        XCTAssertThrowsError(try propose(String(repeating: "x", count: 501))) {
            XCTAssertEqual($0 as? SocialError, .invalidAgreement(.tooLong(characters: 501, limit: 500)))
        }
        XCTAssertEqual(try propose("  trimmed  ")[0].change, .agreement(text: "trimmed"))
        let bad = Season(id: "s", name: "S", start: nextMonday, end: wednesday)
        XCTAssertThrowsError(try Proposals.propose(id: "s", change: .season(bad), by: "alex", memberIDs: members,
                                                   existing: [], at: wednesday, calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .invalidSeason)
        }
        XCTAssertThrowsError(try propose(by: "stranger")) { XCTAssertEqual($0 as? SocialError, .notAMember("stranger")) }
    }

    func testSeasonIsAGroupSettingLikeTheAgreement() throws {
        let season = Season(id: "s2", name: "Second semester", start: at(2027, 1, 4), end: at(2027, 5, 1))
        var p = try Proposals.propose(id: "s", change: .season(season), by: "alex", memberIDs: members,
                                      existing: [], at: wednesday, calendar: newYork)[0]
        for m in ["sam", "riley"] { p = try Proposals.accept(p, by: m, memberIDs: members, at: wednesday, calendar: newYork) }
        let base = Season(id: "s1", name: "Fall", start: at(2026, 9, 1), end: at(2026, 12, 23))
        XCTAssertEqual(Proposals.resolve(baselineAgreement: "", baselineSeason: base, proposals: [p], at: wednesday).season, base)
        let after = Proposals.resolve(baselineAgreement: "", baselineSeason: base, proposals: [p], at: nextMonday)
        XCTAssertEqual(after.season, season)
        XCTAssertEqual(after.seasonProposalID, "s")
        // Clearing the season is a proposal too.
        var clear = try Proposals.propose(id: "c", change: .season(nil), by: "sam", memberIDs: members,
                                          existing: [p], at: nextMonday, calendar: newYork)[0]
        for m in ["alex", "riley"] { clear = try Proposals.accept(clear, by: m, memberIDs: members, at: nextMonday, calendar: newYork) }
        XCTAssertNil(Proposals.resolve(baselineAgreement: "", baselineSeason: base, proposals: [p, clear], at: at(2026, 12, 28)).season)
    }

    func testCodableRoundTrip() throws {
        let p = try Proposals.propose(id: "s", change: .season(nil), by: "alex", memberIDs: members,
                                      existing: [], at: wednesday, calendar: newYork)[0]
        let q = try propose()[0]
        for x in [p, q] {
            XCTAssertEqual(try JSONDecoder().decode(SettingProposal.self, from: JSONEncoder().encode(x)), x)
        }
    }
}
