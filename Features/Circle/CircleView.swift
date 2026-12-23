import SwiftUI
import ClassDomain
import ClassSync

/// Me → Settings → "Join or start a Crew", or one of my Crews: the Crews I'm in (tap one to show it), the one on screen's invite code,
/// members and leave button, my name and profile picture, and creating or joining another Crew
/// (up to `CrewList.maxCrews`).
struct CircleView: View {
    private var provider: SyncProvider { SyncProvider.shared }

    @State private var nameDraft = ""
    @State private var groupNameDraft = ""
    @State private var codeDraft = ""
    @State private var members: [Member] = []
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmLeave = false

    var body: some View {
        Form {
            switch provider.status {
            case .notSetUp:
                notSetUpSection
            case .notInCircle:
                nameSection
                if hasName {
                    pictureSection
                    createSection
                    joinSection
                }
            case .inCircle(let membership):
                if provider.crews.crews.count > 1 { crewsSection }
                circleSection(membership)
                membersSection
                leaveSection
                nameSection
                pictureSection
                if provider.crews.isFull {
                    fullSection
                } else {
                    createSection
                    joinSection
                }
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
        .onAppear { nameDraft = provider.displayName }
        .task(id: provider.membership?.groupID) {
            members = []
            guard let stream = provider.observeMembers() else { return }
            for await list in stream { members = list }
        }
        // Not a confirmation dialog: on iOS 26 that's a bubble without its Cancel button.
        .alert("Leave \(provider.membership?.groupName ?? "this Crew")?", isPresented: $confirmLeave) {
            Button("Leave", role: .destructive) { run { try await provider.leave() } }
            Button("Stay", role: .cancel) {}
        } message: {
            Text("Nothing is posted. This Crew stops seeing your classes; your other Crews don't change. You can join again with the code.")
        }
    }

    private var hasName: Bool { !provider.displayName.isEmpty }

    // MARK: - Sections

    private var notSetUpSection: some View {
        Section {
            Label("Sync not set up", systemImage: "icloud.slash")
                .font(.figtree(.headline))
        } footer: {
            Text("This build has no Firebase settings, so nothing leaves your phone and your Crew is made-up friends. Once the owner adds the settings (docs/firebase.md in the project) and installs a new build, you can create or join a Crew here.")
        }
        .cardRows()
    }

    private var nameSection: some View {
        Section {
            TextField("Your name", text: $nameDraft)
                .accessibilityIdentifier("crews.name")
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(saveName)
            if nameDraft != provider.displayName {
                Button(CrewInvite.saveName, action: saveName)
                    .accessibilityIdentifier("crews.saveName")
                    .disabled(CircleNames.displayName(nameDraft) == nil)
            }
        } header: {
            Text("Your name")
        } footer: {
            Text(hasName ? "What your friends see next to your classes, in every Crew." : "Pick the name your friends will see, then create or join a Crew.")
        }
        .cardRows()
    }

    private var createSection: some View {
        Section {
            TextField("Crew name, e.g. Flat 4", text: $groupNameDraft)
                .accessibilityIdentifier("crews.newCrewName")
                .textInputAutocapitalization(.words)
            Button("Create Crew") {
                run { try await provider.create(groupName: groupNameDraft) }
            }
            .accessibilityIdentifier("crews.create")
            .disabled(CircleNames.groupName(groupNameDraft) == nil)
        } header: {
            Text(provider.membership == nil ? "Start a Crew" : "Start another Crew")
        } footer: {
            Text("You get a 6-character code to send to your friends.")
        }
        .cardRows()
    }

    private var joinSection: some View {
        Section {
            TextField("Code, e.g. ABC-DEF", text: $codeDraft)
                .accessibilityIdentifier("crews.joinCode")
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            Button(CrewInvite.joinButton) {
                run { try await provider.join(code: codeDraft) }
            }
            .accessibilityIdentifier("crews.join")
            .disabled(InviteCode.normalize(codeDraft) == nil)
        } header: {
            Text(CrewInvite.joinSection)
        }
        .cardRows()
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
            ShareLink(item: CrewInvite.text(crew: m.groupName, code: m.inviteCode)) {
                Label("Share invite code", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Anyone with this code can join, so only send it to the friends in the bet.")
        }
        .cardRows()
    }

    private var membersSection: some View {
        Section("Members (\(members.count))") {
            if members.isEmpty {
                Text("Loading…").foregroundStyle(Theme.inkMute)
            }
            ForEach(members) { member in
                HStack {
                    MemberAvatar(memberID: member.id, name: member.displayName, size: 28)
                    Text(member.displayName)
                    if member.id == FirebaseIdentity.currentUID {
                        Text("you").font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    }
                }
            }
        }
        .cardRows()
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
            ForEach(provider.crews.crews) { crew in
                Button {
                    provider.select(crew.groupID)
                } label: {
                    HStack {
                        Text(crew.groupName).foregroundStyle(Theme.ink)
                        Spacer()
                        if crew.groupID == provider.crews.selectedID {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accentLine)
                                .accessibilityLabel("Shown")
                        }
                    }
                }
            }
        } header: {
            Text("Your Crews (\(provider.crews.crews.count))")
        } footer: {
            Text("Tap a Crew to see its code and members here, and to show it on the Board and in the bet. Your classes count in every Crew; a photo goes only to the Crews you pick.")
        }
        .cardRows()
    }

    private var pictureSection: some View {
        Section {
            ProfilePictureEditor()
        } header: {
            Text("Profile picture")
        } footer: {
            Text("Shown next to your name in every Crew. Without one, friends see a plain silhouette.")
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

    private func saveName() {
        guard nameDraft != provider.displayName else { return }
        run { try await provider.saveDisplayName(nameDraft) }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        errorText = nil
        busy = true
        Task {
            do {
                try await action()
                codeDraft = ""
                groupNameDraft = ""
                nameDraft = provider.displayName
            } catch {
                errorText = error.localizedDescription
                TrackingLog.write("circle.error", ["err": "\(error)"])
            }
            busy = false
        }
    }
}
