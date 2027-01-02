import SwiftUI
import UIKit
import ClassDomain

extension View {
    /// Apply once, over the pages: the question about class alerts, after the first photo was sent.
    /// - Parameter question: another one for tests.
    func asksAboutAlerts(_ question: AlertsQuestion? = nil) -> some View { modifier(AlertsMoment(question: question ?? .shared)) }
}

@MainActor
private struct AlertsMoment: ViewModifier {
    let question: AlertsQuestion

    @Environment(\.scenePhase) private var scenePhase
    @State var place = AlertsPlace()

    private struct Look: Equatable {
        var isOpenQuestion: Bool
        var isActive: Bool
    }

    func body(content: Content) -> some View {
        let look = Look(isOpenQuestion: question.turn.isOpenQuestion, isActive: scenePhase == .active)
        content
            .task(id: look) {
                guard look.isOpenQuestion, look.isActive else { return }
                // Until it's answered, not until it's up: it can be put aside before the screen redraws, which then
                // sees no difference and wouldn't start this again.
                while !Task.isCancelled, question.turn.isOpenQuestion {
                    // Not in the same moment as the camera leaves, and again while something else is on screen.
                    try? await Task.sleep(for: .seconds(0.6))
                    if !Task.isCancelled { question.look() }
                }
            }
            .background { PlaceAnchor(place: place) }
            .onChange(of: question.turn.state == .up, initial: true) { _, isUp in
                guard isUp else {
                    question.sheet?.close()
                    return
                }
                // After this redraw: a screen I opened in the same moment goes first.
                Task { if question.turn.state == .up { place.show(question) } }
            }
    }
}

/// Shows the question's sheet, with UIKit. With SwiftUI's `.sheet` it didn't come any more once UIKit had refused it, as
/// it does while something else is coming up. Here every time is a new one.
@MainActor
private final class AlertsPlace {
    /// A view in the window it belongs to.
    weak var anchor: UIView?

    /// Nothing happens if something else is open. Whether it's there, the sheet says itself (`AlertsQuestion.cameUp`).
    func show(_ question: AlertsQuestion) {
        guard let window = anchor?.window, let root = window.rootViewController, root.presentedViewController == nil,
              question.sheet?.isThere != true else { return }
        let sheet = AlertsSheetController(rootView: AnyView(EmptyView()))
        sheet.rootView = AnyView(RemindersPage { [weak sheet] in
            question.answered()
            sheet?.close()
        }.tendanceTheme())
        sheet.comesUp = { question.cameUp() }
        // Swiped away; does nothing if it was answered or put aside before.
        sheet.isGone = { [weak sheet] in if question.sheet === sheet { question.answered() } }
        sheet.window = window
        sheet.root = root
        question.sheet = sheet
        root.present(sheet, animated: true)
    }
}

final class AlertsSheetController: UIHostingController<AnyView> {
    var comesUp: @MainActor () -> Void = {}
    var isGone: @MainActor () -> Void = {}
    /// Where it was shown.
    weak var window: UIWindow?
    weak var root: UIViewController?
    private var isClosing = false

    /// iOS can throw the window away in the background, and the sheet with it: that's no answer.
    private var hasItsWindow: Bool {
        guard let window, let root else { return false }
        return window.windowScene != nil && window.rootViewController === root
    }
    /// It's on screen, or on its way up or down.
    var isThere: Bool { (presentingViewController != nil || isBeingDismissed) && hasItsWindow }

    func close() {
        guard !isClosing else { return }
        isClosing = true
        Task {
            defer { isClosing = false }   // if it didn't work, the next tap tries again
            for _ in 0..<80 {
                guard let presenter = presentingViewController else { return }
                // UIKit ignores this while it's still coming up: asked again below.
                if !isBeingPresented, !isBeingDismissed { presenter.dismiss(animated: true) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        comesUp()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed, hasItsWindow { isGone() }
    }
}

/// Tells the sheet which window it's in.
private struct PlaceAnchor: UIViewRepresentable {
    let place: AlertsPlace

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        place.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
