import SwiftUI
import ClassDomain
import ClassSync

/// "Start or join a Crew" in the list of Crews (Home and Crew), and in Settings → More: the Crews I'm in (tap one to
/// show it), the one on screen's invite code, members, season and leave button, and the way into another Crew
/// (`JoinFlowView`, up to `CrewList.maxCrews`). My name and picture are in Settings → Name and picture.
struct CircleView: View {
    /// Made-up Crews to show here instead of mine, for the pictures of this page: that build has no Firebase
    /// (`UITestHooks`). Nil in the app.
    struct MadeUp {
        var crews: CrewList
        var members: [Member]
        /// I made these Crews.
        var myID: String
    }
    static var madeUp: MadeUp?

    private var provider: SyncProvider { SyncProvider.shared }
    private var crews: CrewList { Self.madeUp?.crews ?? provider.crews }
    private var status: SyncProvider.Status { Self.madeUp?.crews.selected.map { SyncProvider.Status.inCircle($0) } ?? provider.status }
    private var myID: String? { Self.madeUp?.myID ?? FirebaseIdentity.currentUID }

    @State private var members: [Member] = []
    /// Why they can't be shown.
    @State private var membersProblem: String?
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmLeave = false
    /// Who I'm about to take off the list.
    @State private var removing: Member?
    @State private var changingCode = false
    @State private var joining: Joining?
    /// The Crew I'm sending the invite of.
    @State private var inviting: CircleMembership?

    private struct Joining: Identifiable {
        let id = UUID()
        var way: JoinFlow.Way
    }

