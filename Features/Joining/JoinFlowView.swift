import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// The way into a Crew (docs/design/README.md, "Welcome, invite and join"). Which page is up is
/// `JoinFlow`'s business. The first time it's the whole app (`SetupView`); from inside the app it's a full
/// screen cover, without the welcome.
struct JoinFlowView: View {
    var onDone: () -> Void

    @State private var model: JoinFlowModel
    @State private var adding: TimetableImportFlow.Start?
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
            .fullScreenCover(item: $adding, onDismiss: { model.timetableClosed() }) { start in
                TimetableImportFlow(start: start) { adding = nil }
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
        case .welcome, .nameCrew, .code: StartPage(model: model, close: close, lookAround: onDone).transition(.opacity)
        case .youAreIn: AlreadyInPage(model: model).transition(.opacity)
        case .classes: ClassesPage(model: model, add: { adding = $0 }).transition(.opacity)
        case .you, .seats, .reminders, .finished: Color.clear   // the first three: older versions only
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
}

// MARK: - Page 1

/// Who I am and which Crew. Both ways in lead on from here: tapping one opens its field on this page.
private struct StartPage: View {
    var model: JoinFlowModel
    /// Back to the two ways in, or out of a screen opened inside the app.
    var close: () -> Void
    var lookAround: () -> Void

    private enum Field: Hashable { case crew, code }

    @State private var crewName = ""
    @State private var code = ""
    /// Says more about the code that was typed.
    @State private var hint: String?
    @FocusState private var typingMe: Bool
    @FocusState private var typingCrew: Bool
    @FocusState private var typingCode: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var step: JoinFlow.Step { model.flow.step }

    var body: some View {
        ScrollViewReader { scroll in
            JoinPage(back: step == .welcome ? nil : close, backLabel: model.flow.canGoBack ? "Back" : "Close", holdsTop: true,
                     problem: model.problem ?? hint) {
                if model.flow.isFirstTime { welcome }
                if model.asksMyName, model.actions.isConnected { myName.padding(.top, model.flow.isFirstTime ? 0 : 8) }
                switch step {
                case .nameCrew: nameCrew.padding(.top, sectionGap).id(Field.crew)
                case .code: typeCode.padding(.top, sectionGap).id(Field.code)
                default: EmptyView()
                }
            } buttons: {
                buttons
            }
            .onChange(of: step) { _, new in
                hint = nil
                guard let field = openField else { return }
                // The field opens under what's already there: bring it into view and start typing.
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard model.flow.step == new else { return }
                    if field == .crew { typingCrew = true } else { typingCode = true }
                    bring(field, scroll)
                }
            }
            // Only now is it known how much room the keyboard leaves, however long it took to come.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                guard typingCrew || typingCode, let field = openField else { return }
                bring(field, scroll)
            }
        }
        .onAppear {
            if crewName.isEmpty { crewName = model.flow.crewName }
            if code.isEmpty { code = model.flow.inviteCode }
        }
        .onChange(of: crewName) { _, new in
            if step == .nameCrew { model.typing(new) }
        }
        .onChange(of: code) { _, new in
            model.say(nil)
            hint = nil
            if InviteCode.normalize(new) != nil { typingCode = false }
        }
        .onChange(of: model.nameRequests) { _, _ in typingMe = true }
    }

    private var openField: Field? { step == .nameCrew ? .crew : step == .code ? .code : nil }

    /// The open field right above the buttons, in the room that's left.
    private func bring(_ field: Field, _ scroll: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { scroll.scrollTo(field, anchor: .bottom) }
    }

    private var sectionGap: CGFloat { model.flow.isFirstTime || model.asksMyName ? 26 : 0 }
    /// Under the welcome it's a part of the page, inside the app the page's title.
    private var sectionTitle: CGFloat { model.flow.isFirstTime ? 28 : 38 }

    @ViewBuilder
    private var welcome: some View {
        WelcomeSeats()
        Spacer(minLength: 24)
        JoinTitle(text: "Welcome to Tendance", size: 42)
            .accessibilityIdentifier("welcome.title")
        JoinText(text: model.actions.isConnected ? "Go to class with your friends."
                 : "Go to class with your friends. You can’t join a Crew in this version, so the friends inside are made up.")
            .padding(.top, 10)
            .padding(.bottom, 20)
    }

    private var myName: some View {
        @Bindable var model = model
        return TextField("", text: $model.me, prompt: Text("Your first name").foregroundStyle(Theme.inkMute))
            .font(.figtree(size: 17, .semibold, relativeTo: .body))
            .foregroundStyle(Theme.ink)
            .textContentType(.givenName)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($typingMe)
            .disabled(model.isBusy)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { typingMe = true }
            .accessibilityLabel("Your first name")
            .accessibilityIdentifier("crews.name")
    }

    private var nameCrew: some View {
        VStack(alignment: .leading, spacing: 0) {
            JoinTitle(text: "Name your crew", size: sectionTitle)
            JoinField(label: "Whatever your group chat is called", placeholder: "Lab Rats", size: 34,
                      id: "crews.newCrewName", text: $crewName, focus: $typingCrew)
                .padding(.top, 12)
        }
    }

    private var typeCode: some View {
        VStack(alignment: .leading, spacing: 0) {
            JoinTitle(text: "Type your code", size: sectionTitle)
            JoinText(text: "Six letters and numbers, from the friend who invited you.").padding(.top, 6)
            CodeField(code: $code, focus: $typingCode) { hint = Self.lookAlikes }
                .padding(.top, 18)
        }
    }

    // MARK: Buttons

    @ViewBuilder
    private var buttons: some View {
        switch step {
        case .nameCrew:
            JoinButton(title: model.canTryAgain ? "Try again" : "Next", id: "crews.create", isBusy: model.isBusy) {
                stopTyping()
                model.name(crewName)
            }
        case .code:
            if InviteCode.normalize(code) != nil {
                JoinButton(title: model.canTryAgain ? "Try again" : "Find my seat", id: "crews.join", isBusy: model.isBusy) {
                    stopTyping()
                    model.find(code)
                }
            } else {
                raisedButton("Paste it", id: "join.paste", action: paste)
            }
        default:
            if model.actions.isConnected {
                JoinButton(title: CrewInvite.haveCode, id: "welcome.code") { choose(.code) }
                raisedButton(CrewInvite.startCrew, id: "welcome.start") { choose(.start) }
            } else {
                JoinButton(title: "Look around", id: "setup.continue", action: lookAround)
            }
        }
    }

    private func raisedButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.figtree(size: 16, .bold, relativeTo: .body))
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.raised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier(id)
    }

    private func choose(_ way: JoinFlow.Way) {
        stopTyping()
        model.choose(way)
    }

    private func stopTyping() {
        typingMe = false
        typingCrew = false
        typingCode = false
    }

    private static let lookAlikes = "Codes never have the letters I, L or O, or the numbers 0 and 1."

    /// Only ever on a tap: the app never looks at what was copied by itself.
    private func paste() {
        model.say(nil)
        hint = nil
        if let found = UIPasteboard.general.string.flatMap(InviteCode.find) {
            typingCode = false
            code = found
        } else {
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
