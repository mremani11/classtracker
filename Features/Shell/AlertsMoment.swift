import SwiftUI
import ClassDomain

extension View {
    /// Apply once, over the pages: the question about class alerts, after the first photo was sent.
    /// - Parameter question: another one for tests.
    func asksAboutAlerts(_ question: AlertsQuestion? = nil) -> some View { modifier(AlertsMoment(question: question ?? .shared)) }
}

private struct AlertsMoment: ViewModifier {
    let question: AlertsQuestion

    @Environment(\.scenePhase) private var scenePhase

    private struct Look: Equatable {
        var isWaiting: Bool
        var isActive: Bool
    }

    func body(content: Content) -> some View {
        let look = Look(isWaiting: question.turn.state == .waiting, isActive: scenePhase == .active)
        content
            .task(id: look) {
                guard look.isWaiting, look.isActive else { return }
                while !Task.isCancelled, question.turn.state == .waiting {
                    // Not in the same moment as the camera leaves, and again while something else is on screen.
                    try? await Task.sleep(for: .seconds(0.6))
                    if !Task.isCancelled { question.look() }
                }
            }
            .background {
                Color.clear.sheet(isPresented: Binding(get: { question.turn.state == .up }, set: { if !$0 { question.answered() } })) {
                    RemindersPage { question.answered() }.tendanceTheme()
                }
            }
    }
}
