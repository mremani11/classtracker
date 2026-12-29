import SwiftUI
import ClassDomain
import ClassSync

/// An open change to the bet or the season: what it says, who still has to agree, and my buttons.
struct ProposalCard: View {
    var proposal: SettingProposal
    var now: Date
    /// On the bet's desk, or as a row of a list (the season's page).
    var isOnDesk = true

    @State private var error: String?
    @State private var busy = false
    @State private var confirmingDecline = false

    private var social: SocialModel { SocialModel.shared }

    private var ink: Color { isOnDesk ? .white : Theme.ink }
    private var soft: Color { isOnDesk ? Printed.dark(.inkSoft) : Theme.inkSoft }

    static func text(_ proposal: SettingProposal) -> String? {
        if case .agreement(let text) = proposal.change { return text }
        return nil
    }

    static func seasonText(_ proposal: SettingProposal) -> String {
        if case .season(let season) = proposal.change { return AgreementCopy.seasonText(season) }
        return ""
    }

    var body: some View {
        let p = ProposalPresentation(proposal, memberIDs: social.snapshot?.group.memberIDs ?? [], voters: social.voters(for: proposal),
                                     names: social.names, me: social.me?.id, now: now, calendar: .current)
        VStack(alignment: .leading, spacing: 10) {
            Text(proposal.proposerID == social.me?.id ? "You want to change it to" : "\(p.proposerName) wants to change it to")
                .font(.figtree(.subheadline, .bold))
                .foregroundStyle(ink)
            if let text = Self.text(proposal) {
                let text = BetCopy.sentence(text)
                Text(text)
                    .font(.handwriting(size: BetCopy.size(text, largest: 32), relativeTo: .title2))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(Self.seasonText(proposal)).font(.figtree(.callout)).foregroundStyle(ink)
            }
            Text(status(p))
                .font(.figtree(.footnote))
                .foregroundStyle(soft)
                .fixedSize(horizontal: false, vertical: true)
            if p.canAccept || p.canDecline {
                HStack(spacing: 10) {
                    if p.canAccept {
                        Button("Agree") { act { await social.accept(proposal.id) } }
                            .buttonStyle(WidePillStyle.main)
                    }
                    if p.canDecline {
                        Button(p.declineLabel) { confirmingDecline = true }
                            .buttonStyle(WidePillStyle(fill: .clear, text: ink, outline: isOnDesk ? Color.white.opacity(0.6) : Theme.line))
                    }
                }
                .whileSending(busy)
            }
            if social.isFake && !p.waitingNames.isEmpty {
                Button("Fake data: make the fake friends agree") {
                    Task { await social.fakeFriendsAccept(proposal.id) }
                }
                .font(.figtree(.footnote, .semibold))
                .frame(minHeight: 44)
                .buttonStyle(.borderless)   // in a list the whole row would press it
            }
            InlineError(message: error)
        }
        .padding(isOnDesk ? 16 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isOnDesk ? Printed.deskChip : Color.clear, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        // Not a confirmation dialog: on iOS 26 that's a bubble without its Cancel button.
        .questions {
            $0.alert(p.declineLabel == "Withdraw" ? "Withdraw your change?" : "Decline this change?", isPresented: $confirmingDecline) {
                Button(p.declineLabel, role: .destructive) { act { await social.decline(proposal.id) } }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("It can’t apply any more after that. Anyone can suggest another one.")
            }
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
