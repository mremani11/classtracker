import Foundation

/// The group's free-text Agreement (the stakes) as in force at some moment.
public struct Agreement: Codable, Sendable, Hashable {
    public var text: String
    /// When this text took effect (a Monday 00:00), or nil for the group's baseline text.
    public var effectiveFrom: Date?
    /// The agreed proposal that set it, or nil for the baseline.
    public var proposalID: String?

    public init(text: String, effectiveFrom: Date? = nil, proposalID: String? = nil) {
        self.text = text
        self.effectiveFrom = effectiveFrom
        self.proposalID = proposalID
    }
}

/// A proposed change to a group setting: the Agreement or the season. Both follow the same
/// rules (see `Proposals`). `AgreementProposal` is the same type.
public struct SettingProposal: Codable, Sendable, Hashable, Identifiable {
    public enum Change: Codable, Sendable, Hashable {
        /// New Agreement text (validated, trimmed).
        case agreement(text: String)
        /// New group season, or nil to have no season.
        case season(Season?)

        public var subject: Subject {
            switch self {
            case .agreement: return .agreement
            case .season: return .season
            }
        }
    }

    public enum Subject: String, Codable, Sendable, Hashable, CaseIterable {
        case agreement, season
    }

    public enum Outcome: String, Codable, Sendable, Hashable {
        /// Waiting for every voter to accept.
        case open
        /// Every voter accepted (everyone in the bet, or every member). Takes effect at `effectiveFrom`.
        case agreed
        /// A member declined it.
        case declined
        /// A newer proposal on the same subject replaced it while it was open.
        case superseded
    }

    public var id: String
    public var proposerID: String
    public var createdAt: Date
    public var change: Change
    /// Members who accepted, in order. The proposer accepts by proposing.
    public var acceptedBy: [String]
    public var outcome: Outcome
    /// Who declined (when `outcome == .declined`).
    public var declinedBy: String?
    /// When it was agreed, declined or superseded.
    public var closedAt: Date?
    /// When an agreed proposal takes effect: the Monday 00:00 that starts the week after the
    /// one in which it was agreed. Fixed at the moment of agreement, on the phone of the last
    /// member to accept, so every phone agrees on it.
    public var effectiveFrom: Date?

    public init(id: String, proposerID: String, createdAt: Date, change: Change, acceptedBy: [String],
                outcome: Outcome = .open, declinedBy: String? = nil, closedAt: Date? = nil,
                effectiveFrom: Date? = nil) {
        self.id = id
        self.proposerID = proposerID
        self.createdAt = createdAt
        self.change = change
        self.acceptedBy = acceptedBy
        self.outcome = outcome
        self.declinedBy = declinedBy
        self.closedAt = closedAt
        self.effectiveFrom = effectiveFrom
    }

    public var subject: Subject { change.subject }
    public var isOpen: Bool { outcome == .open }
    /// When it became agreed.
    public var agreedAt: Date? { outcome == .agreed ? closedAt : nil }

    /// Voters (or current members) who have not accepted yet.
    public func waitingOn(memberIDs: [String]) -> [String] {
        memberIDs.filter { !acceptedBy.contains($0) }
    }
}

public typealias AgreementProposal = SettingProposal

/// Group settings in force at a moment, plus what is coming.
public struct GroupSettings: Sendable, Hashable {
    public var agreement: Agreement
    /// The group season in force (nil = none).
    public var season: Season?
    /// The agreed proposal that set `season`, or nil for the baseline.
    public var seasonProposalID: String?
    /// Agreed proposals not in effect yet (effective next Monday), oldest effect first.
    public var upcoming: [SettingProposal]
    /// Proposals still collecting acceptances, oldest first.
    public var open: [SettingProposal]

    public init(agreement: Agreement, season: Season?, seasonProposalID: String? = nil,
                upcoming: [SettingProposal] = [], open: [SettingProposal] = []) {
        self.agreement = agreement
        self.season = season
        self.seasonProposalID = seasonProposalID
        self.upcoming = upcoming
        self.open = open
    }
}

