import SwiftUI
import SwiftData
import ClassDomain
import ClassSync

/// What opens under my week when I tap a class that isn't settled: the choices for one that's coming
/// (`04-class-not-on.jpg`), Undo for one that's off, and "Were you there?" for an unsure one
/// (`07-were-you-there-1.jpg`).
struct ClassCard: View {
    var item: CalendarClass
    /// The middle of the class's column, 0…1.
    var pointer: CGFloat?
    var now: Date
    var close: () -> Void
    /// Shows the photos I took in it.
    var openPhotos: () -> Void = {}
    /// Opens "The class is cancelled". Not from this card: it becomes another one as soon as the first Crew
    /// has it, and the sheet would go with it.
    var tellCrews: (CancellationRequest) -> Void = { _ in }

    var body: some View {
        switch item.mark {
        case .unsure:
            UnsureCard(item: item, pointer: pointer, now: now, close: close, tellCrews: tellCrews)
        case .off, .noResult:
            QuietNote(item: item, now: now, openPhotos: openPhotos, tellCrews: tellCrews)
        default:
            ChoicesCard(item: item, pointer: pointer, now: now, tellCrews: tellCrews)
        }
    }
}

private extension CalendarClass {
    /// To tell my Crews it's cancelled.
    var cancellation: CancellationRequest {
        CancellationRequest(sessionID: id, classID: classID, classLabel: label, scheduledStart: start, scheduledEnd: end)
    }
}

// MARK: - A class that's coming

private struct ChoicesCard: View {
    var item: CalendarClass
    var pointer: CGFloat?
    var now: Date
    var tellCrews: (CancellationRequest) -> Void

    @State private var busy = false
    @State private var error: String?
    @State private var editing: EditedClass?

    /// A class of my real timetable, for the editor.
    private struct EditedClass: Identifiable {
        var id: String { entry.classID }
        var entry: TimetableClass
    }

    var body: some View {
        SpeechCard(fill: InverseCard.fill, pointer: pointer) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(item.shortLabel), \(when) at \(CrewCopy.time(item.start))")
                    .titleFont(size: 23, relativeTo: .title2)
                    .foregroundStyle(InverseCard.text)
                Text("What’s happening?")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(InverseCard.text)
                    .padding(.top, 4)
                VStack(spacing: 8) {
                    if item.end > now {
                        Button("It’s not on this week", action: markOff)
                            .buttonStyle(PillButtonStyle(fill: InverseCard.text, text: InverseCard.fill))
                            .disabled(busy)
                            .opacity(busy ? 0.45 : 1)
                    }
                    if PostCancellationView.canPost(item.cancellation, now: now) {
                        Button("The class \(item.end > now ? "is" : "was") cancelled") { tellCrews(item.cancellation) }
                            .buttonStyle(PillButtonStyle(fill: .clear, text: InverseCard.text, height: 44))
                            .padding(.bottom, -8)
                    }
                    Button("Change the time", action: changeTime)
                        .buttonStyle(PillButtonStyle(fill: .clear, text: InverseCard.text, height: 44))
                }
                .padding(.top, 16)
                .padding(.bottom, -8)
                if let error {
                    Text(error).font(.figtree(.footnote)).foregroundStyle(InverseCard.link).padding(.top, 12)
                }
            }
        }
        .sheet(item: $editing) { edited in
            TimetableGate {
                NavigationStack {
                    ClassEditorView(existing: edited.entry)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = nil } }
                        }
                }
            }
        }
    }

    private var when: String {
        Calendar.current.isDate(item.start, inSameDayAs: now) ? "today" : CrewCopy.weekday(item.start)
    }

    private func markOff() {
        busy = true
        Haptics.tap()
        Task {
            error = await NotOnThisWeekStore.set(true, for: item.id)
            busy = false
            if error == nil { Feedback.shared.done("\(item.shortLabel) is off this week") } else { Haptics.warning() }
        }
    }

    /// The timetable's own editor. Made-up and test classes aren't in the timetable.
    private func changeTime() {
        if !DataFlags.useFakeData, !TimetableStore.shared.retry() {
            error = "Your timetable can’t be opened right now. Try again in a moment."
            return
        }
        let classes = (try? TimetableStore.container?.mainContext.fetch(FetchDescriptor<TimetableClass>())) ?? []
        if !DataFlags.useFakeData, let found = classes.first(where: { $0.classID == item.classID }) {
            error = nil
            editing = EditedClass(entry: found)
        } else {
            error = DataFlags.useFakeData ? "This is a made-up class. For your own, tap the button at the top right, then Timetable."
                : "This class isn’t in your timetable. To change a test class, tap the button at the top right, then “Test classes and today’s records”."
        }
    }
}

