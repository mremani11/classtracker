import Foundation

/// A member's signature on the Crew's Agreement: they are "in the bet".
///
/// One per member, permanent: a signature carries over when the Agreement text changes (the
/// change needed every signer's acceptance anyway). Signing never applies mid-week:
/// `effectiveFrom` is the Monday 00:00 after `signedAt`, like an agreed proposal (week lock).
public struct AgreementSignature: Codable, Sendable, Hashable, Identifiable {
    public var memberID: String
    public var signedAt: Date
    /// When the signer is in the bet: the Monday 00:00 that starts the week after `signedAt`.
    /// Fixed on the signer's phone, so every phone agrees on it.
    public var effectiveFrom: Date
    /// The finger signature drawn when signing (stage 8). Nil on date-only signatures (older
    /// builds, or signed without drawing).
    public var strokes: SignatureStrokes?

    public init(memberID: String, signedAt: Date, effectiveFrom: Date, strokes: SignatureStrokes? = nil) {
        self.memberID = memberID
        self.signedAt = signedAt
        self.effectiveFrom = effectiveFrom
        self.strokes = strokes
    }

    public var id: String { memberID }

    enum CodingKeys: String, CodingKey {
        case memberID, signedAt, effectiveFrom, strokes
    }

    /// Tolerant: old date-only signatures and unreadable strokes load with `strokes` nil.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        memberID = try c.decode(String.self, forKey: .memberID)
        signedAt = try c.decode(Date.self, forKey: .signedAt)
        effectiveFrom = try c.decode(Date.self, forKey: .effectiveFrom)
        strokes = (try? c.decodeIfPresent(SignatureStrokes.self, forKey: .strokes)) ?? nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(memberID, forKey: .memberID)
        try c.encode(signedAt, forKey: .signedAt)
        try c.encode(effectiveFrom, forKey: .effectiveFrom)
        try c.encodeIfPresent(strokes, forKey: .strokes)
    }
}

/// The optional bet: who signed the Agreement, who is in the bet, and whose acceptance a proposal
/// needs.
///
/// Rules, precisely:
/// 1. A Crew may have **no Agreement** (empty text, nothing agreed). It then plays for fun: no
///    stake, nobody in the bet.
/// 2. Any member can **sign** once an Agreement exists (in force, or agreed and waiting for
///    Monday). Signing twice is a no-op (with a drawing it's refused).
///    There is no unsigning yet.
/// 3. **Mid-week signing:** a signer is in the bet from the next Monday 00:00
///    (`Proposals.effectiveDate`), never mid-week, so nobody joins a week they already know
///    they're winning.
/// 4. **Signers** = current members with a signature (pending or effective). **In the bet** at
///    `t` = signers whose `effectiveFrom` ≤ `t`, while an Agreement is in force at `t`.
/// 5. **Who must accept a proposal (`voters`):** every signer, when there is at least one (for
///    the Agreement *and* the season: the season is part of the stakes). Signers who are in from
///    next Monday count too: a change also applies from next Monday, so they get a say.
///    With no signers: a **season** proposal needs every member (as before), and an
///    **Agreement** proposal needs only its proposer, who also signs it. So the first Agreement
///    is posted at once (it applies next Monday) and the others opt in by signing.
public enum Bet {
    /// Current members who signed, in signing order.
    public static func signers(_ signatures: [AgreementSignature], memberIDs: [String]) -> [String] {
        signatures
            .filter { memberIDs.contains($0.memberID) }
            .sorted { ($0.signedAt, $0.memberID) < ($1.signedAt, $1.memberID) }
            .map(\.memberID)
    }

    /// Who is in the bet at `now` (rule 4), in signing order. Empty when no Agreement is in force.
    public static func inTheBet(_ signatures: [AgreementSignature], memberIDs: [String],
                                agreementInForce: Bool, at now: Date) -> [String] {
        guard agreementInForce else { return [] }
        return signers(signatures.filter { $0.effectiveFrom <= now }, memberIDs: memberIDs)
    }

    /// Whose acceptance a proposal on `subject` needs (rule 5), as current member ids.
    public static func voters(for subject: SettingProposal.Subject, proposerID: String,
                              memberIDs: [String], signatures: [AgreementSignature]) -> [String] {
        let signed = signers(signatures, memberIDs: memberIDs)
        if !signed.isEmpty { return signed }
        switch subject {
        case .season: return memberIDs
        case .agreement: return memberIDs.contains(proposerID) ? [proposerID] : memberIDs
        }
    }

    /// True when the Crew has an Agreement to sign at `now`: one in force or one agreed and
    /// waiting for Monday.
    public static func hasAgreement(_ settings: GroupSettings) -> Bool {
        !settings.agreement.text.isEmpty || settings.upcoming.contains { $0.subject == .agreement }
    }

    /// `memberID` signs at `now`, optionally with a drawn signature. Returns the new signature,
    /// or nil when they had signed already; a drawing can't be stored then, so signing again with
    /// one throws `SocialError.alreadySigned` instead of dropping it. Empty strokes are stored as
    /// none; strokes over
    /// `SignatureStrokes.maxEncodedBytes` throw `SocialError.signatureTooLarge` (call
    /// `SignatureStrokes.fitting()` first).
    public static func sign(by memberID: String, memberIDs: [String], existing: [AgreementSignature],
                            settings: GroupSettings, strokes: SignatureStrokes? = nil,
                            at now: Date, calendar: Calendar) throws -> AgreementSignature? {
        guard memberIDs.contains(memberID) else { throw SocialError.notAMember(memberID) }
        guard hasAgreement(settings) else { throw SocialError.noAgreementToSign }
        let drawn = strokes.flatMap { $0.isEmpty ? nil : $0 }
        if let drawn, drawn.encodedSize > SignatureStrokes.maxEncodedBytes { throw SocialError.signatureTooLarge }
        if existing.contains(where: { $0.memberID == memberID }) {
            if drawn != nil { throw SocialError.alreadySigned }
            return nil
        }
        return AgreementSignature(memberID: memberID, signedAt: now,
                                  effectiveFrom: Proposals.effectiveDate(agreedAt: now, calendar: calendar),
                                  strokes: drawn)
    }
}