/// Agreement and season proposals.
///
/// Rules, precisely:
/// 1. Any member proposes. The proposer counts as having accepted.
/// 2. A proposal is **agreed** at the moment the last of its **voters** accepts. Voters are the
///    current members whose say it needs (`voters`, default every member; the Crew passes
///    `Bet.voters`: everyone in the bet when there is a bet). Acceptances from people who left
///    are ignored; a voter who arrived while it was open (joined, or signed the Agreement) must
///    accept too. A single voter agrees on proposing.
/// 3. Any voter can **decline** an open proposal (the proposer can always withdraw it); it then
///    can never apply. Members who aren't voters can neither accept nor decline.
/// 4. **Week lock.** The settings in force during a Mon–Sun week (local time) are fixed when
///    the week starts at Monday 00:00. A proposal agreed at instant `t` therefore takes effect
///    at the start of the *next* week: `effectiveFrom = Scoring.weekInterval(containing: t).end`.
///    This holds whatever day `t` falls on, including Monday 00:00 exactly (the week has
///    started) and Sunday 23:59 (effective one minute later). Nothing ever changes mid-week.
/// 5. Proposing on a subject supersedes the open proposals on that subject (one open proposal
///    per subject). Agreed proposals waiting for Monday are not superseded; if two take effect
///    on the same Monday, the later-agreed one wins.
/// 6. A phone takes a proposal from the server as agreed only when the acceptances it needed are on it
///    (`confirmed`). One agreed before `checkedSince` stays as it is.
public enum Proposals {
    public static let maxAgreementCharacters = 500

    /// Friday 1 January 2027, 00:00 UTC.
    public static let checkedSince = Date(timeIntervalSince1970: 1_798_761_600)
    /// Phones hear of a new member or signature a little late, and their clocks differ: only who was there this
    /// long before had to accept.
    static let noticeTime: TimeInterval = 24 * 3600

