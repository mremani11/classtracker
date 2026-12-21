import XCTest
@testable import ClassDomain

final class BetTests: XCTestCase {
    let members = ["alex", "sam", "riley", "casey"]
    // Week of Mon 14 Dec 2026 (New York). Next Monday: 21 Dec.
    let wednesday = at(2026, 12, 16, 12)
    let nextMonday = at(2026, 12, 21)

    private func signature(_ id: String, at t: Date) -> AgreementSignature {
        AgreementSignature(memberID: id, signedAt: t, effectiveFrom: Proposals.effectiveDate(agreedAt: t, calendar: newYork))
    }

    private var withAgreement: GroupSettings { GroupSettings(agreement: Agreement(text: "Loser buys coffee"), season: nil) }

    func testSigningMidWeekIsInFromNextMonday() throws {
        let s = try XCTUnwrap(Bet.sign(by: "sam", memberIDs: members, existing: [], settings: withAgreement,
                                       at: wednesday, calendar: newYork))
        XCTAssertEqual(s.effectiveFrom, nextMonday)
        XCTAssertEqual(Bet.signers([s], memberIDs: members), ["sam"])
        XCTAssertEqual(Bet.inTheBet([s], memberIDs: members, agreementInForce: true, at: wednesday), [])
        XCTAssertEqual(Bet.inTheBet([s], memberIDs: members, agreementInForce: true, at: nextMonday), ["sam"])
        // Monday 00:00 exactly: the week has started, so it waits for the next one.
        let monday = at(2026, 12, 14)
        XCTAssertEqual(try Bet.sign(by: "sam", memberIDs: members, existing: [], settings: withAgreement,
                                    at: monday, calendar: newYork)?.effectiveFrom, nextMonday)
        // Signing twice is a no-op.
        XCTAssertNil(try Bet.sign(by: "sam", memberIDs: members, existing: [s], settings: withAgreement,
                                  at: wednesday, calendar: newYork))
    }

    func testNoAgreementNothingToSign() {
        let none = GroupSettings(agreement: Agreement(text: ""), season: nil)
        XCTAssertFalse(Bet.hasAgreement(none))
        XCTAssertThrowsError(try Bet.sign(by: "sam", memberIDs: members, existing: [], settings: none,
                                          at: wednesday, calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .noAgreementToSign)
        }
        XCTAssertThrowsError(try Bet.sign(by: "stranger", memberIDs: members, existing: [], settings: withAgreement,
                                          at: wednesday, calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .notAMember("stranger"))
        }
        // Nobody is in the bet without an Agreement in force, signatures or not.
        let s = signature("sam", at: at(2026, 11, 1))
        XCTAssertEqual(Bet.inTheBet([s], memberIDs: members, agreementInForce: false, at: wednesday), [])
    }

    func testAnAgreedButNotYetInForceAgreementCanBeSigned() throws {
        let first = try Proposals.propose(id: "p", change: .agreement(text: "Pizza"), by: "alex", memberIDs: members,
                                          voters: ["alex"], existing: [], at: wednesday, calendar: newYork)[0]
        XCTAssertEqual(first.outcome, .agreed, "one voter: agreed on proposing")
        let settings = Proposals.resolve(baselineAgreement: "", baselineSeason: nil, proposals: [first], at: wednesday)
        XCTAssertTrue(Bet.hasAgreement(settings))
        XCTAssertNotNil(try Bet.sign(by: "sam", memberIDs: members, existing: [], settings: settings,
                                     at: wednesday, calendar: newYork))
    }

    func testVotersAreTheSignersWhenThereIsABet() {
        let sigs = [signature("sam", at: at(2026, 11, 1)), signature("riley", at: wednesday), signature("gone", at: at(2026, 11, 2))]
        // Pending signers (Riley) count: changes also apply from next Monday. People who left don't.
        XCTAssertEqual(Bet.voters(for: .agreement, proposerID: "alex", memberIDs: members, signatures: sigs), ["sam", "riley"])
        XCTAssertEqual(Bet.voters(for: .season, proposerID: "alex", memberIDs: members, signatures: sigs), ["sam", "riley"])
        // No bet: a season needs everyone; an Agreement only its proposer.
        XCTAssertEqual(Bet.voters(for: .season, proposerID: "alex", memberIDs: members, signatures: []), members)
        XCTAssertEqual(Bet.voters(for: .agreement, proposerID: "alex", memberIDs: members, signatures: []), ["alex"])
    }

