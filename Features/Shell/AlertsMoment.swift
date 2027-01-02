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
    @State var sheet = AlertsSheet()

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
            .background { SheetAnchor(sheet: sheet) }
            .onChange(of: question.turn.state == .up, initial: true) { _, isUp in
                guard isUp else {
                    sheet.hide()
                    return
                }
                // After this redraw: a screen I opened in the same moment goes first.
                Task { if question.turn.state == .up { sheet.show(question) } }
            }
    }
}

/// The question's sheet, shown with UIKit. With SwiftUI's `.sheet` it didn't come any more once UIKit had refused it, as
/// it does while something else is coming up. Here every time is a new one.
@MainActor
private final class AlertsSheet {
    /// A view in the window it belongs to.
    weak var anchor: UIView?
    private weak var shown: AlertsSheetController?

    /// Nothing happens if something else is open. Whether it's there, the sheet says itself (`AlertsQuestion.cameUp`).
    func show(_ question: AlertsQuestion) {
        guard let root = anchor?.window?.rootViewController, root.presentedViewController == nil else { return }
        let sheet = AlertsSheetController(rootView: AnyView(EmptyView()))
        sheet.rootView = AnyView(RemindersPage { [weak sheet] in
            question.answered()
            sheet?.close()
        }.tendanceTheme())
        sheet.comesUp = { question.cameUp() }
        sheet.isGone = { question.answered() }   // swiped away; does nothing if it was answered or put aside before
        shown = sheet
        root.present(sheet, animated: true)
    }

    func hide() { shown?.close() }
}

private final class AlertsSheetController: UIHostingController<AnyView> {
    var comesUp: @MainActor () -> Void = {}
    var isGone: @MainActor () -> Void = {}
    private var isClosing = false

    func close() {
        guard !isClosing else { return }
        isClosing = true
        Task {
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
        if isBeingDismissed { isGone() }
    }
}

/// Tells the sheet which window it's in.
private struct SheetAnchor: UIViewRepresentable {
    let sheet: AlertsSheet

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        sheet.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
