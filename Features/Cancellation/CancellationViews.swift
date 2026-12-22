import SwiftUI
import ClassDomain
import ClassSync

/// A cancellation in the feed (or on Session detail): the class, the note, where the challenge
/// stands, time left, the vote, the outcome, and the buttons I may use right now.
struct CancellationCardContent: View {
    let cancellation: Cancellation
    var now: Date

    @State private var error: String?
    @State private var challenging = false
    @State private var reason = ""
    @State private var busy = false

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        let status = social.snapshot?.cancellationStatus(cancellation, at: now) ?? .stands
        let p = CancellationPresentation(cancellation, status: status, me: social.me?.id,
                                         memberIDs: social.snapshot?.group.memberIDs ?? [],
                                         names: social.names, now: now)
        VStack(alignment: .leading, spacing: 12) {
            EventBlock(symbol: p.tone == .overturned ? "🧢" : "🚫", tint: Theme.raised,
                       title: "\(social.name(cancellation.posterID)) says \(cancellation.classLabel) was cancelled",
                       subtitle: classTime)
            if let note = cancellation.note {
                QuoteBlock(text: note, tint: Theme.line)
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(p.statusTitle, systemImage: symbol(p.tone))
                    .font(.figtree(.subheadline, .bold))
                    .foregroundStyle(color(p.tone))
                Text(p.statusDetail).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                if let reason = cancellation.challenge?.reason {
                    Text("Challenge: “\(reason)”").font(.figtree(.footnote)).italic()
                }
            }
            if let tally = p.tally, p.tone == .voting {
                VoteDots(tally: tally)
            }
            actions(p)
            InlineError(message: error)
        }
    }

    private var classTime: String {
        let day = cancellation.scheduledStart.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        let start = cancellation.scheduledStart.formatted(date: .omitted, time: .shortened)
        let end = cancellation.scheduledEnd.formatted(date: .omitted, time: .shortened)
        return "\(day), \(start) – \(end)"
    }

    @ViewBuilder
    private func actions(_ p: CancellationPresentation) -> some View {
        if p.actions.contains(.challenge) {
            if challenging {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Why? (optional, 10 words)", text: $reason)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Button("Send challenge") {
                            let text = reason
                            act { await social.challenge(cancellation.id, reason: text.isEmpty ? nil : text) }
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.ink)
                        Button("Never mind") { challenging = false }
                            .buttonStyle(.bordered)
                            .tint(Theme.inkMute)
                    }
                    Text("Your challenge counts as your vote to overturn. Everyone but the poster votes for 48 h; a majority overturns it, ties keep it.")
                        .font(.figtree(.caption))
                        .foregroundStyle(Theme.inkMute)
                }
            } else {
                Button { withAnimation(.snappy) { challenging = true } } label: {
                    Label("Challenge it", systemImage: "hand.raised.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.ink)
            }
        }
        if p.actions.contains(.voteKeep) {
            HStack(spacing: 8) {
                voteButton("It was cancelled", symbol: "checkmark", keep: true, mine: p.myVote == true, tint: Theme.ink)
                voteButton("Overturn", symbol: "xmark", keep: false, mine: p.myVote == false, tint: Theme.ink)
            }
            if p.myVote != nil {
                Text("You can change your vote until it's decided.").font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
            }
        }
    }

    private func voteButton(_ title: String, symbol: String, keep: Bool, mine: Bool, tint: Color) -> some View {
        Button {
            act { await social.vote(cancellation.id, keep: keep) }
        } label: {
            Label(title, systemImage: mine ? "\(symbol).circle.fill" : symbol)
                .font(.figtree(.subheadline, .semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(mine ? tint : .clear, lineWidth: 2))
        .disabled(busy)
    }

    private func act(_ action: @escaping () async -> String?) {
        busy = true
        Haptics.tap()
        Task {
            let message = await action()
            busy = false
            withAnimation { error = message }
            if message == nil {
                challenging = false
                Haptics.success()
            } else {
                Haptics.warning()
            }
        }
    }

    private func color(_ tone: CancellationPresentation.Tone) -> Color {
        switch tone {
        case .open: return Theme.inkSoft
        case .voting: return Theme.accentLine
        case .stands: return Theme.accentLine
        case .overturned: return Theme.inkMute
        }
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

/// One dot per eligible voter: dark grey = overturn, apricot = keep, faint = not voted yet.
private struct VoteDots: View {
    var tally: VoteTally

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(tally.eligible, 0), id: \.self) { i in
                Circle()
                    .fill(i < tally.overturn ? Theme.onMissed : (i < tally.overturn + tally.keep ? Theme.accent : Theme.raised))
                    .frame(width: 14, height: 14)
            }
            Spacer()
            Text("\(tally.overturnNeeded) to overturn").font(.figtree(.caption, .semibold)).foregroundStyle(Theme.inkMute)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tally.overturn) to overturn, \(tally.keep) to keep, \(tally.overturnNeeded) needed to overturn")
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
                        Text("While it stands, this class doesn't count for or against you. Anyone in your circle can challenge it for 48 h; then everyone but you votes, a majority overturns it, ties keep it.")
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
