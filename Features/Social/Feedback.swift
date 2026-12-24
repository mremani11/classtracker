import SwiftUI
import Observation

/// Says in a few words that something worked, or didn't: a small pill at the top of whatever screen is up,
/// with a haptic, read out by VoiceOver. One at a time; it goes away by itself and never takes a tap.
///
///     Feedback.shared.done("Photo deleted")
///     Feedback.shared.result(of: problem, done: "Comment posted")
///
/// An error about something that's still on screen (a field, a form) stays next to it (`InlineError`).
@MainActor
@Observable
final class Feedback {
    static let shared = Feedback()

    struct Message: Equatable, Identifiable {
        let id = UUID()
        var text: String
        var isProblem: Bool

        /// A problem is longer to read, and matters more.
        var seconds: Double { min(6, (isProblem ? 3 : 1.6) + Double(text.count) / 40) }
    }

    private(set) var message: Message?
    /// The screens that can show it, the topmost last: only that one does.
    private var hosts: [UUID] = []

    func done(_ text: String) {
        Haptics.success()
        show(Message(text: text, isProblem: false))
    }

    func problem(_ text: String) {
        Haptics.warning()
        show(Message(text: text, isProblem: true))
    }

    /// `problem`: what the models answer; nil: it worked.
    func result(of problem: String?, done text: String) {
        if let problem { self.problem(problem) } else { done(text) }
    }

    private func show(_ new: Message) {
        message = new
        AccessibilityNotification.Announcement(new.text).post()
        Task {
            try? await Task.sleep(for: .seconds(new.seconds))
            if message?.id == new.id { message = nil }
        }
    }

    fileprivate func message(for host: UUID) -> Message? { hosts.last == host ? message : nil }
    fileprivate func cameUp(_ host: UUID) {
        hosts.removeAll { $0 == host }
        hosts.append(host)
    }
    fileprivate func went(_ host: UUID) { hosts.removeAll { $0 == host } }
}

extension View {
    /// On the outermost view of the app's tabs, and of each full screen or sheet that says something while it's open.
    func showsFeedback() -> some View { modifier(FeedbackHost()) }
}

private struct FeedbackHost: ViewModifier {
    @State private var id = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                let message = Feedback.shared.message(for: id)
                ZStack {
                    if let message {
                        FeedbackPill(message: message)
                            .id(message.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3), value: message)
                .allowsHitTesting(false)
                .accessibilityHidden(true)   // it was read out
            }
            .onAppear { Feedback.shared.cameUp(id) }
            .onDisappear { Feedback.shared.went(id) }
    }
}

private struct FeedbackPill: View {
    var message: Feedback.Message

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: message.isProblem ? "exclamationmark" : "checkmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(message.isProblem ? InverseCard.fill : Theme.onAccent)
                .frame(width: 24, height: 24)
                .background(message.isProblem ? InverseCard.text : Theme.accent, in: Circle())
            Text(message.text)
                .font(.figtree(.subheadline, .semibold))
                .foregroundStyle(InverseCard.text)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .padding(.vertical, 9)
        .background(InverseCard.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }
}

/// Pulling a tab down: everything on it is worked out again. That takes no time on this phone, so the wheel
/// stays long enough to be seen.
@MainActor
enum PullToRefresh {
    static func run() async {
        AppDataModel.shared.reload()
        try? await Task.sleep(for: .seconds(0.6))
        Haptics.tap()
    }
}
