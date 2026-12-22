import SwiftUI
import ClassDomain
import ClassSync

/// The Crew's optional bet on its sheet of paper: what it is, who signed, and a box to sign in with a
/// finger (`docs/design/screens/08-bet-sign.jpg`). In the code it's still called the Agreement.
///
/// - No bet: the Crew plays for fun; anyone can write one (`WriteBetView`). The first one is posted at
///   once with its writer's signature and starts next Monday.
/// - With one: signing puts you in the bet from next Monday, for good. A change, and the season, need
///   everyone in the bet to agree and apply from the next Monday (see `Bet`).
///
/// It hides the navigation bar and brings its own back arrow.
struct AgreementView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var writing = false
    @State private var proposingSeason = false
    @State private var strokes: [[SignatureStrokes.Point]] = []
    @State private var usesName = false
    @State private var confirming = false
    @State private var signing = false
    @State private var signError: String?

    private var social: SocialModel { SocialModel.shared }

    init() {}

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            content(now: context.date)
        }
        .background { BetDesk() }
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack { dismiss() }
        .fullScreenCover(isPresented: $writing) {
            WriteBetView(crewName: social.circleName ?? "your Crew", current: currentText)
        }
        .sheet(isPresented: $proposingSeason) {
            NavigationStack {
                SeasonEditorView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { proposingSeason = false }
                        }
                    }
            }
        }
        .confirmationDialog(BetCopy.confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button("Sign it") { sign() }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text(BetCopy.confirm(startingOn: Proposals.effectiveDate(agreedAt: .now, calendar: .current)))
        }
        .onChange(of: social.selectedCrewID) { _, _ in
            // Another Crew's paper: an unsent signature doesn't move over.
            strokes = []
            usesName = false
            signError = nil
        }
    }

    /// The bet in force, else the agreed one that starts Monday.
    private var currentText: String {
        guard let settings = social.settings(at: .now) else { return "" }
        if !settings.agreement.text.isEmpty { return settings.agreement.text }
        return settings.upcoming.last { $0.subject == .agreement }.flatMap(Self.text) ?? ""
    }

    static func text(_ proposal: SettingProposal) -> String? {
        if case .agreement(let text) = proposal.change { return text }
        return nil
    }

    // MARK: Layout

    private func content(now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    PlainIconButton(icon: .back, label: "Back", color: .white) { dismiss() }
                    Spacer()
                    CrewSwitcher().labelStyle(.iconOnly).tint(.white).frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 10)
                if !social.inGroup {
                    DeskNote(title: "No Crew yet", text: "The bet lives in a Crew. Join or start one in Settings.")
                        .padding(.horizontal, 20)
                } else if let snapshot = social.snapshot, snapshot.loaded.contains(.bet) {
                    bet(snapshot, settings: snapshot.settings(at: now), now: now)
                } else {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func bet(_ snapshot: GroupSnapshot, settings: GroupSettings, now: Date) -> some View {
        let coming = settings.upcoming.last { $0.subject == .agreement }
        let inForce = settings.agreement.text
        let text = inForce.isEmpty ? (coming.flatMap(Self.text) ?? "") : inForce
        let me = social.me?.id
        let mine = me.flatMap { snapshot.signature($0) }

        if text.isEmpty {
            noBet
        } else {
            BetPaper(text: text, smallPrint: BetCopy.smallPrint(crew: snapshot.group.name, startsMonday: inForce.isEmpty),
                     signers: others(snapshot, inForce: !inForce.isEmpty, now: now), sittingOut: sittingOut(snapshot)) {
                if let mine {
                    MySignature(signer: BetSigner(id: mine.memberID, name: social.name(mine.memberID), strokes: mine.strokes))
                } else {
                    SignHereBox(strokes: $strokes, usesName: $usesName, name: me.map { social.name($0) } ?? "Me")
                }
            }
            .padding(.horizontal, 26)
            VStack(alignment: .leading, spacing: 12) {
                signButton(mine: mine, now: now)
                if !inForce.isEmpty, let coming, let next = Self.text(coming) {
                    DeskNote(title: "Changes on \(coming.effectiveFrom.map(AgreementCopy.day) ?? "Monday")", text: next, handwritten: true)
                }
                ForEach(settings.open.filter { $0.subject == .agreement }) { ProposalCard(proposal: $0, now: now) }
                Button("Change the bet") { writing = true }
                    .buttonStyle(WidePillStyle.desk)
            }
            .padding(.horizontal, 20)
        }
        season(settings, now: now)
            .padding(.horizontal, 20)
            .padding(.top, 16)
    }

    /// Everyone who signed, except me. `inForce`: the bet runs already, so who signed this week is marked.
    private func others(_ snapshot: GroupSnapshot, inForce: Bool, now: Date) -> [BetSigner] {
        snapshot.signers.filter { $0 != social.me?.id }.map { id in
            let signature = snapshot.signature(id)
            let isPending = (signature?.effectiveFrom ?? now) > now
            return BetSigner(id: id, name: social.name(id), strokes: signature?.strokes, startsMonday: inForce && isPending)
        }
    }

    private func sittingOut(_ snapshot: GroupSnapshot) -> String? {
        let signed = snapshot.signers
        let out = snapshot.group.memberIDs.filter { $0 != social.me?.id && !signed.contains($0) }
        return BetCopy.sittingOut(out.map { social.name($0) })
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

    @ViewBuilder
    private func signButton(mine: AgreementSignature?, now: Date) -> some View {
        if let mine {
            Text("Signed ✓")
                .font(.figtree(size: 16, .bold, relativeTo: .body))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Printed.dark(.ink), in: Capsule())
                .accessibilityLabel("You signed")
            if mine.effectiveFrom > now {
                Text(AgreementCopy.myBetStatus(signature: mine, now: now))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
            }
        } else {
            let isEmpty = strokes.isEmpty && !usesName
            Button("Sign it") { confirming = true }
                .buttonStyle(WidePillStyle.main)
                .disabled(isEmpty || signing)
            if !isEmpty {
                ClearSignatureButton {
                    strokes = []
                    usesName = false
                }
            }
            InlineError(message: signError)
            Text("Not signing is fine: you still show on the board.")
                .font(.figtree(.footnote))
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity)
        }
    }

    private func sign() {
        signing = true
        let drawing = usesName ? nil : SignatureStrokes(strokes: strokes)
        Task {
            let message = await social.signAgreement(strokes: drawing)
            signing = false
            withAnimation { signError = message }
            if message == nil {
                Haptics.success()
                strokes = []
                usesName = false
            } else {
                Haptics.warning()
            }
        }
    }

    // MARK: Season

    /// The season isn't drawn yet; it stays reachable here because it's part of the bet's rules.
    private func season(_ settings: GroupSettings, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskNote(title: settings.season?.name ?? "No season", text: settings.season.map { AgreementCopy.seasonText($0) }
                     ?? "Set one to start the weeks at 1 with a new semester.")
            ForEach(settings.upcoming.filter { $0.subject == .season }) { proposal in
                DeskNote(title: "From \(proposal.effectiveFrom.map(AgreementCopy.day) ?? "Monday")", text: Self.seasonText(proposal))
            }
            ForEach(settings.open.filter { $0.subject == .season }) { ProposalCard(proposal: $0, now: now) }
            Button(settings.season == nil ? "Set a season" : "Change the season") { proposingSeason = true }
                .buttonStyle(WidePillStyle.desk)
        }
    }

    static func seasonText(_ proposal: SettingProposal) -> String {
        if case .season(let season) = proposal.change { return AgreementCopy.seasonText(season) }
        return ""
    }
}