// MARK: - Off

/// A class that doesn't count, and why: "Friday’s BIO is off" with Undo until it's over, one that was
/// cancelled with how the vote stands, or one from before it was in my timetable.
private struct QuietNote: View {
    var item: CalendarClass
    var now: Date
    var openPhotos: () -> Void
    var tellCrews: (CancellationRequest) -> Void

    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(CrewCopy.weekday(item.start))’s \(item.shortLabel) \(state)")
                .titleFont(size: 23, relativeTo: .title2)
                .foregroundStyle(Theme.ink)
            Text(explanation)
                .font(.figtree(size: 16, relativeTo: .callout))
                .foregroundStyle(Theme.inkMute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if !item.photoIDs.isEmpty {
                link(item.photoIDs.count == 1 ? "See your photo" : "See your \(item.photoIDs.count) photos", action: openPhotos)
            }
            // One of my Crews didn't get it.
            if item.mark == .off, item.isCancelled, PostCancellationView.canPost(item.cancellation, now: now) {
                link("Tell \(CancellationPosting.list(PostCancellationView.crewsWithout(item.cancellation))) too") {
                    tellCrews(item.cancellation)
                }
            }
            if item.mark == .off, !item.isCancelled, NotOnThisWeek.canChange(item.end, at: now) {
                link("Undo") {
                    busy = true
                    Haptics.tap()
                    Task {
                        error = await NotOnThisWeekStore.set(false, for: item.id)
                        busy = false
                        if error == nil { Feedback.shared.done("\(item.shortLabel) is back on") } else { Haptics.warning() }
                    }
                }
                .disabled(busy)
                .opacity(busy ? 0.45 : 1)
            }
            InlineError(message: error)
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func link(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.figtree(size: 16, .bold, relativeTo: .callout))
                .foregroundStyle(Theme.accentLine)
                .multilineTextAlignment(.leading)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .padding(.top, 6)
    }

    private var state: String {
        if item.mark == .noResult { return "isn’t counted" }
        return "\(item.end > now ? "is" : "was") \(item.isCancelled ? "cancelled" : "off")"
    }

    private var explanation: String {
        switch item.missing {
        case .unreadable: return "Its saved result can’t be read, so it isn’t counted here. The board keeps what it already had."
        case .notLoaded: return "Its result isn’t loaded yet. Until then it doesn’t count for or against you."
        case .unfinished: return "The app stopped before it knew how it went, so it doesn’t count for or against you."
        case nil: break
        }
        if item.mark == .noResult {
            return "It was over before it was in your timetable, so it doesn’t count for or against you."
        }
        let social = SocialModel.shared
        let crews = social.crewChoices.count
        let counts = item.end > now ? "It won’t count for or against you." : "It didn’t count for or against you."
        guard item.isCancelled else {
            return crews == 0 ? counts : "\(counts) \(CrewCopy.yourCrews(crews)) can see you changed it."
        }
        // How it stands in the Crew on screen, whose board my week follows.
        guard let c = social.myCancellation(sessionID: item.id),
              let status = social.snapshot?.cancellationStatus(c, at: now) else { return counts }
        let p = CancellationPresentation(c, status: status, me: CrewScreens.myID, names: social.names, now: now)
        return "\(counts) \(p.statusTitle). \(p.statusDetail)"
    }
}

// MARK: - Were you there?

/// An unsure class: a note settles it (or a photo, while the camera is still open for it). Friends
/// confirming comes with stage 6.
private struct UnsureCard: View {
    var item: CalendarClass
    var pointer: CGFloat?
    var now: Date
    var close: () -> Void
    var tellCrews: (CancellationRequest) -> Void

    private enum Step { case ask, note, missed, late }

    @State private var step: Step = .ask
    @State private var note = ""
    @FocusState private var focused: Bool

    private var cream: Color { Color(uiColor: UIColor(hex: ThemeToken.background.hex.light)) }
    private var trimmed: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var deadline: String {
        item.end.addingTimeInterval(Attendance.unverifiedDeadline).formatted(.dateTime.weekday(.wide).hour().minute())
    }

