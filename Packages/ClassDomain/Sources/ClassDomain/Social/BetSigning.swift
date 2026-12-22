import Foundation

// Signing the bet (stage 8). A signature is permanent, so it must only ever go on the text its signer
// saw. Pure: which text that is, what counts as a signature, and when ink has to be wiped.

extension Bet {
    /// The bet a signature put down now is for. It counts from next Monday, so that's the latest agreed
    /// change when one is waiting for Monday, else the bet in force. Nil: there is none.
    public static func textToSign(_ settings: GroupSettings) -> String? {
        if let coming = comingAgreement(settings) { return coming.text }
        return settings.agreement.text.isEmpty ? nil : settings.agreement.text
    }

    static func comingAgreement(_ settings: GroupSettings) -> (text: String, from: Date?)? {
        for proposal in settings.upcoming.reversed() {
            if case .agreement(let text) = proposal.change { return (text, proposal.effectiveFrom) }
        }
        return nil
    }

    /// The same words, whatever the spaces around them (texts from the first builds weren't trimmed).
    public static func isSameText(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines) == b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What's written on the paper I see.
    public struct Paper: Sendable, Hashable {
        public var text: String
        /// It starts next Monday; until then `otherText`, if any, still runs.
        public var isComing: Bool
        /// The other bet, when one follows the other: what runs until Monday, or what starts then.
        public var otherText: String?
        /// When the one changes into the other (or the first bet starts).
        public var changesOn: Date?

        public init(text: String, isComing: Bool, otherText: String?, changesOn: Date?) {
            self.text = text
            self.isComing = isComing
            self.otherText = otherText
            self.changesOn = changesOn
        }
    }

    /// The paper for me: the bet my signature is for, or would be for. Whoever is already in the running
    /// bet sees that one; everybody else sees the one that counts for them, `textToSign`, also after
    /// signing this week. Nil: there is no bet.
    public static func paper(for signature: AgreementSignature?, settings: GroupSettings, at now: Date) -> Paper? {
        let running = settings.agreement.text
        guard let coming = comingAgreement(settings) else {
            return running.isEmpty ? nil : Paper(text: running, isComing: false, otherText: nil, changesOn: nil)
        }
        let isInRunningBet = !running.isEmpty && (signature.map { $0.effectiveFrom <= now } ?? false)
        return isInRunningBet
            ? Paper(text: running, isComing: false, otherText: coming.text, changesOn: coming.from)
            : Paper(text: coming.text, isComing: true, otherText: running.isEmpty ? nil : running, changesOn: coming.from)
    }
}

extension SignatureStrokes {
    /// The least ink that counts, as a part of the signing box's width.
    static let leastInk = 0.08
    /// The box is this many times as wide as it's high (298 × 88 in the mockup).
    static let boxAspect = 298.0 / 88.0

    /// False for nothing, taps and smudges, however many: an accidental touch must not become a
    /// signature that can't be taken back.
    public static func isSignature(_ strokes: [[Point]]) -> Bool {
        var length = 0.0
        for stroke in strokes {
            for (a, b) in zip(stroke, stroke.dropFirst()) {
                let dx = b.x - a.x, dy = (b.y - a.y) / boxAspect
                length += (dx * dx + dy * dy).squareRoot()
            }
        }
        return length >= leastInk
    }
}

/// The ink in the signing box and the bet it was put on. When another text appears on the paper the ink
/// is gone, so it can never end up under words its signer didn't see.
public struct BetInk: Sendable, Hashable {
    public var strokes: [[SignatureStrokes.Point]] = []
    /// Signed with my name instead of a drawing (VoiceOver).
    public var usesName = false
    /// The text on the paper, and whose Crew's it is.
    public private(set) var text: String?
    private var crewID: String?

    public init() {}

    public var isEmpty: Bool { strokes.isEmpty && !usesName }
    /// Enough to sign with.
    public var isReady: Bool { usesName || SignatureStrokes.isSignature(strokes) }

    public mutating func clear() {
        strokes = []
        usesName = false
    }

    /// The paper now says `text` (nil: no paper). Another text or Crew than before wipes the ink. True
    /// when the bet changed while I was looking at it: tell people, also when there was no ink yet.
    public mutating func put(on text: String?, crewID: String?) -> Bool {
        guard text != self.text || crewID != self.crewID else { return false }
        let changedUnderMe = crewID == self.crewID && self.text != nil && text != nil
        self.text = text
        self.crewID = crewID
        clear()
        return changedUnderMe
    }
}
