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

    // MARK: - Agreed means agreed

    /// Thursday 14 January 2027: after `Proposals.checkedSince`.
    private let thursday = at(2027, 1, 14, 12)

    private func member(_ id: String, joined: Date? = at(2026, 12, 1)) -> Member { Member(id: id, displayName: id, joinedAt: joined) }
    private func signature(_ id: String, _ t: Date = at(2026, 12, 2)) -> AgreementSignature {
        AgreementSignature(memberID: id, signedAt: t, effectiveFrom: Proposals.effectiveDate(agreedAt: t, calendar: newYork))
    }
    private func agreed(_ accepted: [String], season: Bool = false, at t: Date? = nil, from: Date? = nil) -> SettingProposal {
        let closed = t ?? thursday
        return SettingProposal(id: "p", proposerID: accepted.first ?? "alex", createdAt: closed.adding(hours: -2),
                               change: season ? .season(nil) : .agreement(text: "New bet"), acceptedBy: accepted, outcome: .agreed,
                               closedAt: closed, effectiveFrom: from ?? Proposals.effectiveDate(agreedAt: closed, calendar: newYork))
    }
    private func holds(_ p: SettingProposal, _ members: [Member], signed: [AgreementSignature]) -> Bool {
        let out = Proposals.confirmed([p], members: members, signatures: signed)[0]
        let after = Proposals.resolve(baselineAgreement: "Old bet", baselineSeason: nil, proposals: [out], at: at(2027, 3, 1))
        XCTAssertEqual(out.outcome == .agreed, after.agreement.proposalID == "p" || after.seasonProposalID == "p")
        if out.outcome == .agreed { XCTAssertEqual(out, p, "nothing else about it changes") }
        XCTAssertTrue(after.open.isEmpty)
        return out.outcome == .agreed
    }

    func testAgreedCountsOnlyWithEveryAcceptanceItNeeded() {
        let crew = ["alex", "sam", "riley"].map { member($0) }
        let bet = ["alex", "sam"].map { signature($0) }
        for season in [false, true] {
            XCTAssertTrue(holds(agreed(["alex", "sam"], season: season), crew, signed: bet), "riley isn't in the bet")
            XCTAssertFalse(holds(agreed(["alex"], season: season), crew, signed: bet), "sam never accepted")
            XCTAssertFalse(holds(agreed(["riley"], season: season), crew, signed: bet))
            XCTAssertFalse(holds(agreed([], season: season), crew, signed: bet))
            XCTAssertFalse(holds(agreed(["alex", "sam"], season: season, from: thursday.adding(hours: -100)), crew, signed: bet),
                           "never from before it was agreed")
        }
        // Nobody in the bet yet: the first Agreement is its proposer's, a season everyone's.
        XCTAssertTrue(holds(agreed(["alex"]), crew, signed: []))
        XCTAssertTrue(holds(agreed(["alex"]), crew, signed: [signature("alex", thursday)]), "signed in the same step")
        XCTAssertFalse(holds(agreed(["alex", "sam"], season: true), crew, signed: []))
        XCTAssertTrue(holds(agreed(["alex", "sam", "riley"], season: true), crew, signed: []))
    }

    func testAnAgreedBetSurvivesEveryChangeInTheCrew() {
        let crew = ["alex", "sam", "riley"].map { member($0) }
        let bet = ["alex", "sam", "riley"].map { signature($0) }
        let all = agreed(["alex", "sam", "riley"]), season = agreed(["alex", "sam", "riley"], season: true)
        for p in [all, season] {
            XCTAssertTrue(holds(p, Array(crew.prefix(2)), signed: bet), "riley left")
            XCTAssertTrue(holds(p, Array(crew.prefix(1)), signed: bet), "only alex is left")
            XCTAssertTrue(holds(p, crew, signed: [signature("sam")]), "the others sit out since")
            XCTAssertTrue(holds(p, crew, signed: []), "everyone sits out since")
            XCTAssertTrue(holds(p, crew + [member("kim", joined: thursday.adding(hours: 1))],
                                signed: bet + [signature("kim", thursday.adding(hours: 2))]), "kim came later")
            XCTAssertTrue(holds(p, [crew[0], crew[1], member("riley", joined: thursday.adding(hours: 48))],
                                signed: [bet[0], bet[1], signature("riley", thursday.adding(hours: 49))]), "riley left and came back")
            XCTAssertTrue(holds(p, crew + [member("kim", joined: thursday.adding(hours: -3))],
                                signed: bet + [signature("kim", thursday.adding(hours: -2))]), "the last phone couldn't know kim yet")
            XCTAssertTrue(holds(p, crew + [member("kim", joined: nil)], signed: bet + [signature("kim")]), "still joining")
        }
        XCTAssertTrue(holds(season, [crew[0], member("kim")], signed: []), "who accepted is gone: it stays")
        // The only one in the bet changed it, then someone else signed.
        XCTAssertTrue(holds(agreed(["alex"]), crew, signed: [signature("alex"), signature("sam", thursday.adding(hours: 24))]))
    }

    func testASeasonAgreedRightAfterSigningHolds() {
        let crew = ["alex", "sam", "riley"].map { member($0) }
        // Alex signs the first bet and proposes the season five minutes later: only Alex is asked.
        let alex = signature("alex", thursday.addingTimeInterval(-300))
        XCTAssertTrue(holds(agreed(["alex"], season: true), crew, signed: [alex]))
        XCTAssertTrue(holds(agreed(["alex"], season: true), crew, signed: [alex, signature("sam", thursday.adding(hours: 48))]),
                      "sam signed later")
        // Alex and Sam sign and accept the same evening. Riley hasn't signed.
        let both = [signature("alex", thursday.adding(hours: -3)), signature("sam", thursday.adding(hours: -1))]
        XCTAssertTrue(holds(agreed(["alex", "sam"], season: true), crew, signed: both))
        XCTAssertTrue(holds(agreed(["alex", "sam"], season: true), crew, signed: both + [signature("riley", thursday.adding(hours: 72))]))
        XCTAssertTrue(holds(agreed(["alex"], season: true), crew, signed: [signature("alex", thursday.adding(hours: 1))]),
                      "the clock of the phone that closed it is behind")

        // Nobody who accepted it had signed, or others were in the bet for longer.
        XCTAssertFalse(holds(agreed(["riley"], season: true), crew, signed: both))
        XCTAssertFalse(holds(agreed(["alex"], season: true), crew, signed: [alex, signature("sam", thursday.adding(hours: -25))]))
        XCTAssertFalse(holds(agreed(["alex"], season: true), crew,
                             signed: ["alex", "sam"].map { signature($0, thursday.adding(hours: 72)) }), "both signed long after")
    }

    /// Everything the app closes as agreed holds, whenever people joined and signed, and whether or not the phone
    /// that closed it had heard of the last day.
    func testWhatTheAppAgreesAlwaysHolds() throws {
        let joins: [Double] = [-72, -1]
        let signs: [Double?] = [nil, -72, -3, -0.1]
        let ids = ["alex", "sam", "riley"]
        let settled = thursday.addingTimeInterval(-Proposals.noticeTime)
        var checked = 0
        for size in 1...ids.count {
            let people = Array(ids.prefix(size))
            let options = joins.count * signs.count
            var combinations = 1
            for _ in people { combinations *= options }
            for combination in 0..<combinations {
                var crew: [Member] = [], bet: [AgreementSignature] = []
                var rest = combination
                for id in people {
                    let option = rest % options
                    rest /= options
                    crew.append(member(id, joined: thursday.adding(hours: joins[option % joins.count])))
                    if let signed = signs[option / joins.count] { bet.append(signature(id, thursday.adding(hours: signed))) }
                }
                for proposer in people {
                    for change in [SettingProposal.Change.agreement(text: "New bet"), .season(nil)] {
                        for knowsLastDay in [true, false] {
                            // What the closing phone knows: its own things always.
                            let known = crew.filter { knowsLastDay || $0.id == proposer || $0.joinedAt! < settled }.map(\.id)
                            let signed = bet.filter { knowsLastDay || $0.memberID == proposer || $0.signedAt < settled }
                            let voters = Bet.voters(for: change.subject, proposerID: proposer, memberIDs: known, signatures: signed)
                            var p = try Proposals.propose(id: "p", change: change, by: proposer, memberIDs: known, voters: voters,
                                                          existing: [], at: thursday, calendar: newYork)[0]
                            for voter in voters where p.isOpen {
                                p = try Proposals.accept(p, by: voter, memberIDs: known, voters: voters, at: thursday, calendar: newYork)
                            }
                            XCTAssertEqual(p.outcome, .agreed)
                            // The first Agreement is signed in the same step.
                            var after = bet
                            if change.subject == .agreement, signed.isEmpty { after.append(signature(proposer, thursday)) }
                            XCTAssertEqual(Proposals.confirmed([p], members: crew, signatures: after), [p],
                                           "\(change.subject) by \(proposer), \(crew.map(\.joinedAt)), \(after.map(\.signedAt))")
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, (8 + 64 * 2 + 512 * 3) * 4)
    }

    func testBetsFromBeforeTheCheckStayAsTheyAre() {
        let crew = ["alex", "sam"].map { member($0) }, bet = ["alex", "sam"].map { signature($0) }
        XCTAssertEqual(Proposals.checkedSince, at(2026, 12, 31, 19))
        XCTAssertTrue(holds(agreed(["alex"], at: wednesday), crew, signed: bet))
        XCTAssertTrue(holds(agreed(["alex"], at: Proposals.checkedSince.adding(hours: -1)), crew, signed: bet))
        XCTAssertFalse(holds(agreed(["alex"], at: Proposals.checkedSince), crew, signed: bet))
        // Everything that isn't agreed is left alone.
        var open = agreed(["alex"])
        open.outcome = .open
        open.closedAt = nil
        open.effectiveFrom = nil
        var declined = open
        declined.outcome = .declined
        XCTAssertEqual(Proposals.confirmed([open, declined], members: crew, signatures: bet), [open, declined])
    }
}
