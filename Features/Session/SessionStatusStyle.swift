import SwiftUI
import ClassDomain

/// How each status looks and how it is explained, in plain language.
extension SessionStatus {
    var title: String {
        switch self {
        case .verified: return "Verified"
        case .estimated: return "Estimated"
        case .lateCheckIn: return "Late check-in"
        case .unverified: return "Unverified"
        case .missed: return "Missed"
        }
    }

    var symbol: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .estimated: return "clock.badge.questionmark"
        case .lateCheckIn: return "hand.tap.fill"
        case .unverified: return "questionmark.circle.fill"
        case .missed: return "xmark.circle.fill"
        }
    }

    /// Went = accent family, unsure = accent line, missed = grey (never red).
    var color: Color {
        switch self {
        case .verified, .estimated, .lateCheckIn: return Theme.accentLine
        case .unverified: return Theme.accentLine
        case .missed: return Theme.onMissed
        }
    }
}

/// What a session's status capsule says, from "How a class counts" (docs/PRODUCT.md). Pure, so
/// `SessionPresentationTests` covers it. Never colour alone: every case has its own symbol and word.
enum SessionCapsule: Equatable {
    /// Location **and** an in-class photo.
    case verifiedSeal
    /// Location alone, a photo alone, or a resolving note.
    case attended(photo: Bool)
    /// "I'm here" tapped on the reminder, and the tracker then saw enough of the class.
    case lateCheckIn
    /// Unverified, unresolved, still inside its 24 h.
    case needsProof
    case missed
    case cancelled

    static func of(_ s: SessionSummary, at now: Date) -> SessionCapsule {
        if s.isCancelled { return .cancelled }
        // Test classes don't score, but their capsule reads as if they did.
        var scored = s
        scored.isTest = false
        switch scored.scoringState(at: now) {
        case .cancelled: return .cancelled
        case .pending: return .needsProof
        case .test, .counted(attended: false): return .missed
        case .counted(attended: true):
            if scored.hasVerifiedSeal { return .verifiedSeal }
            if s.status == .lateCheckIn && s.locationAttended && !s.hasClassPhoto { return .lateCheckIn }
            return .attended(photo: s.hasClassPhoto)
        }
    }

    var title: String {
        switch self {
        case .verifiedSeal: return "Verified"
        case .attended: return "Attended"
        case .lateCheckIn: return "Late check-in"
        case .needsProof: return "Needs proof"
        case .missed: return "Missed"
        case .cancelled: return "Cancelled"
        }
    }

    var symbol: String {
        switch self {
        case .verifiedSeal: return "checkmark.seal.fill"
        case .attended(let photo): return photo ? "camera.fill" : "checkmark.circle.fill"
        case .lateCheckIn: return "hand.tap.fill"
        case .needsProof: return "questionmark.circle.fill"
        case .missed: return "xmark.circle.fill"
        case .cancelled: return "calendar.badge.minus"
        }
    }

    /// Chip colours from the design's calendar squares: went (seal, attended, late check-in) is
    /// apricot with brick, needs proof is an apricot outline, missed is grey, cancelled is faint.
    var fill: Color {
        switch self {
        case .verifiedSeal, .attended, .lateCheckIn: return Theme.accent
        case .needsProof: return .clear
        case .missed: return Theme.missed
        case .cancelled: return Theme.raised
        }
    }

    var foreground: Color {
        switch self {
        case .verifiedSeal, .attended, .lateCheckIn: return Theme.onAccent
        case .needsProof: return Theme.accentLine
        case .missed: return Theme.onMissed
        case .cancelled: return Theme.inkMute
        }
    }

    /// Only "needs proof" is drawn as an outline.
    var outline: Color {
        self == .needsProof ? Theme.accentLine : .clear
    }
}

struct StatusChip: View {
    var capsule: SessionCapsule

    init(session: SessionSummary, at now: Date) { capsule = .of(session, at: now) }

    var body: some View {
        Label(capsule.title, systemImage: capsule.symbol)
            .font(.figtree(.caption, .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(capsule.fill, in: Capsule())
            .overlay(Capsule().strokeBorder(capsule.outline, lineWidth: 1.5))
            .foregroundStyle(capsule.foreground)
    }
}

enum SessionExplanation {
    /// An honest explanation of what the app knows about this session at `now`. Location never
    /// leaves the phone: friends only ever see the capsule.
    static func text(for s: SessionSummary, at now: Date) -> String {
        if s.isCancelled {
            return "This class was cancelled. It doesn't count for or against anyone."
        }
        let hours = "Hours only count time location actually measured."
        if s.hasVerifiedSeal {
            return "Location saw you there and you took an in-class photo, so your Crew sees it with the Verified ✓ seal."
        }
        if s.hasClassPhoto {
            return "You took an in-class photo, so this class counts as attended even though location didn't confirm it. Your Crew sees the photo with \"Attended\". Add location next time for the Verified ✓ seal. \(hours)"
        }
        let deadline = s.unverifiedDeadline.formatted(date: .abbreviated, time: .shortened)
        switch s.status {
        case .verified:
            return s.meetsHalfRule
                ? "Location saw you arrive and leave, so this counts as attended. Snap an in-class photo next time for the Verified ✓ seal."
                : "Location saw you for less than half the class, so it doesn't count. An in-class photo would have counted it."
        case .estimated:
            return s.meetsHalfRule
                ? "Location saw you arrive but never saw you leave (iOS stopped waking the app). Your time is counted up to the scheduled end and no further. It counts as attended."
                : "Location saw you arrive but not for long enough to count, and never saw you leave."
        case .lateCheckIn:
            return s.meetsHalfRule
                ? "The app wasn't running at class time, so you got the reminder and tapped \"I'm here\". Location then saw you for enough of the class, so it counts as a late check-in."
                : "You tapped \"I'm here\" on the reminder, but location saw you for less than half the class afterwards, so it doesn't count."
        case .unverified:
            if s.isResolved {
                return "The app wasn't watching during this class, and you resolved it yourself\(s.resolutionNote.map { ": \"\($0)\"" } ?? ""). It counts as attended. \(hours)"
            }
            if now >= s.unverifiedDeadline {
                return "The app wasn't watching during this class and nobody resolved it within 24 hours, so it now counts as Missed."
            }
            return "The app knows it wasn't watching during this class (phone off, app swiped away, or iOS didn't wake it). It needs proof: add a note within 24 hours of the end of class (before \(deadline)) and it counts as attended; otherwise it becomes Missed. It is never marked missed silently."
        case .missed:
            return "Location was watching and didn't see you there for half the class, and there's no in-class photo. Nothing is posted to your Crew: only the board counts it."
        }
    }
}
