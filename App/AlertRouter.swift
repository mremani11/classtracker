import SwiftUI
import ClassDomain

/// Opens what a tapped notification is about: "Were you there?" or the recap. (A class that starts opens the
/// camera: `PhotoRouter`.) Whatever is open over the app is closed first.
@MainActor
final class AlertRouter: ObservableObject {
    static let shared = AlertRouter()

    struct Question: Identifiable, Equatable {
        /// The occurrence id.
        let id: String
    }

    @Published var question: Question?
    private var latest = 0

    func openQuestion(_ occurrenceID: String) {
        go { self.question = Question(id: occurrenceID) }
    }

    /// Home, then the recap as soon as the Crew's week has loaded. If it takes longer, it waits on top of Home
    /// as always.
    func openRecap() {
        go {
            let router = TabRouter.shared, recaps = RecapCenter.shared
            router.select(.home)
            let asked = self.latest
            recaps.check()
            Task {
                for _ in 0..<80 {
                    guard self.latest == asked, router.isOnScreen(.home), recaps.turn.open == nil else { return }
                    if let card = recaps.onHome() {
                        recaps.open(card)
                        if recaps.turn.open != nil { return }
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
    }

    /// The last tap wins.
    private func go(_ show: @escaping @MainActor () -> Void) {
        latest += 1
        let asked = latest
        Task {
            // Closed by this, neither the badge nor the recap has been seen.
            BadgeCenter.shared.standAside()
            RecapCenter.shared.interrupted()
            question = nil
            await ScreenCloser.closeAll()
            guard asked == latest else { return }
            TabRouter.shared.stories = nil
            show()
        }
    }
}

extension View {
    /// Apply once at the app root.
    func alertRouting() -> some View { modifier(AlertRouting()) }
}

private struct AlertRouting: ViewModifier {
    @ObservedObject private var router = AlertRouter.shared

    func body(content: Content) -> some View {
        // Not on the content itself, which has the camera's cover.
        content.background {
            Color.clear.sheet(item: $router.question) { ClassQuestionView(occurrenceID: $0.id).tendanceTheme() }
        }
    }
}
