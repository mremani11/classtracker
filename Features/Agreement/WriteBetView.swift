import SwiftUI
import ClassDomain
import ClassSync

/// Writing a bet, full screen (`docs/design/screens/08-bet-write.jpg`), then signing it
/// (`08-bet-sign.jpg`, `08-bet-signed.jpg`).
///
/// - The Crew's first bet: write, sign, then it's sent, both at once. It starts next Monday.
/// - A change, with people in the bet: write and send. They all have to agree.
struct WriteBetView: View {
    enum Step { case write, sign, signed }

    var crewName: String
    /// The bet as it is, to change it. Empty: a new one.
    var current: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Step
    @State private var text: String
    @State private var strokes: [[SignatureStrokes.Point]]
    @State private var usesName = false
    @State private var confirming = false
    @State private var sending = false
    @State private var error: String?
    @FocusState private var typing: Bool

    private var social: SocialModel { SocialModel.shared }

    init(crewName: String, current: String, text: String? = nil, step: Step = .write, strokes: [[SignatureStrokes.Point]] = []) {
        self.crewName = crewName
        self.current = current
        _text = State(initialValue: text ?? (current.isEmpty ? BetCopy.ideas[0].text : current))
        _step = State(initialValue: step)
        _strokes = State(initialValue: strokes)
    }

    /// Nobody is in the bet yet: whoever writes it signs it.
    private var isFirst: Bool { social.signers.isEmpty }
    private var draft: AgreementDraft { AgreementDraft(text: text, original: current) }

    var body: some View {
        ZStack {
            BetDesk()
            switch step {
            case .write: write.transition(.opacity)
            case .sign, .signed: sign.transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .tendanceTheme()
        .interactiveDismissDisabled(sending)
        .confirmationDialog(BetCopy.confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button("Sign it") { send(signed: true) }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text(BetCopy.confirm(startingOn: Proposals.effectiveDate(agreedAt: .now, calendar: .current)))
        }
    }

    private func show(_ next: Step) {
        withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : 0.3)) { step = next }
    }

    // MARK: Write

    private var write: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    PlainIconButton(icon: .back, label: "Back", color: .white) { dismiss() }
                    Text(current.isEmpty ? "New bet for \(crewName)" : "Change the bet")
                        .font(.figtree(size: 18, .bold, relativeTo: .headline))
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.leading, 10)
                paper
                    .padding(.horizontal, 26)
                    .padding(.top, 18)
                ideas
                    .padding(.horizontal, 20)
                    .padding(.top, 56)
                if !isFirst {
                    Text("Everyone who signed has to agree. Until then the bet stays as it is.")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 20)
                        .padding(.top, 22)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                InlineError(message: error ?? (text.isEmpty ? nil : draft.error))
                Button("Put it to the crew") {
                    typing = false
                    if isFirst { show(.sign) } else { send(signed: false) }
                }
                .buttonStyle(WidePillStyle.main)
                .disabled(!draft.canPropose || sending)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    private var paper: some View {
        Paper {
            VStack(alignment: .leading, spacing: 0) {
                Text(BetCopy.line)
                    .font(.figtree(.callout))
                    .foregroundStyle(Theme.Bet.paperMute)
                TextField("", text: $text, axis: .vertical)
                    .font(.handwriting(size: BetCopy.size(text, largest: 54)))
                    .foregroundStyle(Theme.Bet.pen)
                    .tint(Printed.caret)
                    .lineSpacing(-6)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .focused($typing)
                    .accessibilityLabel("The bet")
                    .accessibilityHint("Type anything you like")
                    .frame(maxWidth: .infinity, minHeight: 162, alignment: .topLeading)
                    .padding(.top, 14)
                Printed.paperRule.frame(height: 1.5)
                Text("Tap to type anything you like")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.Bet.paperMute)
                    .padding(.top, 12)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onChange(of: text) { _, new in
            error = nil
            // The bet is one line of writing: Return is Done.
            if new.contains(where: \.isNewline) {
                text = new.split(whereSeparator: \.isNewline).joined(separator: " ")
                typing = false
            }
        }
    }

    private var ideas: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Or start from one of these")
                .font(.figtree(.subheadline))
                .foregroundStyle(.white)
            WrappingRow(spacing: 8) {
                ForEach(BetCopy.ideas, id: \.label) { idea in
                    let on = text == idea.text
                    Button {
                        Haptics.tap()
                        text = idea.text
                        typing = idea.text.isEmpty
                    } label: {
                        Text(idea.label)
                            .font(.figtree(.callout, .semibold))
                            .foregroundStyle(on ? Printed.hex(0x1D1713) : Printed.dark(.ink))
                            .padding(.horizontal, 17)
                            .padding(.vertical, 8)
                            .frame(minHeight: 46)
                            .background(on ? Printed.dark(.ink) : Printed.deskChip, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Sign

    private var sign: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PlainIconButton(icon: .back, label: "Back", color: .white) {
                    if step == .sign { show(.write) } else { dismiss() }
                }
                .disabled(sending)
                .padding(.leading, 10)
                BetPaper(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                         smallPrint: BetCopy.smallPrint(crew: crewName, startsMonday: true), signers: [], sittingOut: nil) {
                    if step == .signed {
                        MySignature(signer: BetSigner(id: "me", name: myName, strokes: usesName ? nil : SignatureStrokes(strokes: strokes)))
                    } else {
                        SignHereBox(strokes: $strokes, usesName: $usesName, name: myName)
                    }
                }
                .padding(.horizontal, 26)
                if step == .sign, !strokes.isEmpty || usesName {
                    ClearSignatureButton {
                        strokes = []
                        usesName = false
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                InlineError(message: error)
                if step == .signed {
                    Button("Signed ✓") { dismiss() }
                        .buttonStyle(WidePillStyle.light)
                        .accessibilityLabel("Signed. Done")
                } else {
                    Button("Sign it") { confirming = true }
                        .buttonStyle(WidePillStyle.main)
                        .disabled((strokes.isEmpty && !usesName) || sending)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    private var myName: String { social.me?.displayName ?? "Me" }

    /// `signed`: the first bet, with my signature on it. Both are sent together.
    private func send(signed: Bool) {
        sending = true
        error = nil
        let drawing = signed && !usesName ? SignatureStrokes(strokes: strokes) : nil
        Task {
            let message = await social.proposeAgreement(text, strokes: drawing)
            sending = false
            if let message {
                withAnimation { error = message }
                Haptics.warning()
            } else {
                Haptics.success()
                if signed { show(.signed) } else { dismiss() }
            }
        }
    }
}

/// "Start over", under the paper while there's ink in the box.
struct ClearSignatureButton: View {
    var action: () -> Void

    var body: some View {
        Button("Start over", action: action)
            .font(.figtree(.subheadline, .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .buttonStyle(.plain)
    }
}

/// Chips side by side, on as many rows as they need.
struct WrappingRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = place(subviews, in: width)
        return CGSize(width: proposal.width ?? rows.widest, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = place(subviews, in: bounds.width)
        for (view, frame) in zip(subviews, rows.frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> (frames: [CGRect], widest: CGFloat, height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (frames, widest, y + rowHeight)
    }
}
