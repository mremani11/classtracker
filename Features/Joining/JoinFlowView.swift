import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// The way into a Crew (docs/design/README.md, "Welcome, invite and join"). Which screen is up is
/// `JoinFlow`'s business. The first time it's the whole app (`SetupView`); from inside the app it's a full
/// screen cover, without the welcome.
struct JoinFlowView: View {
    var onDone: () -> Void

    @State private var model: JoinFlowModel
    @State private var addingClasses = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// `way`: from inside the app; nil the first time.
    init(_ way: JoinFlow.Way?, onDone: @escaping () -> Void) {
        self.init(model: JoinFlowModel(way), onDone: onDone)
    }

    init(model: JoinFlowModel, onDone: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.onDone = onDone
    }

    var body: some View {
        page
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .calmAnimation(model.flow.step, reduceMotion: reduceMotion)
            .tendanceTheme()
            .fullScreenCover(isPresented: $addingClasses, onDismiss: { Task { await model.timetableClosed() } }) {
                TimetableImportFlow { addingClasses = false }
            }
            .onChange(of: model.flow.step, initial: true) { _, step in
                if step == .finished { onDone() }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { Task { await model.goOn() } }
            }
            .onChange(of: model.actions.finished()?.groupID) { _, _ in model.pickUpFinished() }
            .onChange(of: model.failures) { _, _ in Haptics.warning() }
            .questions {
                $0.alert("You already have a Crew with that name", isPresented: asksAboutTwin, presenting: model.twin) { crew in
                    Button("Open \(crew.groupName)") { model.open(crew) }
                    Button("Start another one") { model.startAnother() }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("Open it, or start a second one with the same name?")
                }
            }
    }

    private var asksAboutTwin: Binding<Bool> {
        Binding(get: { model.twin != nil }, set: { if !$0 { model.forgetTwin() } })
    }

    @ViewBuilder
    private var page: some View {
        switch model.flow.step {
        case .welcome: WelcomePage(model: model, lookAround: onDone).transition(.opacity)
        case .nameCrew: NameCrewPage(model: model, close: close).transition(.opacity)
        case .code: CodePage(model: model, close: close).transition(.opacity)
        case .you: YouPage(model: model).transition(.opacity)
        case .seats: SaveSeatsPage(model: model, goOn: goOn, later: later).transition(.opacity)
        case .youAreIn: YouAreInPage(model: model, goOn: goOn, later: later).transition(.opacity)
        case .reminders: RemindersPage(onDone: { model.finish() }).transition(.opacity)
        case .finished: Color.clear
        }
    }

    /// The first screen's arrow: back to the welcome, or out.
    private var close: () -> Void {
        {
            if model.flow.canGoBack {
                model.back()
            } else if !model.isBusy {
                onDone()
            }
        }
    }

    /// Straight into the app: Home asks for the classes until they're there.
    private func later() { Task { await model.timetableClosed() } }

    private func goOn() {
        if !model.hasClasses {
            addingClasses = true
        } else if model.flow.isFirstTime {
            Task { await model.timetableClosed() }   // added before the app was closed: the reminders are still to ask
        } else {
            model.finish()
        }
    }
}

// MARK: - Welcome

private struct WelcomePage: View {
    var model: JoinFlowModel
    var lookAround: () -> Void

    var body: some View {
        JoinPage(problem: model.problem) {
            WelcomeSeats().padding(.top, 25)
            Spacer(minLength: 32)
            JoinTitle(text: "Go to class with your friends", size: 42)
                .accessibilityIdentifier("welcome.title")
            JoinText(text: model.actions.isConnected ? "Take a photo in class. Only your crew sees it."
                     : "This test build isn’t connected, so you can’t join a crew with it. The friends inside are made up.")
                .padding(.top, 10)
                .padding(.bottom, 16)
        } buttons: {
            if model.actions.isConnected {
                JoinButton(title: CrewInvite.startCrew, id: "welcome.start") { model.choose(.start) }
                Button { model.choose(.code) } label: { QuietButtonLabel(title: CrewInvite.haveCode) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("welcome.code")
            } else {
                JoinButton(title: "Look around", id: "setup.continue", action: lookAround)
            }
        }
    }
}

// MARK: - Name your crew

private struct NameCrewPage: View {
    var model: JoinFlowModel
    var close: () -> Void

    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        JoinPage(back: close, backLabel: model.flow.canGoBack ? "Back" : "Close", problem: model.problem) {
            JoinTitle(text: "Name your crew")
            JoinField(label: "Whatever your group chat is called", placeholder: "Lab Rats", size: 44,
                      id: "crews.newCrewName", text: $name, focus: $typing)
                .padding(.top, 28)
        } buttons: {
            JoinButton(title: "Next", id: "crews.create", isBusy: model.isBusy) {
                typing = false
                model.name(name)
            }
        }
        .onAppear { if name.isEmpty { name = model.flow.crewName } }
        .onChange(of: name) { _, new in model.typing(new) }
    }
}

