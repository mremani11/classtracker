import SwiftUI
import ClassDomain
import ClassSync

/// The Crew's optional bet: the Agreement (free-text stakes) and who signed it, plus the season.
///
/// - No Agreement: the Crew plays for fun; anyone can propose one. With nobody in the bet yet, the
///   first one is posted at once (it starts next Monday) and its proposer signs it.
/// - With one: members sign to be "in the bet" (from next Monday). Changes, and the season, need
///   everyone in the bet to accept and apply from the next Monday (see `Bet`).
struct AgreementView: View {
    @State private var proposingAgreement = false
    @State private var proposingSeason = false
    @State private var signing = false
    @State private var signError: String?

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            content(now: context.date)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("The Agreement")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $proposingAgreement) {
            ProposeAgreementView(current: social.settings(at: .now)?.agreement.text ?? "",
                                 isFirst: social.signers.isEmpty)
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
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let settings = social.settings(at: now), social.inGroup {
            let upcomingAgreement = settings.upcoming.last { $0.subject == .agreement }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !settings.agreement.text.isEmpty {
                        agreementHero(text: settings.agreement.text,
                                      since: settings.agreement.effectiveFrom.map { "Since \(AgreementCopy.day($0))" }
                                        ?? "The Crew's starting agreement",
                                      now: now)
                        if let p = upcomingAgreement { UpcomingCard(proposal: p) }
                    } else if let p = upcomingAgreement, case .agreement(let text) = p.change {
                        agreementHero(text: text,
                                      since: "Starts \(p.effectiveFrom.map(AgreementCopy.day) ?? "next Monday")",
                                      now: now)
                    } else {
                        noAgreementCard
                    }
                    ForEach(settings.open.filter { $0.subject == .agreement }) { p in
                        ProposalCard(proposal: p, now: now)
                    }
                    Button { proposingAgreement = true } label: {
                        Label(social.hasAgreement(at: now) ? "Propose a change" : "Propose an Agreement",
                              systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.large)
                    LockNote(now: now, inBet: !social.signers.isEmpty)

                    Text("Season").font(.title2.bold()).padding(.top, 12)
                    seasonCard(settings.season)
                    ForEach(settings.upcoming.filter { $0.subject == .season }) { p in
                        UpcomingCard(proposal: p)
                    }
                    ForEach(settings.open.filter { $0.subject == .season }) { p in
                        ProposalCard(proposal: p, now: now)
                    }
                    Button { proposingSeason = true } label: {
                        Label("Propose a season", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .controlSize(.large)
                    Text(social.signers.isEmpty
                         ? "The season is a date range with its own leaderboard and title. Everyone in the Crew accepts it, and it applies from the next Monday."
                         : "The season is a date range with its own leaderboard and title. It's part of the bet: everyone in the bet accepts it, and it applies from the next Monday.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        } else {
            NoCircleView()
        }
    }

    private var noAgreementCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("No Agreement", systemImage: "face.smiling")
                .font(.caption.weight(.heavy))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            Text("This Crew plays for fun.")
                .font(.title3.weight(.semibold))
            Text("Want stakes? Propose an Agreement (\"lowest % buys coffee\"). It starts next Monday, you sign it first, and anyone who wants in signs too.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func agreementHero(text: String, since: String, now: Date) -> some View {
        let memberIDs = social.snapshot?.group.memberIDs ?? []
        let signers = social.signers
        let me = social.me?.id
        let mine = me.flatMap { social.signature($0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Our Agreement", systemImage: "signature")
                    .font(.caption.weight(.heavy))
                    .textCase(.uppercase)
                    .foregroundStyle(.teal)
                Spacer()
                Label(AgreementCopy.lockedUntil(now: now, calendar: .current), systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(since)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if signers.isEmpty {
                Text("Nobody has signed yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack(spacing: -6) {
                    ForEach(signers, id: \.self) { id in
                        let pending = (social.signature(id)?.effectiveFrom ?? now) > now
                        MemberAvatar(memberID: id, name: social.name(id), size: 34)
                            .opacity(pending ? 0.5 : 1)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: pending ? "clock.fill" : "signature")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(3)
                                    .background(Circle().fill(pending ? Color.orange : Color.teal))
                                    .foregroundStyle(.white)
                                    .offset(x: 3, y: 3)
                            }
                            .overlay(Circle().strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Signed: \(signers.map { social.name($0) }.joined(separator: ", "))")
                let out = memberIDs.filter { !signers.contains($0) }
                Text(out.isEmpty
                     ? "Everyone's in the bet."
                     : "In the bet: \(signers.count) of \(memberIDs.count) · not in: \(out.map { social.name($0) }.joined(separator: ", "))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Divider()
            if mine == nil {
                Button { sign() } label: {
                    Label("Sign", systemImage: "signature").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(signing)
                Text("You'd be in the bet from \(AgreementCopy.day(Proposals.effectiveDate(agreedAt: now, calendar: .current))). Not signing is fine: you still show on the board.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label(AgreementCopy.myBetStatus(signature: mine, now: now),
                      systemImage: (mine?.effectiveFrom ?? now) <= now ? "checkmark.seal.fill" : "clock.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle((mine?.effectiveFrom ?? now) <= now ? Color.teal : Color.orange)
            }
            InlineError(message: signError)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.teal.opacity(0.35)))
    }

    private func sign() {
        signing = true
        Haptics.tap()
        Task {
            let message = await social.signAgreement()
            signing = false
            withAnimation { signError = message }
            if message == nil { Haptics.success() } else { Haptics.warning() }
        }
    }

    private func seasonCard(_ season: Season?) -> some View {
        HStack(spacing: 14) {
            Text("🗓️").font(.system(size: 28))
                .frame(width: 52, height: 52)
                .background(Color.indigo.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(season?.name ?? "No season").font(.headline)
                Text(season == nil ? "Weekly and monthly winners still count." : AgreementCopy.seasonText(season))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct LockNote: View {
    var now: Date
    /// True when somebody signed: changes then need everyone in the bet.
    var inBet: Bool

    var body: some View {
        Label(AgreementCopy.lockNote(now: now, calendar: .current)
              + (inBet ? " Only people in the bet vote on changes." : ""), systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// Agreed by everyone in the bet, waiting for Monday.
private struct UpcomingCard: View {
    var proposal: SettingProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Agreed · takes effect \(proposal.effectiveFrom.map(AgreementCopy.day) ?? "next Monday")",
                  systemImage: "checkmark.seal.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.green)
            ChangeText(change: proposal.change)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct ChangeText: View {
    var change: SettingProposal.Change

    var body: some View {
        switch change {
        case .agreement(let text): QuoteBlock(text: text, tint: .teal)
        case .season(let season): QuoteBlock(text: AgreementCopy.seasonText(season), tint: .indigo)
        }
    }
}

/// An open proposal: what changes, who has accepted, who we're waiting on, and my buttons.
struct ProposalCard: View {
    var proposal: SettingProposal
    var now: Date

    @State private var error: String?
    @State private var busy = false
    @State private var confirmingDecline = false

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        let memberIDs = social.snapshot?.group.memberIDs ?? []
        let p = ProposalPresentation(proposal, memberIDs: memberIDs, voters: social.voters(for: proposal),
                                     names: social.names, me: social.me?.id, now: now, calendar: .current)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pending").font(.caption.weight(.heavy)).textCase(.uppercase)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
                Spacer()
                Text(relativeTime(proposal.createdAt, now: now)).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(p.proposerName) proposes:").font(.subheadline.weight(.semibold))
            ChangeText(change: proposal.change)

            HStack(spacing: -6) {
                ForEach(p.voterIDs, id: \.self) { id in
                    let accepted = proposal.acceptedBy.contains(id)
                    MemberAvatar(memberID: id, name: social.name(id), size: 32)
                        .opacity(accepted ? 1 : 0.35)
                        .overlay(alignment: .bottomTrailing) {
                            if accepted {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.white, .green)
                                    .offset(x: 2, y: 2)
                            }
                        }
                        .overlay(Circle().strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Accepted: \(p.acceptedNames.joined(separator: ", "))")

            Text(p.waitingNames.isEmpty ? "Everyone accepted." : "Waiting on \(p.waitingNames.joined(separator: ", "))")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if p.canAccept {
                    Button { act { await social.accept(proposal.id) } } label: {
                        Label("Accept", systemImage: "hand.thumbsup.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                } else if p.iAccepted {
                    Label("You accepted", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if p.mustSignToVote {
                    Label("Only people in the bet vote. Sign to have a say.", systemImage: "signature")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if p.canDecline {
                    Button(role: .destructive) { confirmingDecline = true } label: {
                        Text(p.declineLabel).frame(maxWidth: p.canAccept ? .infinity : nil)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .disabled(busy)

            Text("If the last person in the bet accepts now, it takes effect \(AgreementCopy.day(p.effectiveIfAgreedNow)).")
                .font(.caption)
                .foregroundStyle(.secondary)

            if social.isFake && !p.waitingNames.isEmpty {
                Button("Fake data: make the fake friends accept") {
                    Task { await social.fakeFriendsAccept(proposal.id) }
                }
                .font(.caption)
            }
            InlineError(message: error)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .confirmationDialog(p.declineLabel == "Withdraw" ? "Withdraw your proposal?" : "Decline this proposal?",
                            isPresented: $confirmingDecline, titleVisibility: .visible) {
            Button(p.declineLabel, role: .destructive) { act { await social.decline(proposal.id) } }
        } message: {
            Text("A declined proposal can never apply. Anyone can propose again.")
        }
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

/// Edit the Agreement text and send it as a proposal.
struct ProposeAgreementView: View {
    var current: String
    /// Nobody is in the bet yet: proposing posts it at once (from next Monday) and signs it.
    var isFirst: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var draft = AgreementDraft(text: "", original: "")
    @State private var didLoad = false
    @State private var error: String?
    @State private var sending = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 160)
                } header: {
                    Text("New agreement")
                } footer: {
                    HStack(alignment: .top) {
                        Text(isFirst
                             ? "Say what the stakes are: who pays, what, when. Nobody's in the bet yet, so it starts next Monday with you signed in; the others sign if they want in."
                             : "Say what the stakes are: who pays, what, when. Everyone in the bet must accept; any of them can decline.")
                        Spacer()
                        Text("\(draft.characterCount)/\(draft.limit)")
                            .monospacedDigit()
                            .foregroundStyle(draft.characterCount > draft.limit ? Color.red : Color.secondary)
                    }
                }
                Section {
                    Label(AgreementCopy.lockNote(now: .now, calendar: .current), systemImage: "lock.fill")
                        .font(.footnote)
                    InlineError(message: error ?? (draft.text.isEmpty ? nil : draft.error))
                }
            }
            .navigationTitle(isFirst ? "Propose an Agreement" : "Propose a change")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Propose") { propose() }.disabled(!draft.canPropose || sending)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                draft = AgreementDraft(text: current, original: current)
            }
            .onChange(of: draft.text) { _, _ in error = nil }
        }
    }

    private func propose() {
        let text = draft.text
        sending = true
        Task {
            let message = await SocialModel.shared.proposeAgreement(text)
            sending = false
            if let message {
                error = message
                Haptics.warning()
            } else {
                Haptics.success()
                dismiss()
            }
        }
    }
}
