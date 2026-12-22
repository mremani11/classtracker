import SwiftUI
import ClassDomain

/// Settings → Your circle: your name, create a circle (shows the invite code to share),
/// join one with a code, see who's in it, leave.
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
                    createSection
                    joinSection
                }
            case .inCircle(let membership):
                circleSection(membership)
                nameSection
                membersSection
                leaveSection
            }

            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.accentLine)
                }
                .cardRows()
            }
        }
        .themedList()
        .navigationTitle("Your circle")
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .onAppear { nameDraft = provider.displayName }
        .task(id: provider.membership?.groupID) {
            members = []
            guard let stream = provider.observeMembers() else { return }
            for await list in stream { members = list }
        }
        .confirmationDialog("Leave this circle?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { run { try await provider.leave() } }
        } message: {
            Text("Your friends stop seeing your classes. You can join again with the code.")
        }
    }

    private var hasName: Bool { !provider.displayName.isEmpty }

    // MARK: - Sections

    private var notSetUpSection: some View {
        Section {
            Label("Sync not set up", systemImage: "icloud.slash")
                .font(.figtree(.headline))
        } footer: {
            Text("This build has no Firebase settings, so nothing leaves your phone and your circle is made-up friends. Once the owner adds the settings (docs/firebase.md in the project) and installs a new build, you can create or join a circle here.")
        }
        .cardRows()
    }

    private var nameSection: some View {
        Section {
            TextField("Your name", text: $nameDraft)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(saveName)
            if nameDraft != provider.displayName {
                Button("Save name", action: saveName)
                    .disabled(CircleNames.displayName(nameDraft) == nil)
            }
        } header: {
            Text("Your name")
        } footer: {
            Text(hasName ? "What your friends see next to your classes." : "Pick the name your friends will see, then create or join a circle.")
        }
        .cardRows()
    }

    private var createSection: some View {
        Section {
            TextField("Circle name, e.g. Flat 4", text: $groupNameDraft)
                .textInputAutocapitalization(.words)
            Button("Create circle") {
                run { try await provider.create(groupName: groupNameDraft) }
            }
            .disabled(CircleNames.groupName(groupNameDraft) == nil)
        } header: {
            Text("Start a circle")
        } footer: {
            Text("You get a 6-character code to send to your friends.")
        }
        .cardRows()
    }

    private var joinSection: some View {
        Section {
            TextField("Code, e.g. ABC-DEF", text: $codeDraft)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            Button("Join circle") {
                run { try await provider.join(code: codeDraft) }
            }
            .disabled(InviteCode.normalize(codeDraft) == nil)
        } header: {
            Text("Join a friend's circle")
        }
        .cardRows()
    }

    private func circleSection(_ m: CircleMembership) -> some View {
        Section {
            LabeledContent("Circle", value: m.groupName)
            VStack(alignment: .leading, spacing: 4) {
                Text("Invite code").font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                Text(InviteCode.display(m.inviteCode))
                    .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 4)
            ShareLink(item: "Join my Tendance circle \"\(m.groupName)\": open Settings → Your circle and enter \(InviteCode.display(m.inviteCode))") {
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
            Button("Leave circle", role: .destructive) { confirmLeave = true }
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
