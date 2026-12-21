import SwiftUI
import ClassDomain

/// One of my sessions: status with an honest explanation, minutes present vs scheduled, and
/// (for an Unverified session) a way to resolve it.
struct SessionDetailView: View {
    let sessionID: String

    @State private var note = ""
    @State private var claimedMinutes = 0
    @State private var didPrefill = false
    @State private var savedMessage = ""

    private var model: AppDataModel { AppDataModel.shared }

    var body: some View {
        Group {
            if let s = model.session(id: sessionID) {
                content(s, now: .now)
            } else {
                ContentUnavailableView("Session not found", systemImage: "calendar.badge.exclamationmark",
                                       description: Text("It may have been removed when the data source changed."))
            }
        }
        .navigationTitle("Session")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ s: SessionSummary, now: Date) -> some View {
        let effective = s.effectiveStatus(at: now)
        let pending = s.isPending(at: now)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.classLabel).font(.title2.bold())
                    Text(s.scheduledStart.formatted(date: .complete, time: .omitted))
                        .foregroundStyle(.secondary)
                    Text("\(s.scheduledStart.formatted(date: .omitted, time: .shortened)) – \(s.scheduledEnd.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.secondary)
                    HStack {
                        StatusChip(status: effective, pending: pending)
                        if s.isTest { Text("Test class").font(.caption).foregroundStyle(.secondary) }
                        if s.isCancelled { Text("Cancelled").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("What this means") {
                Text(SessionExplanation.text(for: s, at: now))
                if pending {
                    LabeledContent("Resolve by", value: s.unverifiedDeadline.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.orange)
                }
            }

            Section("Time") {
                LabeledContent("Present", value: "\(s.minutesPresent) min")
                LabeledContent("Scheduled", value: "\(s.scheduledMinutes) min")
                LabeledContent("Presence", value: "\(Int(s.presencePercent.rounded())) %")
                LabeledContent("Counts as", value: countsAs(s, now: now))
            }

            if s.status == .unverified && !s.isCancelled && now < s.unverifiedDeadline {
                resolveSection(s)
            }

            if let photo = s.photoID {
                Section("Photo") {
                    LabeledContent("Photo id", value: photo)
                }
            }
        }
        .onAppear { prefill(s) }
    }

    @ViewBuilder
    private func resolveSection(_ s: SessionSummary) -> some View {
        Section {
            TextField("What happened? (e.g. phone died, I was there)", text: $note, axis: .vertical)
                .lineLimit(2...5)
            Stepper("I was there \(claimedMinutes) of \(s.scheduledMinutes) min",
                    value: $claimedMinutes, in: 0...max(0, s.scheduledMinutes), step: 5)
            Button(s.isResolved ? "Update resolution" : "Resolve with this note") {
                ResolutionStore.shared.resolve(s.id, note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                                               claimedMinutes: claimedMinutes)
                TrackingLog.write("session.resolve", ["id": s.id, "minutes": claimedMinutes])
                model.reload()
                savedMessage = "Saved. It now counts with \(claimedMinutes) min."
            }
            .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            // In-app camera only. The gate opens only inside the class region during class, and its
            // caption explains why when it is locked. A photo alone resolves the session.
            CheckInButton(occurrenceID: s.id) { photo in
                ResolutionStore.shared.attachPhoto(photo.id, to: s.id)
                AppDataModel.shared.reload()
                savedMessage = "Photo saved. This class is resolved."
            }

            if !savedMessage.isEmpty {
                Text(savedMessage).font(.footnote).foregroundStyle(.green)
            }
        } header: {
            Text("Resolve")
        } footer: {
            Text("Your note and minutes are shown to your circle as self-reported. Attended needs at least half the class.")
        }
    }

    private func countsAs(_ s: SessionSummary, now: Date) -> String {
        switch s.scoringState(at: now) {
        case .cancelled: return "Not counted (cancelled)"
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
        claimedMinutes = saved?.claimedMinutes ?? s.scheduledMinutes
    }
}