    var body: some View {
        SpeechCard(fill: Theme.accent, pointer: pointer) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).titleFont(size: 23, relativeTo: .title2)
                Text(explanation)
                    .font(.figtree(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                switch step {
                case .ask: buttons
                case .note: noteField
                case .missed:
                    VStack(spacing: 8) {
                        Button("I was there after all") { step = .note }
                            .buttonStyle(PillButtonStyle(fill: .clear, text: Theme.onAccent, border: Theme.onAccent))
                        cancelledButton
                    }
                    .padding(.top, 16)
                case .late: EmptyView()
                }
            }
            .foregroundStyle(Theme.onAccent)
        }
        .onAppear { if ResolutionStore.shared.get(item.id)?.missed == true { step = .missed } }
    }

    private var title: String {
        switch step {
        case .ask: return "Were you in \(item.shortLabel)?"
        case .note: return "What happened?"
        case .missed: return "OK, next one"
        case .late: return "Too late to answer"
        }
    }

    /// It had a result, and that can't be read any more.
    private var isLost: Bool { item.missing == .unreadable }

    private var explanation: String {
        switch step {
        case .ask where isLost: return "Its saved result can’t be read. If you went, say so by \(deadline). After that the board keeps what it already had."
        case .missed where isLost: return "Nothing is posted. The board keeps what it already had."
        case .late where isLost: return "That was possible until \(deadline). The board keeps what it already had."
        case .ask: return "There’s no photo from \(CrewCopy.weekday(item.start))’s class. Without an answer by \(deadline), it counts as missed."
        case .note:
            let crews = SocialModel.shared.crewChoices.count
            return crews == 0 ? "A short note counts it." : "A short note counts it. \(CrewCopy.yourCrews(crews)) can read it."
        case .missed: return "It counts as missed from \(deadline). Nothing is posted."
        case .late: return "That was possible until \(deadline). It counts as missed."
        }
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button("I was there") {
                    step = .note
                    focused = true
                }
                .buttonStyle(PillButtonStyle(fill: Theme.onAccent, text: cream))
                Button("I missed it", action: saveMissed)
                    .buttonStyle(PillButtonStyle(fill: .clear, text: Theme.onAccent, border: Theme.onAccent))
            }
            if CheckInStatus.current(occurrenceID: item.id).isOpen {
                Button("Take the photo now") { PhotoRouter.shared.show(occurrenceID: item.id) }
                    .buttonStyle(PillButtonStyle(fill: .clear, text: Theme.onAccent, height: 44))
            }
            cancelledButton
        }
        .padding(.top, 16)
    }

    @ViewBuilder
    private var cancelledButton: some View {
        if PostCancellationView.canPost(item.cancellation, now: now) {
            Button("The class was cancelled") { tellCrews(item.cancellation) }
                .buttonStyle(PillButtonStyle(fill: .clear, text: Theme.onAccent, height: 44))
                .padding(.bottom, -8)
        }
    }

    private var noteField: some View {
        VStack(spacing: 8) {
            TextField("", text: $note, prompt: Text("Phone died, I was there").foregroundStyle(Theme.onAccent.opacity(0.7)), axis: .vertical)
                .font(.figtree(size: 16, relativeTo: .callout))
                .foregroundStyle(Theme.onAccent)
                .tint(Theme.onAccent)
                .lineLimit(1...4)
                .focused($focused)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: 54)
                .overlay(RoundedRectangle(cornerRadius: 27, style: .continuous).strokeBorder(Theme.onAccent, lineWidth: 2))
                .accessibilityLabel("Your note")
            Button("Count it", action: save)
                .buttonStyle(PillButtonStyle(fill: Theme.onAccent, text: cream))
                .disabled(trimmed.isEmpty)
                .opacity(trimmed.isEmpty ? 0.45 : 1)
        }
        .padding(.top, 16)
    }

    /// Remembered, so nothing asks again. It scores like no answer.
    private func saveMissed() {
        guard ResolutionStore.shared.resolveMissed(item.id, classEnd: item.end) else {
            step = .late
            return
        }
        step = .missed
        ClassReminders.refresh()
    }

    private func save() {
        guard ResolutionStore.shared.resolve(item.id, note: trimmed, classEnd: item.end) else {
            step = .late
            return
        }
        // Just over, and its result isn't made yet: the note needs one to settle.
        if AppDataModel.shared.session(id: item.id) == nil {
            ResultBackfill.run()
            if !DataFlags.useFakeData { ResultBackfill.makeResult(forAnswered: item.id, start: item.start, end: item.end) }
        }
        TrackingLog.write("session.resolve", ["id": item.id])
        AppDataModel.shared.reload()
        Feedback.shared.done("\(item.shortLabel) counts")
        close()
    }
}
