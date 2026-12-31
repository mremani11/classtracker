import SwiftUI
import ClassDomain
import ClassSync

/// One of my sessions: status with an honest explanation, minutes present vs scheduled (only with
/// the Location setting on: minutes only come from location), and for an Unsure (`unverified`)
/// session the question "Were you there?" with a way to answer it.
struct SessionDetailView: View {
    let sessionID: String

    @State private var note = ""
    @State private var didPrefill = false
    @State private var savedMessage = ""
    @State private var postingCancellation = false
    @State private var offError: String?

    private var model: AppDataModel { AppDataModel.shared }
    /// Observed, so turning Settings → Location on or off redraws the screen.
    @AppStorage(LocationSetting.key, store: AppGroup.defaults) private var locationOn = false

    var body: some View {
        Group {
            if let s = model.session(id: sessionID) {
                content(s, now: .now)
            } else {
                ContentUnavailableView(model.results.isLoaded ? "Class not found" : "Not loaded yet",
                                       systemImage: "calendar.badge.exclamationmark", description: Text(whyNothing))
            }
        }
        .background(Theme.background)
        .navigationTitle("Class")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var whyNothing: String {
        guard model.results.isLoaded else { return "Your results are still being loaded. Try again in a moment." }
        return model.results.lostUntil == nil ? "There’s no result saved for it, or it was removed."
            : "Its saved result can’t be read, or it was removed."
    }

    @ViewBuilder
    private func content(_ s: SessionSummary, now: Date) -> some View {
        let pending = s.isPending(at: now)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.classLabel).font(.bricolage(.title2)).tracking(AppFont.titleTracking(.title2))
                    Text(s.scheduledStart.formatted(date: .complete, time: .omitted))
                        .foregroundStyle(Theme.inkMute)
                    Text("\(s.scheduledStart.formatted(date: .omitted, time: .shortened)) – \(s.scheduledEnd.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(Theme.inkMute)
                    HStack {
                        StatusChip(session: s, at: now)
                        if s.isTest { Text("Test class").font(.figtree(.caption)).foregroundStyle(Theme.inkMute) }
                        if s.isCancelled { Text("Cancelled").font(.figtree(.caption)).foregroundStyle(Theme.inkMute) }
                    }
                }
                .padding(.vertical, 4)
            }
            .cardRows()

            Section("What this means") {
                Text(SessionExplanation.text(for: s, at: now))
                if pending {
                    LabeledContent("Resolve by", value: s.unverifiedDeadline.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(Theme.accentLine)
                }
            }
            .cardRows()

            Section {
                if locationOn {
                    LabeledContent("In class", value: "\(s.minutesPresent) min")
                    LabeledContent("Class lasts", value: "\(s.scheduledMinutes) min")
                    LabeledContent("You were there for", value: "\(Int(s.presencePercent.rounded()))%")
                }
                LabeledContent("Counts as", value: countsAs(s, now: now))
                if !s.notOnThisWeek { LabeledContent("Proof", value: proofText(s)) }
            } header: {
                Text(locationOn ? "Time" : "How it counts")
            } footer: {
                if locationOn {
                    Text("Hours come only from minutes location measured. A photo or a note counts the class, not the minutes.")
                }
            }
            .cardRows()

            if s.notOnThisWeek {
                offSection(s, now: now)
            } else {
                if s.status == .unverified && !s.isCancelled && now < s.unverifiedDeadline {
                    resolveSection(s)
                }
                cancellationSection(s, now: now)
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear { prefill(s) }
        .sheet(isPresented: $postingCancellation) {
            PostCancellationView(request: CancellationRequest(session: s))
        }
    }

    /// A class marked "Not on this week": nothing is asked, and it can be put back until it's over.
    @ViewBuilder
    private func offSection(_ s: SessionSummary, now: Date) -> some View {
        if NotOnThisWeek.canChange(s.scheduledEnd, at: now) {
            Section {
                Button("Undo: it's on after all") {
                    Task { offError = await NotOnThisWeekStore.set(false, for: s.id) }
                }
                InlineError(message: offError)
            } footer: {
                Text("You can change this until the class ends.")
            }
            .cardRows()
        }
    }

    /// "Class was cancelled": post it to the circle, or see how my cancellation is doing.
    @ViewBuilder
    private func cancellationSection(_ s: SessionSummary, now: Date) -> some View {
        let social = SocialModel.shared
        if !social.crewChoices.isEmpty && !s.isTest && !social.staysHere(s.id) {
            Section {
                if let c = social.myCancellation(sessionID: s.id) {
                    CancellationCardContent(cancellation: c, now: now)
                }
                // Also when only some of my Crews got it.
                if PostCancellationView.canPost(CancellationRequest(session: s), now: now) {
                    Button { postingCancellation = true } label: {
                        Label("Class was cancelled", systemImage: "calendar.badge.minus")
                    }
                } else if social.myCancellation(sessionID: s.id) == nil {
                    Text("Too late to post a cancellation: it's possible until 24 h after the class ends.")
                        .foregroundStyle(Theme.inkMute)
                }
            } header: {
                Text("Cancelled?")
            } footer: {
                Text("A cancelled class doesn't count for or against you. It goes to all your Crews; they can challenge it for 48 h and vote it down.")
            }
            .cardRows()
        }
    }

    @ViewBuilder
    private func resolveSection(_ s: SessionSummary) -> some View {
        Section {
            TextField("What happened? (e.g. phone died, I was there)", text: $note, axis: .vertical)
                .lineLimit(2...5)
            Button(s.isResolved ? "Update note" : "I was there: save this note") {
                guard ResolutionStore.shared.resolve(s.id, note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                                                     classEnd: s.scheduledEnd) else {
                    savedMessage = "It’s too late to answer: that was possible until 24 h after class."
                    return
                }
                TrackingLog.write("session.resolve", ["id": s.id])
                model.reload()
                savedMessage = "Saved. This class counts as attended."
            }
            .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            // In-app camera only, and only during the class window (5 min before to 5 min after), so
            // after class this stays locked with its reason. A photo alone resolves the session.
            CheckInButton(occurrenceID: s.id) { photo in
                ResolutionStore.shared.attachPhoto(photo.id, to: s.id)
                AppDataModel.shared.reload()
                savedMessage = "Photo saved. This class is resolved."
            }

            if !savedMessage.isEmpty {
                Text(savedMessage).font(.figtree(.footnote)).foregroundStyle(Theme.accentLine)
            }
        } header: {
            Text("Were you there?")
        } footer: {
            Text("A note (or an in-class photo, during class) counts this class as attended.")
        }
        .cardRows()
    }

    private func proofText(_ s: SessionSummary) -> String {
        var parts: [String] = []
        if s.proof.contains(.location) { parts.append("Location") }
        if s.proof.contains(.photo) { parts.append("In-class photo") }
        if s.proof.contains(.note) { parts.append("Your note") }
        return parts.isEmpty ? "None" : parts.joined(separator: " + ")
    }

    private func countsAs(_ s: SessionSummary, now: Date) -> String {
        switch s.scoringState(at: now) {
        case .cancelled: return s.notOnThisWeek ? "Not counted (off this week)" : "Not counted (cancelled)"
        case .test: return "Not counted (test class)"
        case .pending: return "Not counted yet (pending)"
        case .counted(let attended): return attended ? "Attended" : "Not attended"
        }
    }

    private func prefill(_ s: SessionSummary) {
        guard !didPrefill else { return }
        didPrefill = true
        let saved = ResolutionStore.shared.get(s.id)
        note = saved?.note ?? s.resolutionNote ?? ""
    }
}
