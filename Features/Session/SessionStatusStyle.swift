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

    var color: Color {
        switch self {
        case .verified: return .green
        case .estimated: return .teal
        case .lateCheckIn: return .orange
        case .unverified: return .yellow
        case .missed: return .red
        }
    }
}

struct StatusChip: View {
    var status: SessionStatus
    var pending = false

    var body: some View {
        Label(pending ? "Unverified (pending)" : status.title, systemImage: status.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.color.opacity(0.18), in: Capsule())
            .foregroundStyle(status.color == .yellow ? Color.orange : status.color)
    }
}

enum SessionExplanation {
    /// An honest explanation of what the app knows about this session at `now`.
    static func text(for s: SessionSummary, at now: Date) -> String {
        if s.isCancelled {
            return "This class was cancelled. It doesn't count for or against anyone."
        }
        let deadline = s.unverifiedDeadline.formatted(date: .abbreviated, time: .shortened)
        switch s.status {
        case .verified:
            return "The app saw you arrive and saw you leave. The minutes below come from real location readings."
        case .estimated:
            return "The app saw you arrive but never saw you leave (iOS stopped waking it). Your time is counted up to the scheduled end and no further, so this may be a little generous or a little short."
        case .lateCheckIn:
            return "The app wasn't running at class time, so you got the backup reminder and tapped \"I'm here\". Only the time the app saw you inside the building after that counts."
        case .unverified:
            if s.isResolved {
                return "The app wasn't watching during this class, and you resolved it yourself\(s.resolutionNote.map { ": \"\($0)\"" } ?? ""). It counts as attended. Your circle sees it as self-reported, and your hours only include time the app actually measured."
            }
            if now >= s.unverifiedDeadline {
                return "The app wasn't watching during this class and nobody resolved it within 24 hours, so it now counts as Missed."
            }
            return "The app knows it wasn't watching during this class (phone off, app swiped away, or iOS didn't wake it) and you didn't tap the reminder. It doesn't count yet. Resolve it with a note or a photo within 24 hours of the end of class (before \(deadline)) and it counts as attended; otherwise it becomes Missed. It is never marked missed silently."
        case .missed:
            return "The app was watching and you were there for less than half the class (or not at all)."
        }
    }
}