    /// Trimmed agreement text, or `SocialError.invalidAgreement`.
    public static func validateAgreement(_ text: String) throws -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { throw SocialError.invalidAgreement(.empty) }
        if t.count > maxAgreementCharacters {
            throw SocialError.invalidAgreement(.tooLong(characters: t.count, limit: maxAgreementCharacters))
        }
        return t
    }

    /// Rule 4: the Monday 00:00 that starts the week after the one containing `agreedAt`.
    public static func effectiveDate(agreedAt: Date, calendar: Calendar) -> Date {
        Scoring.weekInterval(containing: agreedAt, calendar: calendar).end
    }

    /// A new proposal plus the open ones on the same subject it supersedes (closed now).
    /// Returns every proposal that changed, the new one first.
    /// - Parameter voters: whose acceptance it needs (nil = every member; see `Bet.voters`).
    public static func propose(id: String, change: SettingProposal.Change, by memberID: String,
                               memberIDs: [String], voters: [String]? = nil, existing: [SettingProposal],
                               at now: Date, calendar: Calendar) throws -> [SettingProposal] {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        let validChange: SettingProposal.Change
        switch change {
        case .agreement(let text): validChange = .agreement(text: try validateAgreement(text))
        case .season(let season):
            if let s = season, !s.isValid { throw SocialError.invalidSeason }
            validChange = change
        }
        var proposal = SettingProposal(id: id, proposerID: memberID, createdAt: now, change: validChange,
                                       acceptedBy: [memberID])
        closeIfAgreed(&proposal, voters: resolvedVoters(voters, memberIDs: memberIDs), at: now, calendar: calendar)
        let superseded = existing.filter { $0.isOpen && $0.subject == validChange.subject && $0.id != id }.map { old in
            var p = old
            p.outcome = .superseded
            p.closedAt = now
            return p
        }
        return [proposal] + superseded
    }

    /// Records `memberID`'s acceptance; agrees the proposal when everyone has accepted.
    /// Accepting twice is a no-op.
    public static func accept(_ proposal: SettingProposal, by memberID: String, memberIDs: [String],
                              voters: [String]? = nil, at now: Date, calendar: Calendar) throws -> SettingProposal {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        guard proposal.isOpen else { throw SocialError.proposalClosed(proposal.id) }
        let required = resolvedVoters(voters, memberIDs: memberIDs)
        guard required.contains(memberID) else { throw SocialError.notInTheBet }
        var p = proposal
        if !p.acceptedBy.contains(memberID) { p.acceptedBy.append(memberID) }
        closeIfAgreed(&p, voters: required, at: now, calendar: calendar)
        return p
    }

    /// Any member, the proposer included (that withdraws it), can decline an open proposal.
    public static func decline(_ proposal: SettingProposal, by memberID: String, memberIDs: [String],
                               voters: [String]? = nil, at now: Date) throws -> SettingProposal {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        guard proposal.isOpen else { throw SocialError.proposalClosed(proposal.id) }
        guard proposal.proposerID == memberID || resolvedVoters(voters, memberIDs: memberIDs).contains(memberID) else {
            throw SocialError.notInTheBet
        }
        var p = proposal
        p.outcome = .declined
        p.declinedBy = memberID
        p.closedAt = now
        return p
    }

    /// The voters who are current members (nil = every member).
    static func resolvedVoters(_ voters: [String]?, memberIDs: [String]) -> [String] {
        (voters ?? memberIDs).filter(memberIDs.contains)
    }

    /// True when every voter accepted (and there is at least one).
    public static func isAgreed(_ p: SettingProposal, voters: [String]) -> Bool {
        !voters.isEmpty && voters.allSatisfy(p.acceptedBy.contains)
    }

    static func closeIfAgreed(_ p: inout SettingProposal, voters: [String], at now: Date, calendar: Calendar) {
        guard p.isOpen, isAgreed(p, voters: voters) else { return }
        p.outcome = .agreed
        p.closedAt = now
        p.effectiveFrom = effectiveDate(agreedAt: now, calendar: calendar)
    }

    /// The settings in force at `now`: the baseline, overridden by each agreed proposal whose
    /// `effectiveFrom` is not after `now`, applied in order of (effectiveFrom, agreedAt, id).
    public static func resolve(baselineAgreement: String, baselineSeason: Season?,
                               proposals: [SettingProposal], at now: Date) -> GroupSettings {
        let agreed = proposals
            .filter { $0.outcome == .agreed && $0.effectiveFrom != nil }
            .sorted { a, b in
                (a.effectiveFrom!, a.closedAt ?? .distantPast, a.id) < (b.effectiveFrom!, b.closedAt ?? .distantPast, b.id)
            }
        var settings = GroupSettings(agreement: Agreement(text: baselineAgreement), season: baselineSeason)
        for p in agreed {
            guard let from = p.effectiveFrom else { continue }
            if from > now {
                settings.upcoming.append(p)
                continue
            }
            switch p.change {
            case .agreement(let text):
                settings.agreement = Agreement(text: text, effectiveFrom: from, proposalID: p.id)
            case .season(let season):
                settings.season = season
                settings.seasonProposalID = p.id
            }
        }
        settings.open = proposals.filter(\.isOpen).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        return settings
    }

    /// Rule 6: the proposals, with the agreed ones that miss an acceptance closed without effect.
    ///
    /// Who had to accept is worked out from who is in the Crew now, so whoever left or sat out since is never waited
    /// for, and neither is whoever joined or signed later:
    /// - with people in the bet well before (`noticeTime`): each of them who still is;
    /// - with nobody that long: for the Agreement the proposer. For a season someone who signed around then, because
    ///   the phone that closed it may have known of no other signature (`Bet.voters`); or else every member of then
    ///   who is still here. When one of those who accepted a season isn't here any more, that can't be told, and the
    ///   season stays. It also stays when everyone in the bet today accepted it: two last acceptances at once are
    ///   settled by who is in the bet now, also when they signed long after.
    /// - Parameters:
    ///   - members: the current members. One whose `joinedAt` isn't known is never waited for.
    ///   - signatures: everyone's. Only pass them once they are loaded.
    public static func confirmed(_ proposals: [SettingProposal], members: [Member], signatures: [AgreementSignature],
                                 since: Date = checkedSince) -> [SettingProposal] {
        proposals.map { p in
            guard p.outcome == .agreed, let closed = p.closedAt ?? p.effectiveFrom, closed >= since,
                  !hasItsAcceptances(p, closedAt: closed, members: members, signatures: signatures) else { return p }
            var out = p
            out.outcome = .superseded
            out.effectiveFrom = nil
            return out
        }
    }

    private static func hasItsAcceptances(_ p: SettingProposal, closedAt: Date, members: [Member],
                                          signatures: [AgreementSignature]) -> Bool {
        // It always starts on a later Monday (rule 4).
        guard let from = p.effectiveFrom, from > closedAt else { return false }
        let settled = closedAt.addingTimeInterval(-noticeTime)
        let present = Set(members.filter { $0.joinedAt.map { $0 < settled } ?? false }.map(\.id))
        let inTheBet = Set(signatures.filter { $0.signedAt < settled }.map(\.memberID)).intersection(present)
        let accepted = Set(p.acceptedBy)
        if !inTheBet.isEmpty { return inTheBet.isSubset(of: accepted) }
        switch p.subject {
        case .agreement: return accepted.contains(p.proposerID)
        case .season:
            guard !accepted.isEmpty else { return false }
            if !accepted.isSubset(of: present) || present.isSubset(of: accepted) { return true }
            let around = closedAt.addingTimeInterval(noticeTime)
            if signatures.contains(where: { $0.signedAt < around && accepted.contains($0.memberID) }) { return true }
            let signers = Bet.signers(signatures, memberIDs: members.map(\.id))
            return !signers.isEmpty && signers.allSatisfy(accepted.contains)
        }
    }
}
