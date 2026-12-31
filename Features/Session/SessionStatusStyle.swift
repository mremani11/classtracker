import SwiftUI
import ClassDomain

/// How each status looks and how it is explained, in plain language.
extension SessionStatus {
    var title: String {
        switch self {
        case .verified: return "Verified"
        case .estimated: return "Estimated"
        case .lateCheckIn: return "Late check-in"
        // The code keeps `unverified`; on screen it's "Unsure" ("Were you there?").
        case .unverified: return "Unsure"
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
    /// An in-class photo, with or without location.
    case verifiedSeal
    /// Location alone or a resolving note (a photo always gets the seal).
    case attended(photo: Bool)
    /// "I'm here" tapped on the old backup reminder, and the tracker then saw enough of the class.
    case lateCheckIn
    /// Unsure (`unverified`), unresolved, still inside its 24 h: "Were you there?"
    case needsProof
    case missed
    case cancelled
    /// Marked "Not on this week": it doesn't count, and nothing is asked.
    case off

    static func of(_ s: SessionSummary, at now: Date) -> SessionCapsule {
        if s.notOnThisWeek { return .off }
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
        case .needsProof: return "Unsure"
        case .missed: return "Missed"
        case .cancelled: return "Cancelled"
        case .off: return "Off"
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
        case .off: return "moon.zzz.fill"
        }
    }

    /// Chip colours from the design's calendar squares: went (seal, attended, late check-in) is
    /// apricot with brick, needs proof is an apricot outline, missed is grey, cancelled is faint.
    var fill: Color {
        switch self {
        case .verifiedSeal, .attended, .lateCheckIn: return Theme.accent
        case .needsProof: return .clear
        case .missed: return Theme.missed
        case .cancelled, .off: return Theme.raised
        }
    }

    var foreground: Color {
        switch self {
        case .verifiedSeal, .attended, .lateCheckIn: return Theme.onAccent
        case .needsProof: return Theme.accentLine
        case .missed: return Theme.onMissed
        case .cancelled, .off: return Theme.inkMute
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
    static func text(for s: SessionSummary, at now: Date, answers: ResolutionStore = .shared) -> String {
        if s.notOnThisWeek {
            return "You said this class wasn't on this week. It doesn't count for or against you, and your Crews can see you changed it."
        }
        if s.isCancelled {
            return "This class was cancelled. It doesn't count for or against anyone."
        }
        if s.hasClassPhoto {
            // Cancelled sessions returned above; a test class reads as if it scored.
            return "You took an in-class photo, so this class counts and your Crew sees it with the Verified ✓ seal."
        }
        let deadline = s.unverifiedDeadline.formatted(date: .abbreviated, time: .shortened)
        switch s.status {
        case .verified:
            return s.meetsHalfRule
                ? "Location saw you there for at least half the class, so this counts as attended. Snap an in-class photo next time for the Verified ✓ seal."
                : "Location saw you for less than half the class, so it doesn't count. An in-class photo would have counted it."
        case .estimated:
            return s.meetsHalfRule
                ? "Location saw you arrive but never saw you leave (iOS stopped waking the app). Your time is counted up to the scheduled end and no further. It counts as attended."
                : "Location saw you arrive but not for long enough to count, and never saw you leave."
        case .lateCheckIn:
            return s.meetsHalfRule
                ? "The app wasn't running at class time, so you checked in from the reminder. Location then saw you for enough of the class, so it counts as a late check-in."
                : "You checked in from the reminder, but location saw you for less than half the class afterwards, so it doesn't count."
        case .unverified:
            if s.isResolved {
                return "No photo for this class, so you answered it yourself\(s.resolutionNote.map { ": \"\($0)\"" } ?? ""). It counts as attended."
            }
            if answers.get(s.id)?.missed == true {
                return now >= s.unverifiedDeadline
                    ? "You said you missed this class, so it counts as Missed. Nothing is posted to your Crew: only your percentage counts it."
                    : "You said you missed this class. If you were there after all, add a note before \(deadline) and it counts as attended."
            }
            if now >= s.unverifiedDeadline {
                // Also for whoever opens the app only now: what was missing, and until when it could be said.
                let seen = s.minutesPresent > 0 && !s.meetsHalfRule
                    ? " Location saw you there for \(s.minutesPresent) of \(s.scheduledMinutes) minutes, and it takes at least half." : ""
                return "There was no photo, and no answer by \(deadline), 24 hours after class. So it counts as Missed.\(seen) Nothing is posted to your Crew: only your percentage counts it."
            }
            return "There's no photo from this class. Were you there? Add a note before \(deadline) and it counts as attended; otherwise it becomes Missed."
        case .missed:
            return "Location was watching and didn't see you there for half the class, and there's no in-class photo. Nothing is posted to your Crew: only your percentage counts it."
        }
    }
}
