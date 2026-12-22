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

/// "My class was cancelled": pick one of my sessions in the posting window (a week ahead until
/// 24 h after it ends) and add an optional note.
struct PostCancellationView: View {
    /// Pre-selected session (from Session detail). Nil = choose from the list.
    var preselected: CancellationRequest?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var note = ""
    @State private var error: String?
    @State private var posting = false

    private var social: SocialModel { SocialModel.shared }

    private var candidates: [CancellationRequest] {
        guard let me = social.me?.id else { return [] }
        var requests = CancellationCandidates.requests(from: Array(AppDataModel.shared.mySessions.values))
        if !social.isFake { requests += Self.upcoming() }
        if let preselected { requests.insert(preselected, at: 0) }
        return CancellationCandidates.eligible(sessions: requests, existing: social.snapshot?.cancellations ?? [],
                                               memberID: me, now: .now)
    }

    /// My timetable's next 7 days (live mode only; fake data has no timetable of mine).
    @MainActor
    private static func upcoming() -> [CancellationRequest] {
        TrackingEngine.shared.schedule.occurrences(from: .now, days: 7)
            .filter { !$0.meeting.isTest }
            .map { occ in
                CancellationRequest(sessionID: occ.id, classID: TimetableConversion.classID(fromMeetingID: occ.meeting.id),
                                    classLabel: occ.meeting.className, scheduledStart: occ.start, scheduledEnd: occ.end)
            }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !social.inGroup {
                    Section { Text(SocialErrorText.notInCircle) }
                    .cardRows()
                } else if candidates.isEmpty {
                    Section {
                        Text("No class you can cancel right now. You can post from a week before a class until 24 h after it ends.")
                            .foregroundStyle(Theme.inkMute)
                    }
                    .cardRows()
                } else {
                    Section("Which class?") {
                        ForEach(candidates, id: \.sessionID) { r in
                            Button { selectedID = r.sessionID } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.classLabel).font(.figtree(.headline)).foregroundStyle(Theme.ink)
                                        Text(r.scheduledStart.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))
                                            .font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                                    }
                                    Spacer()
                                    if selectedID == r.sessionID {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accentLine)
                                    }
                                }
                            }
                        }
                    }
                    .cardRows()
                    Section {
                        TextField("Note (optional): “Prof emailed”", text: $note)
                    } footer: {
                        Text("While it stands, this class doesn't count for or against you. Anyone in your Crew can challenge it for 48 h; then everyone but you votes, a majority overturns it, ties keep it.")
                    }
                    .cardRows()
                    Section {
                        Button(action: post) {
                            HStack {
                                Spacer()
                                if posting { ProgressView() } else { Text("Post cancellation").font(.figtree(.body, .bold)) }
                                Spacer()
                            }
                        }
                        .disabled(selected == nil || posting)
                        InlineError(message: error)
                    }
                    .cardRows()
                }
            }
            .themedList()
            .navigationTitle("Class cancelled")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear {
                if selectedID == nil { selectedID = preselected?.sessionID ?? candidates.first?.sessionID }
            }
        }
    }

    private var selected: CancellationRequest? { candidates.first { $0.sessionID == selectedID } }

    private func post() {
        guard var request = selected else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        request.note = trimmed.isEmpty ? nil : trimmed
        posting = true
        Task {
            let message = await social.postCancellation(request)
            posting = false
            if let message {
                withAnimation { error = message }
                Haptics.warning()
            } else {
                Haptics.success()
                AppDataModel.shared.reload()
                dismiss()
            }
        }
    }
}
