import SwiftUI
import ClassDomain
import ClassSync

/// The circle's stakes (free text) and its season, both changed the same way: anyone proposes,
/// it applies only when everyone accepts, and never mid-week (it takes effect the next Monday).
struct AgreementView: View {
    @State private var proposingAgreement = false
    @State private var proposingSeason = false

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            content(now: context.date)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("The Agreement")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $proposingAgreement) {
            ProposeAgreementView(current: social.settings(at: .now)?.agreement.text ?? "")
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
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    agreementHero(settings.agreement)
                    ForEach(settings.upcoming.filter { $0.subject == .agreement }) { p in
                        UpcomingCard(proposal: p)
                    }
                    ForEach(settings.open.filter { $0.subject == .agreement }) { p in
                        ProposalCard(proposal: p, now: now)
                    }
                    Button { proposingAgreement = true } label: {
                        Label("Propose a change", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.large)
                    LockNote(now: now)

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
                    Text("The season is a date range with its own leaderboard and title. Like the Agreement, it's a circle setting: everyone accepts, and it applies from the next Monday.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        } else {
            NoCircleView()
        }
    }

    private func agreementHero(_ agreement: Agreement) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("In force", systemImage: "signature")
                .font(.caption.weight(.heavy))
                .textCase(.uppercase)
                .foregroundStyle(.teal)
            Text(agreement.text)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(agreement.effectiveFrom.map { "Since \(AgreementCopy.day($0))" } ?? "The circle's starting agreement")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.teal.opacity(0.35)))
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

    var body: some View {
        Label(AgreementCopy.lockNote(now: now, calendar: .current), systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// Agreed by everyone, waiting for Monday.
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
        let p = ProposalPresentation(proposal, memberIDs: memberIDs, names: social.names, me: social.me?.id,
                                     now: now, calendar: .current)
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
                ForEach(memberIDs, id: \.self) { id in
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
                }
                if p.canDecline {
                    Button(role: .destructive) { confirmingDecline = true } label: {
                        Text(p.declineLabel).frame(maxWidth: p.canAccept ? .infinity : nil)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .disabled(busy)

            Text("If the last person accepts now, it takes effect \(AgreementCopy.day(p.effectiveIfAgreedNow)).")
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
                        Text("Say what the stakes are: who pays, what, when. Everyone must accept; anyone can decline.")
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
            .navigationTitle("Propose a change")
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