/// A short dark note on the desk.
private struct DeskNote: View {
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

/// An open change: what it says, who still has to agree, and my buttons.
private struct ProposalCard: View {
    var proposal: SettingProposal
    var now: Date

    @State private var error: String?
    @State private var busy = false
    @State private var confirmingDecline = false

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        let p = ProposalPresentation(proposal, memberIDs: social.snapshot?.group.memberIDs ?? [], voters: social.voters(for: proposal),
                                     names: social.names, me: social.me?.id, now: now, calendar: .current)
        VStack(alignment: .leading, spacing: 10) {
            Text(proposal.proposerID == social.me?.id ? "You want to change it to" : "\(p.proposerName) wants to change it to")
                .font(.figtree(.subheadline, .bold))
                .foregroundStyle(.white)
            if let text = AgreementView.text(proposal) {
                Text(text)
                    .font(.handwriting(size: BetCopy.size(text, largest: 32), relativeTo: .title2))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(AgreementView.seasonText(proposal)).font(.figtree(.callout)).foregroundStyle(.white)
            }
            Text(status(p))
                .font(.figtree(.footnote))
                .foregroundStyle(Printed.dark(.inkSoft))
                .fixedSize(horizontal: false, vertical: true)
            if p.canAccept || p.canDecline {
                HStack(spacing: 10) {
                    if p.canAccept {
                        Button("Agree") { act { await social.accept(proposal.id) } }
                            .buttonStyle(WidePillStyle.main)
                    }
                    if p.canDecline {
                        Button(p.declineLabel) { confirmingDecline = true }
                            .buttonStyle(WidePillStyle(fill: .clear, text: .white, outline: .white.opacity(0.6)))
                    }
                }
                .disabled(busy)
            }
            if social.isFake && !p.waitingNames.isEmpty {
                Button("Fake data: make the fake friends agree") {
                    Task { await social.fakeFriendsAccept(proposal.id) }
                }
                .font(.figtree(.footnote, .semibold))
                .frame(minHeight: 44)
            }
            InlineError(message: error)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Printed.deskChip, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .confirmationDialog(p.declineLabel == "Withdraw" ? "Withdraw your change?" : "Decline this change?",
                            isPresented: $confirmingDecline, titleVisibility: .visible) {
            Button(p.declineLabel, role: .destructive) { act { await social.decline(proposal.id) } }
        } message: {
            Text("It can’t apply any more after that. Anyone can suggest another one.")
        }
    }

    private func status(_ p: ProposalPresentation) -> String {
        if p.mustSignToVote { return "Only people in the bet decide. Waiting for \(ReelCopy.list(p.waitingNames))." }
        if p.waitingNames.isEmpty { return "Everyone agreed." }
        return "Waiting for \(ReelCopy.list(p.waitingNames)). If everyone agrees now, it starts \(AgreementCopy.day(p.effectiveIfAgreedNow))."
    }

    private func act(_ action: @escaping () async -> String?) {
        busy = true
        Haptics.tap()
        Task {
            let message = await action()
            busy = false
            withAnimation { error = message }
            if message == nil { Haptics.success() } else { Haptics.warning() }
        }
    }
}
