import SwiftUI
import ClassDomain
import ClassSync

/// My own cancellation on the class's page: the class, the note and where it stands. The Crew answers
/// on Home (`VoteCard`).
struct CancellationCardContent: View {
    let cancellation: Cancellation
    var now: Date

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        let status = social.snapshot?.cancellationStatus(cancellation, at: now) ?? .stands
        let p = CancellationPresentation(cancellation, status: status, me: social.me?.id, names: social.names, now: now)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(p.isMine ? "You said it was cancelled" : "\(social.name(cancellation.posterID)) said it was cancelled")
                    .font(.figtree(.headline))
                Text(classTime).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            }
            if let note = cancellation.note {
                QuoteBlock(text: note, tint: Theme.line)
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(p.statusTitle, systemImage: symbol(p.tone))
                    .font(.figtree(.subheadline, .bold))
                    .foregroundStyle(p.tone == .voting ? Theme.accentLine : Theme.inkSoft)
                Text(p.statusDetail).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            }
        }
    }

    private var classTime: String {
        let day = cancellation.scheduledStart.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        let start = cancellation.scheduledStart.formatted(date: .omitted, time: .shortened)
        let end = cancellation.scheduledEnd.formatted(date: .omitted, time: .shortened)
        return "\(day), \(start) – \(end)"
    }

    private func symbol(_ tone: CancellationPresentation.Tone) -> String {
        switch tone {
        case .open: return "hourglass"
        case .voting: return "person.3.fill"
        case .stands: return "checkmark.seal.fill"
        case .overturned: return "xmark.seal.fill"
        }
    }
}

// MARK: - Posting

/// "The class was cancelled": one of my classes, from a week ahead until 24 h after it ends, with an
/// optional note. It goes to every Crew I'm in that doesn't have it yet, and says so.
///
/// Present it from something that stays when the class changes: the Crew on screen has it at once, which
/// turns the class into one that's off, while another Crew can still fail many seconds later.
struct PostCancellationView: View {
    var request: CancellationRequest

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var error: String?
    @State private var posting = false
    /// The names of the Crews this goes to. They stay while it's being sent.
    @State private var crews: [String]

    @MainActor
    init(request: CancellationRequest) {
        self.request = request
        _crews = State(initialValue: Self.crewsWithout(request))
    }

    private var social: SocialModel { SocialModel.shared }

    /// The names of my Crews that don't have it yet, as far as this phone knows.
    @MainActor
    static func crewsWithout(_ request: CancellationRequest) -> [String] {
        let social = SocialModel.shared
        guard let me = CrewScreens.myID, !social.staysHere(request.sessionID) else { return [] }
        let missing = CancellationPosting.crewsWithout(sessionID: request.sessionID, by: me, crewIDs: social.crewChoices.map(\.groupID),
                                                       cancellations: social.crewSnapshots.mapValues(\.cancellations))
        return social.crewChoices.filter { missing.contains($0.groupID) }.map(\.groupName)
    }

    /// There's a Crew that doesn't have it yet, and it isn't too early or too late.
    @MainActor
    static func canPost(_ request: CancellationRequest, now: Date) -> Bool {
        guard !request.classID.isEmpty, !crewsWithout(request).isEmpty else { return false }
        return Cancellations.canPost(scheduledStart: request.scheduledStart, scheduledEnd: request.scheduledEnd, at: now)
    }

    private var isOver: Bool { request.scheduledEnd <= .now }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.classLabel).font(.figtree(.headline)).foregroundStyle(Theme.ink)
                        Text(request.scheduledStart.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))
                            .font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                    }
                    .accessibilityElement(children: .combine)
                    TextField("Note (optional): “Prof emailed”", text: $note)
                } footer: {
                    Text("Goes to \(CancellationPosting.list(crews)). \(CrewCopy.yourCrews(crews.count)) can vote. While it stands, the class doesn’t count for or against you.")
                }
                .cardRows()
                Section {
                    Button(action: post) {
                        HStack {
                            Spacer()
                            if posting { ProgressView() } else { Text(button(crews.count)).font(.figtree(.body, .bold)) }
                            Spacer()
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(posting)
                    InlineError(message: error)
                }
                .cardRows()
            }
            .themedList()
            .navigationTitle(isOver ? "Class was cancelled" : "Class is cancelled")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(error == nil ? "Cancel" : "Close") { dismiss() }.disabled(posting)
                }
            }
        }
        // It closes by itself, or says which Crew didn't get it.
        .interactiveDismissDisabled(posting)
    }

    private func button(_ crews: Int) -> String {
        if error != nil { return "Try again" }
        return crews == 1 ? "Tell your crew" : "Tell your crews"
    }

    private func post() {
        var request = self.request
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        request.note = trimmed.isEmpty ? nil : trimmed
        let ready = request
        posting = true
        error = nil
        Task {
            let message = await social.postCancellationEverywhere(ready)
            posting = false
            if let message {
                let left = Self.crewsWithout(ready)
                if !left.isEmpty { crews = left }
                withAnimation(.easeInOut(duration: 0.2)) { error = message }
                Haptics.warning()
            } else {
                Haptics.success()
                dismiss()
            }
        }
    }
}