// MARK: - The code

private struct CodePage: View {
    var model: JoinFlowModel
    var close: () -> Void

    @State private var code = ""
    @State private var hint: String?
    @FocusState private var typing: Bool

    var body: some View {
        JoinPage(back: close, backLabel: model.flow.canGoBack ? "Back" : "Close", problem: model.problem ?? hint) {
            JoinTitle(text: "Type your code")
            JoinText(text: "Six letters and numbers, from the friend who invited you.").padding(.top, 8)
            CodeField(code: $code, focus: $typing) { hint = Self.lookAlikes }
                .padding(.top, 28)
        } buttons: {
            if InviteCode.normalize(code) != nil {
                JoinButton(title: "Find my seat", id: "crews.join", isBusy: model.isBusy) {
                    typing = false
                    model.find(code)
                }
            } else {
                Button(action: paste) {
                    Text("Paste it")
                        .font(.figtree(size: 16, .bold, relativeTo: .body))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.raised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("join.paste")
            }
        }
        .onAppear { if code.isEmpty { code = model.flow.inviteCode } }
        .onChange(of: code) { _, new in
            model.say(nil)
            hint = nil
            if InviteCode.normalize(new) != nil { typing = false }
        }
    }

    private static let lookAlikes = "Codes never have the letters I, L or O, or the numbers 0 and 1."

    /// Only ever on a tap: the app never looks at what was copied by itself.
    private func paste() {
        model.say(nil)
        if let found = UIPasteboard.general.string.flatMap(InviteCode.find) {
            hint = nil
            typing = false
            code = found
        } else {
            hint = nil
            model.say("There’s no code in what you copied. You can type it instead.")
        }
    }
}

/// Six round places for the letters. Over them is an ordinary text field without visible text, so the
/// keyboard, pasting and VoiceOver work as everywhere.
private struct CodeField: View {
    @Binding var code: String
    var focus: FocusState<Bool>.Binding
    /// Something was typed that no code has.
    var sawLookAlike: () -> Void

    /// What the field itself holds, for the moment until it's cleaned up.
    @State private var raw = ""

    var body: some View {
        // Two halves of the same width, so the gap between them doesn't make one of the places smaller.
        HStack(spacing: 22) {
            letters(0..<InviteCode.length / 2)
            letters(InviteCode.length / 2..<InviteCode.length)
        }
        .accessibilityHidden(true)
        .overlay { field }
        .onChange(of: code, initial: true) { _, new in
            if raw != new { raw = new }
        }
        .onChange(of: raw) { _, new in
            let typed = InviteCode.typed(new)
            if typed != code { code = typed }
            if typed != new { raw = typed }
            if InviteCode.hasLookAlike(new) { sawLookAlike() }
        }
    }

    private func letters(_ places: Range<Int>) -> some View {
        HStack(spacing: 8) {
            ForEach(places, id: \.self) { i in
                CodeLetter(letter: letter(i), isNext: focus.wrappedValue && i == code.count)
            }
        }
    }

    private var field: some View {
        TextField("", text: $raw)
            .font(.system(size: 17))
            .foregroundStyle(.clear)
            .tint(.clear)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .submitLabel(.done)
            .focused(focus)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = true }
            .accessibilityLabel("Your code")
            .accessibilityIdentifier("crews.joinCode")
    }

    private func letter(_ i: Int) -> String? {
        guard i < code.count else { return nil }
        return String(code[code.index(code.startIndex, offsetBy: i)])
    }
}

private struct CodeLetter: View {
    var letter: String?
    var isNext: Bool

    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 26

    var body: some View {
        ZStack {
            if let letter {
                Circle().fill(Theme.accent)
                Circle().strokeBorder(SeatLook.mine, lineWidth: 2.5)
                Text(letter)
                    .font(.custom(AppFont.bricolageSemiBold, fixedSize: min(size, 34)))
                    .foregroundStyle(Theme.onAccent)
            } else {
                if isNext { Circle().fill(Theme.raised) }
                FreeDot(color: SeatLook.mine, lineWidth: 2.5, dash: [4, 3])
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 50)
    }
}