    var body: some View {
        Form {
            switch status {
            case .notSetUp:
                notSetUpSection
                CrewSeasonSection()
            case .notInCircle:
                joinSection
                CrewSeasonSection()
            case .inCircle(let membership):
                if crews.crews.count > 1 { crewsSection }
                circleSection(membership)
                membersSection
                CrewSeasonSection()
                leaveSection
                if crews.isFull { fullSection } else { joinSection }
            }

            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .accessibilityIdentifier("crews.error")
                        .foregroundStyle(Theme.accentLine)
                }
                .cardRows()
            }
        }
        .themedList()
        .navigationTitle("Your Crews")
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .fullScreenCover(item: $joining) { joining in
            JoinFlowView(joining.way) { self.joining = nil }
        }
        .background {
            Color.clear.sheet(item: $inviting) { crew in
                ShareSheet(text: CrewInvite.text(from: provider.displayName, crew: crew.groupName, code: crew.inviteCode)) { sent in
                    inviting = nil
                    if sent { InvitesSent.shared.mark(crew.groupID) }   // Home needn't ask for it
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        }
        .task(id: provider.membership?.groupID) {
            members = Self.madeUp?.members ?? []
            membersProblem = nil
            guard Self.madeUp == nil else { return }
            let id = provider.membership?.groupID
            guard let stream = provider.observeMembers(failed: { problem in
                if provider.membership?.groupID == id { membersProblem = problem.message }
            }) else { return }
            for await list in stream { members = list }
        }
        // Not a confirmation dialog: on iOS 26 that's a bubble without its Cancel button.
        .questions {
            $0
                .alert("Leave \(crews.selected?.groupName ?? "this Crew")?", isPresented: $confirmLeave) {
                    Button("Leave and delete my things", role: .destructive) { run { try await provider.leave(deletingMyThings: true) } }
                    Button("Leave, keep them there") { run { try await provider.leave() } }
                    Button("Stay", role: .cancel) {}
                } message: {
                    Text(CrewLeavingText.leave)
                }
                .alert("Remove \(removing?.displayName ?? "them")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                       presenting: removing) { member in
                    Button("Remove", role: .destructive) {
                        guard let id = provider.membership?.groupID else { return }
                        run { try await provider.remove(member.id, from: id) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text(CrewLeavingText.remove)
                }
                .alert("Change the invite code?", isPresented: $changingCode) {
                    Button("Change code") {
                        guard let id = provider.membership?.groupID else { return }
                        run { try await provider.changeCode(of: id) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(CrewLeavingText.changeCode)
                }
        }
    }

    // MARK: - Sections

    private var notSetUpSection: some View {
        Section {
            Label("Crews aren’t ready in this version", systemImage: "icloud.slash")
                .font(.figtree(.headline))
        } footer: {
            Text("Nothing leaves your phone, and the friends you see are made up. You can start or join a Crew in a later version.")
        }
        .cardRows()
    }

    private var joinSection: some View {
        Section {
            Button(CrewInvite.startCrew) { joining = Joining(way: .start) }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("crews.start")
            Button { joining = Joining(way: .code) } label: { QuietButtonLabel(title: CrewInvite.haveCode) }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("crews.haveCode")
        } header: {
            Text(crews.selected == nil ? "Join or start a Crew" : "Another Crew")
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func circleSection(_ m: CircleMembership) -> some View {
        Section {
            LabeledContent("Crew", value: m.groupName)
                .accessibilityIdentifier("crews.shown")
            VStack(alignment: .leading, spacing: 4) {
                Text("Invite code").font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                Text(InviteCode.display(m.inviteCode))
                    .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("crews.inviteCode")
            }
            .padding(.vertical, 4)
            Button { inviting = m } label: {
                Label("Share invite code", systemImage: "square.and.arrow.up")
            }
            if iMadeThisCrew {
                Button { changingCode = true } label: {
                    Label("Change invite code", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("crews.changeCode")
            }
        } footer: {
            Text("Anyone with this code can join, so only send it to the friends in the bet.")
        }
        .cardRows()
    }

    private var membersSection: some View {
        Section("Members (\(members.count))") {
            if members.isEmpty {
                Text(membersProblem ?? "Loading…").foregroundStyle(Theme.inkMute)
            }
            ForEach(members) { member in
                HStack {
                    MemberAvatar(memberID: member.id, name: member.displayName, size: 28)
                    Text(member.displayName)
                    if member.id == myID {
                        Text("you").font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    } else if iMadeThisCrew {
                        Spacer()
                        Button { removing = member } label: {
                            Text("Remove")
                                .font(.figtree(.subheadline))
                                .foregroundStyle(Theme.accentLine)
                                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                            .buttonStyle(.borderless)
                            .padding(.vertical, -8)   // 44 pt to tap in a row that stays as low as the others
                            .accessibilityLabel("Remove \(member.displayName)")
                            .accessibilityIdentifier("crews.remove")
                    }
                }
            }
        }
        .cardRows()
    }

    /// Only whoever made a Crew can take someone off its list or change its code; the rules check it too.
    private var iMadeThisCrew: Bool {
        if Self.madeUp != nil { return true }
        guard let group = SocialModel.shared.snapshot?.group, group.id == provider.membership?.groupID, let me = FirebaseIdentity.currentUID
        else { return false }
        return group.createdBy == me
    }

    private var leaveSection: some View {
        Section {
            Button("Leave this Crew", role: .destructive) { confirmLeave = true }
        }
        .cardRows()
    }

    /// Every Crew I'm in; tapping one shows it here, on the Board and in the bet.
    private var crewsSection: some View {
        Section {
            ForEach(crews.crews) { crew in
                Button {
                    provider.select(crew.groupID)
                } label: {
                    HStack {
                        Text(crew.groupName).foregroundStyle(Theme.ink)
                        Spacer()
                        if crew.groupID == crews.selectedID {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accentLine)
                                .accessibilityLabel("Shown")
                        }
                    }
                }
            }
        } header: {
            Text("Your Crews (\(crews.crews.count))")
        } footer: {
            Text("Tap a Crew to see its code and members here, and to show it on Crew and in the bet. Your classes count in every Crew; a photo goes only to the Crews you pick.")
        }
        .cardRows()
    }

    private var fullSection: some View {
        Section {
            Text(CrewError.limitReached(CrewList.maxCrews).message)
                .foregroundStyle(Theme.inkMute)
        }
        .cardRows()
    }

    // MARK: - Actions

    private func run(_ action: @escaping () async throws -> Void) {
        errorText = nil
        busy = true
        Task {
            do {
                try await action()
            } catch {
                errorText = SyncTrouble.message(for: error, what: "crews")
                TrackingLog.write("circle.error", ["err": "\(error)"])
            }
            busy = false
        }
    }
}