    func testOnlyVotersAcceptOrDecline() throws {
        let voters = ["sam", "riley"]
        var p = try Proposals.propose(id: "p", change: .agreement(text: "Dinner"), by: "sam", memberIDs: members,
                                      voters: voters, existing: [], at: wednesday, calendar: newYork)[0]
        XCTAssertTrue(p.isOpen)
        XCTAssertThrowsError(try Proposals.accept(p, by: "alex", memberIDs: members, voters: voters,
                                                  at: wednesday, calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .notInTheBet)
        }
        XCTAssertThrowsError(try Proposals.decline(p, by: "casey", memberIDs: members, voters: voters, at: wednesday)) {
            XCTAssertEqual($0 as? SocialError, .notInTheBet)
        }
        p = try Proposals.accept(p, by: "riley", memberIDs: members, voters: voters, at: wednesday, calendar: newYork)
        XCTAssertEqual(p.outcome, .agreed, "everyone in the bet agreed; Alex and Casey aren't in it")
        XCTAssertEqual(p.effectiveFrom, nextMonday)
    }

    func testAProposerOutsideTheBetCanWithdraw() throws {
        let p = try Proposals.propose(id: "p", change: .agreement(text: "Dinner"), by: "alex", memberIDs: members,
                                      voters: ["sam"], existing: [], at: wednesday, calendar: newYork)[0]
        XCTAssertTrue(p.isOpen, "the proposer's own acceptance doesn't count outside the bet")
        XCTAssertEqual(try Proposals.decline(p, by: "alex", memberIDs: members, voters: ["sam"], at: wednesday).outcome,
                       .declined)
    }

    func testCodable() throws {
        let s = signature("sam", at: wednesday)
        XCTAssertEqual(try JSONDecoder().decode(AgreementSignature.self, from: JSONEncoder().encode(s)), s)
    }
}

final class MotivationTests: XCTestCase {
    private func line(_ attended: Int, of counted: Int) -> ScoreLine {
        ScoreLine(memberID: "x", attendedCount: attended, countedCount: counted)
    }

    func testClassesBehind() {
        // 3/5 vs 4/5 (80 %): (3+k)/(5+k) ≥ 0.8 → k = 5.
        XCTAssertEqual(Motivation.classesBehind(line(3, of: 5), line(4, of: 5)), 5)
        // 2/4 vs 3/5 (60 %): (2+k)/(4+k) ≥ 0.6 → k = 1 (3/5).
        XCTAssertEqual(Motivation.classesBehind(line(2, of: 4), line(3, of: 5)), 1)
        // Level on % (hours decided the order).
        XCTAssertEqual(Motivation.classesBehind(line(2, of: 4), line(1, of: 2)), 0)
        // Above has a perfect week and I've missed one: no number of classes is enough.
        XCTAssertNil(Motivation.classesBehind(line(3, of: 4), line(2, of: 2)))
        // Nothing counted yet: one class does it.
        XCTAssertEqual(Motivation.classesBehind(line(0, of: 0), line(2, of: 2)), 1)
        XCTAssertEqual(Motivation.classesBehind(line(0, of: 0), line(0, of: 0)), 0)
        // 0/3 vs 1/3: (k)/(3+k) ≥ 1/3 → k = 2 (2/5 = 40 %).
        XCTAssertEqual(Motivation.classesBehind(line(0, of: 3), line(1, of: 3)), 2)
    }

    func testGapToThePersonDirectlyAbove() {
        let lines = [
            ScoreLine(memberID: "jo", attendedCount: 4, countedCount: 4, minutesPresent: 200),
            ScoreLine(memberID: "sam", attendedCount: 3, countedCount: 4, minutesPresent: 150),
            ScoreLine(memberID: "me", attendedCount: 2, countedCount: 4, minutesPresent: 100),
        ]
        let board = Scoring.rank(lines)
        XCTAssertEqual(Motivation.entryAbove("me", in: board)?.memberID, "sam")
        // (2+k)/(4+k) ≥ 3/4 → k = 4.
        XCTAssertEqual(Motivation.classesBehindAbove("me", in: board), 4)
        XCTAssertNil(Motivation.classesBehindAbove("jo", in: board), "nobody above")
        XCTAssertNil(Motivation.classesBehindAbove("sam", in: board), "Jo is perfect: out of reach on %")
    }
}
