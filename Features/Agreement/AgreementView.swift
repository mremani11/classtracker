import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// The Crew's optional bet on its sheet of paper: what it is, who signed, and a box to sign in with a
/// finger (`docs/design/screens/08-bet-sign.jpg`). In the code it's still called the Agreement.
///
/// - No bet: the Crew plays for fun; anyone can write one (`WriteBetView`). The first one is posted at
///   once with its writer's signature and starts next Monday.
/// - With one: signing puts you in the bet from next Monday, for good. A change needs everyone in the bet to
///   agree and applies from the next Monday (see `Bet`). The season works the same way and has its own page
///   (`SeasonEditorView`).
/// - The paper shows the bet that counts for me (`Bet.paper`): if a change is waiting for Monday, whoever
///   signs now signs that one. When the text changes, the ink on it is wiped (`BetInk`), and what's sent
///   is checked against the text I confirmed (`seen:`).
///
/// It hides the navigation bar and brings its own back arrow.
struct AgreementView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var writing = false
    /// My signature, tied to the text it was drawn under.
    @State private var ink = BetInk()
    @State private var confirming = false
    /// The text I'm asked to confirm.
    @State private var asked = ""
    /// The bet changed while I was looking at it.
    @State private var notice: String?
    @State private var signing = false
    @State private var signError: String?

    private var social: SocialModel { SocialModel.shared }

    init() {}

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            content(now: context.date)
        }
        .background { BetDesk() }
        .coveredStatusBar(Theme.Bet.desk)
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack { dismiss() }
        .fullScreenCover(isPresented: $writing) {
            WriteBetView(crewName: social.circleName ?? "your Crew", current: currentText)
        }
        .signQuestion(asked, isPresented: $confirming) { sign() }
    }

    /// The latest bet everyone agreed on: what a change starts from.
    private var currentText: String { social.settings(at: .now).flatMap(Bet.textToSign) ?? "" }

    // MARK: Layout

    /// Which paper is on screen. Another one: my unsent signature is wiped.
    private struct OnScreen: Equatable {
        var crewID: String?
        var text: String?
        var signed: Bool
    }

    private func content(now: Date) -> some View {
        var snapshot: GroupSnapshot?
        if social.inGroup, let latest = social.snapshot, latest.loaded.contains(.bet) { snapshot = latest }
        let settings: GroupSettings? = snapshot?.settings(at: now)
        var mine: AgreementSignature?
        if let me = social.me?.id { mine = snapshot?.signature(me) }
        var paper: Bet.Paper?
        if let settings { paper = Bet.paper(for: mine, settings: settings, at: now) }
        return page(snapshot, settings: settings, paper: paper, mine: mine, now: now)
    }

    private func page(_ snapshot: GroupSnapshot?, settings: GroupSettings?, paper: Bet.Paper?, mine: AgreementSignature?,
                      now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    PlainIconButton(icon: .back, label: "Back", color: .white) { dismiss() }
                    Spacer()
                    CrewSwitcher().labelStyle(.iconOnly).tint(.white).frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 10)
                if social.hasNoCrew {
                    DeskNote(title: "No Crew yet", text: "The bet lives in a Crew. To join or start one, go to Me and tap the button at the top right.")
                        .padding(.horizontal, 20)
                } else if let snapshot, let settings {
                    bet(snapshot, settings: settings, paper: paper, mine: mine, now: now)
                } else {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Signed this week: the button turns into "Signed ✓" where it was. Once I'm in the bet that's
            // an ordinary line under the paper.
            if let mine {
                if mine.effectiveFrom > now { bar { signedPill } }
            } else if let paper {
                signBar(paper)
            }
        }
        .onChange(of: OnScreen(crewID: snapshot?.group.id, text: paper?.text, signed: mine != nil), initial: true) { old, new in
            paperChanged(from: old, to: new)
        }
        .onChange(of: ink.isReady) { _, ready in
            if ready { notice = nil }   // signing again: they read it
        }
    }

    private func paperChanged(from old: OnScreen, to new: OnScreen) {
        let changed = ink.put(on: new.text, crewID: new.crewID)
        if !ink.isReady { confirming = false }
        if old.crewID != new.crewID || new.signed {
            notice = nil
            signError = nil
        } else if changed {
            signError = nil
            withAnimation { notice = BetCopy.changedUnderYou }
            Haptics.warning()
            UIAccessibility.post(notification: .announcement, argument: BetCopy.changedUnderYou)
        }
    }

    @ViewBuilder
    private func bet(_ snapshot: GroupSnapshot, settings: GroupSettings, paper: Bet.Paper?, mine: AgreementSignature?,
                     now: Date) -> some View {
        if let paper {
            BetPaper(text: paper.text, smallPrint: BetCopy.smallPrint(crew: snapshot.group.name, startsMonday: paper.isComing),
                     signers: others(snapshot, inForce: !paper.isComing, now: now), sittingOut: sittingOut(snapshot, now: now)) {
                if let mine {
                    MySignature(signer: BetSigner(id: mine.memberID, name: social.name(mine.memberID), strokes: mine.strokes))
                } else {
                    SignHereBox(strokes: $ink.strokes, usesName: $ink.usesName, name: social.me?.displayName ?? "Me")
                }
            }
            .padding(.horizontal, 26)
            VStack(alignment: .leading, spacing: 12) {
                underThePaper(mine: mine, now: now)
                if let other = paper.otherText {
                    let day = paper.changesOn.map(AgreementCopy.day) ?? "Monday"
                    DeskNote(title: paper.isComing ? "Still running until \(day)" : "Changes on \(day)", text: BetCopy.sentence(other), handwritten: true)
                }
                ForEach(settings.open.filter { $0.subject == .agreement }) { ProposalCard(proposal: $0, now: now) }
                Button("Change the bet") { writing = true }
                    .buttonStyle(WidePillStyle.desk)
            }
            .padding(.horizontal, 20)
        } else {
            noBet
        }
    }

    /// Everyone who signed, except me. `inForce`: the bet runs already, so who signed this week is marked.
    private func others(_ snapshot: GroupSnapshot, inForce: Bool, now: Date) -> [BetSigner] {
        snapshot.signers.filter { $0 != social.me?.id }.map { id in
            let signature = snapshot.signature(id)
            let isPending = (signature?.effectiveFrom ?? now) > now
            return BetSigner(id: id, name: social.name(id), strokes: signature?.strokes, startsMonday: inForce && isPending)
        }
    }

    private func sittingOut(_ snapshot: GroupSnapshot, now: Date) -> String? {
        let signed = snapshot.signers, away = snapshot.away(at: now)
        let others = snapshot.group.memberIDs.filter { $0 != social.me?.id }
        let lines = [BetCopy.sittingOut(others.filter { !signed.contains($0) }.map { social.name($0) }),
                     BetCopy.away(others.filter { signed.contains($0) && away.contains($0) }.map { social.name($0) })].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private var noBet: some View {
        VStack(spacing: 28) {
            Paper {
                VStack(alignment: .leading, spacing: 14) {
                    Text(BetCopy.line).font(.figtree(.callout)).foregroundStyle(Theme.Bet.paperMute)
                    Handwriting(text: "…", size: 54).frame(minHeight: 90, alignment: .topLeading).accessibilityHidden(true)
                    Text("No bet yet, this Crew plays for fun. Write one and sign it; whoever wants in signs too.")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.Bet.paperMute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 26)
            Button("Write a bet") { writing = true }
                .buttonStyle(WidePillStyle.main)
                .padding(.horizontal, 20)
        }
    }

    // MARK: Signing

    /// "Sign it", always at the bottom of the screen (`08-bet-sign.jpg`).
    private func signBar(_ paper: Bet.Paper) -> some View {
        bar {
            InlineError(message: notice ?? signError)
            Button("Sign it") {
                asked = paper.text
                confirming = true
            }
            .buttonStyle(WidePillStyle.main)
            .disabled(!ink.isReady || signing)
        }
    }

    /// Stays at the bottom; what scrolls under it fades into the desk.
    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .background {
                // Solid from the first line on, however tall it is: a message must stay readable.
                VStack(spacing: 0) {
                    LinearGradient(colors: [Theme.Bet.desk.opacity(0), Theme.Bet.desk], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                    Theme.Bet.desk
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
    }

    private var signedPill: some View {
        Text("Signed ✓")
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Printed.dark(.ink), in: Capsule())
            .accessibilityLabel("You signed")
    }

    @ViewBuilder
    private func underThePaper(mine: AgreementSignature?, now: Date) -> some View {
        if let mine {
            if mine.effectiveFrom > now {
                Text(AgreementCopy.myBetStatus(signature: mine, now: now))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
            } else {
                signedPill
            }
        } else {
            if !ink.isEmpty { ClearSignatureButton { ink.clear() } }
            Text(BetCopy.beforeSigning(startingOn: Proposals.effectiveDate(agreedAt: now, calendar: .current)))
                .font(.figtree(.footnote))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sign() {
        // The bet changed while the question was open: the ink is gone and the screen says why.
        guard ink.isReady, ink.text == asked else { return }
        signing = true
        notice = nil
        let drawing = ink.usesName ? nil : SignatureStrokes(strokes: ink.strokes)
        let text = asked
        Task {
            let message = await social.signAgreement(strokes: drawing, seen: text)
            signing = false
            withAnimation { signError = message }
            if message == nil {
                Haptics.success()
                ink.clear()
            } else {
                Haptics.warning()
            }
        }
    }
}

/// A short dark note on the desk.
struct DeskNote: View {
    var title: String
    var text: String
    var handwritten = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.figtree(.subheadline, .bold)).foregroundStyle(.white)
            Text(text)
                .font(handwritten ? .handwriting(size: 28, relativeTo: .title2) : .figtree(.subheadline))
                .foregroundStyle(Printed.dark(.inkSoft))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Printed.deskChip, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
