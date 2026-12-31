import SwiftUI
import SwiftData
import ClassDomain
import ClassSync

/// What opens under a class on Me when I tap it. One kind of card for every class: which one and when, how it
/// stands, and what I can still do. The choices for one that's coming (`04-class-not-on.jpg`), what became of one
/// that's over or off, and in apricot, because it waits for me, "Were you there?" (`07-were-you-there-1.jpg`).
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
        case .photo, .went, .missed, .off, .noResult:
            SettledCard(item: item, pointer: pointer, now: now, openPhotos: openPhotos, tellCrews: tellCrews)
        case .upcoming:
            ChoicesCard(item: item, pointer: pointer, now: now, tellCrews: tellCrews)
        }
    }
}

private extension CalendarClass {
    /// To tell my Crews it's cancelled.
    var cancellation: CancellationRequest {
        CancellationRequest(sessionID: id, classID: classID, classLabel: label, scheduledStart: start, scheduledEnd: end)
    }

    /// "BIO, Monday"; with `times` under it.
    func heading(now: Date) -> String {
        "\(shortLabel), \(Calendar.current.isDate(start, inSameDayAs: now) ? "today" : CrewCopy.weekday(start))"
    }

    /// "9:00 – 9:50". Only the start for a photo whose class is gone: nobody knows its end.
    var times: String {
        end > start ? "\(CrewCopy.time(start)) – \(CrewCopy.time(end))" : CrewCopy.time(start)
    }
}

/// A note that counts a class, written on its card.
private struct NoteField: View {
    @Binding var note: String
    var focus: FocusState<Bool>.Binding
    /// The words, the border and the button: what's readable on the card.
    var ink: Color
    /// The words on the button.
    var paper: Color
    var soft: Color
    var button: String
    var save: () -> Void

    private var isEmpty: Bool { note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            TextField("", text: $note, prompt: Text("Phone died, I was there").foregroundStyle(soft), axis: .vertical)
                .font(.figtree(size: 16, relativeTo: .callout))
                .foregroundStyle(ink)
                .tint(ink)
                .lineLimit(1...4)
                .focused(focus)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: 54)
                .overlay(RoundedRectangle(cornerRadius: 27, style: .continuous).strokeBorder(ink, lineWidth: 2))
                .accessibilityLabel("Your note")
            Button(button, action: save)
                .buttonStyle(PillButtonStyle(fill: ink, text: paper, off: soft))
                .disabled(isEmpty)
        }
        .padding(.top, 16)
    }

    /// False: it's too late to answer.
    @MainActor
    static func save(_ note: String, for item: CalendarClass) -> Bool {
        guard ResolutionStore.shared.resolve(item.id, note: note.trimmingCharacters(in: .whitespacesAndNewlines), classEnd: item.end)
        else { return false }
        // Just over, and its result isn't made yet: the note needs one to settle.
        if AppDataModel.shared.session(id: item.id) == nil {
            ResultBackfill.run()
            if !DataFlags.useFakeData { ResultBackfill.makeResult(forAnswered: item.id, start: item.start, end: item.end) }
        }
        TrackingLog.write("session.resolve", ["id": item.id])
        AppDataModel.shared.reload()
        return true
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
                Text(item.heading(now: now))
                    .titleFont(size: 23, relativeTo: .title2)
                    .foregroundStyle(InverseCard.text)
                Text(item.times)
                    .font(.figtree(.subheadline))
                    .foregroundStyle(InverseCard.soft)
                    .padding(.top, 2)
                Text("What’s happening?")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(InverseCard.text)
                    .padding(.top, 4)
                VStack(spacing: 8) {
                    if item.end > now {
                        Button("It’s not on this week", action: markOff)
                            .buttonStyle(PillButtonStyle(fill: InverseCard.text, text: InverseCard.fill))
                            .whileSending(busy)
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

// MARK: - Over, or off

/// A class that needs nothing from me: how it went and why, its photo, and what can still be changed. One that's off
/// has Undo until it's over; one that was cancelled says how the vote stands.
private struct SettledCard: View {
    var item: CalendarClass
    var pointer: CGFloat?
    var now: Date
    var openPhotos: () -> Void
    var tellCrews: (CancellationRequest) -> Void

    @State private var busy = false
    @State private var error: String?
    /// While I change the note that counted it.
    @State private var isWriting = false
    @State private var note = ""
    @FocusState private var focused: Bool
    /// Minutes only come from location: without it there are none to show.
    @AppStorage(LocationSetting.key, store: AppGroup.defaults) private var locationOn = false

    private var session: SessionSummary? { AppDataModel.shared.session(id: item.id) }

    var body: some View {
        SpeechCard(fill: InverseCard.fill, pointer: pointer) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.heading(now: now))
                    .titleFont(size: 23, relativeTo: .title2)
                    .foregroundStyle(InverseCard.text)
                Text(item.times)
                    .font(.figtree(.subheadline))
                    .foregroundStyle(InverseCard.soft)
                    .padding(.top, 2)
                photo
                Text(state)
                    .font(.figtree(size: 16, .bold, relativeTo: .callout))
                    .foregroundStyle(InverseCard.text)
                    .padding(.top, 12)
                Text(explanation)
                    .font(.figtree(.subheadline))
                    .foregroundStyle(InverseCard.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                if let myReason {
                    Text("You wrote: \(CrewCopy.quoted(myReason))")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(InverseCard.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                // `SessionExplanation` already names the minutes of a class nobody answered for.
                if locationOn, item.mark != .off, let session, !(item.mark == .missed && session.status == .unverified) {
                    Text("\(session.minutesPresent) of \(session.scheduledMinutes) minutes measured")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(InverseCard.soft)
                        .padding(.top, 2)
                }
                if isWriting {
                    NoteField(note: $note, focus: $focused, ink: InverseCard.text, paper: InverseCard.fill, soft: InverseCard.soft,
                              button: "Save the note", save: save)
                } else {
                    choices
                }
                if let error {
                    Text(error).font(.figtree(.footnote)).foregroundStyle(InverseCard.link).padding(.top, 12)
                }
            }
        }
    }

    /// The photo itself, as wide as the card: one tap opens it, or all of them.
    @ViewBuilder
    private var photo: some View {
        if let id = item.photoID ?? item.photoIDs.first {
            let count = item.photoIDs.count
            Button(action: openPhotos) {
                MyPhotoView(photoID: id, label: item.label)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .overlay(alignment: .bottomTrailing) {
                        if count > 1 {
                            Text("\(count) photos")
                                .font(.figtree(.footnote, .bold))
                                .foregroundStyle(InverseCard.text)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(InverseCard.fill, in: Capsule())
                                .padding(10)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(count > 1 ? "Your \(count) photos" : "Your photo")
            .accessibilityHint("Opens full screen")
            .accessibilityIdentifier("me.class.photo")
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var choices: some View {
        let canUndo = item.mark == .off && !item.isCancelled && NotOnThisWeek.canChange(item.end, at: now)
        let canPost = item.mark != .noResult && PostCancellationView.canPost(item.cancellation, now: now)
        let canPhotograph = item.mark == .went && item.photoIDs.isEmpty && CheckInStatus.current(occurrenceID: item.id).isOpen
        if canUndo || canPost || canPhotograph || canChangeNote {
            VStack(spacing: 8) {
                if canUndo {
                    Button("Undo", action: undo)
                        .buttonStyle(PillButtonStyle(fill: InverseCard.button, text: InverseCard.text))
                        .accessibilityHint("It’s on this week after all")
                        .whileSending(busy)
                }
                if canPhotograph { plain("Take the photo now") { PhotoRouter.shared.show(occurrenceID: item.id) } }
                if canChangeNote { plain("Change the note", action: write) }
                if canPost {
                    // Cancelled already: one of my Crews didn't get it.
                    plain(item.mark == .off && item.isCancelled
                          ? "Tell \(CancellationPosting.list(PostCancellationView.crewsWithout(item.cancellation))) too"
                          : "The class was cancelled") { tellCrews(item.cancellation) }
                }
            }
            .padding(.top, 16)
        }
    }

    private func plain(_ text: String, action: @escaping () -> Void) -> some View {
        Button(text, action: action)
            .buttonStyle(PillButtonStyle(fill: .clear, text: InverseCard.text, height: 44))
    }

    /// A note counted it, and it isn't too late for another one.
    private var canChangeNote: Bool {
        guard item.mark == .went, let session else { return false }
        return session.status == .unverified && session.isResolved && now < session.unverifiedDeadline
    }

    private func write() {
        note = ResolutionStore.shared.get(item.id)?.note ?? session?.resolutionNote ?? ""
        isWriting = true
        focused = true
    }

    private func save() {
        guard NoteField.save(note, for: item) else {
            error = "It’s too late to change it: that was possible until 24 hours after class."
            isWriting = false
            return
        }
        error = nil
        isWriting = false
        Feedback.shared.done("Note changed")
    }

    private func undo() {
        busy = true
        Haptics.tap()
        Task {
            error = await NotOnThisWeekStore.set(false, for: item.id)
            busy = false
            if error == nil { Feedback.shared.done("\(item.shortLabel) is back on") } else { Haptics.warning() }
        }
    }

    private var state: String {
        switch item.mark {
        case .photo, .went: return "You went"
        case .missed: return "You missed it"
        case .noResult: return "It isn’t counted"
        default: return "It \(item.end > now ? "is" : "was") \(item.isCancelled ? "cancelled" : "off")"
        }
    }

    private var explanation: String {
        switch item.mark {
        case .photo, .went, .missed: return [howItWent, votedDown].compactMap { $0 }.joined(separator: " ")
        default: return whyNot
        }
    }

    private var howItWent: String {
        if item.classID.isEmpty { return "The class isn’t in your timetable any more. The photo is still yours." }
        // A photo of a class that's still on has no result to explain yet.
        if let session, item.mark != .photo || session.hasClassPhoto { return SessionExplanation.text(for: session, at: now) }
        switch item.mark {
        case .photo: return "Your photo counts it."
        case .went: return "It counts."
        default:
            if ResolutionStore.shared.get(item.id)?.missed == true {
                return "You said you missed this class, so it counts as Missed. Nothing is posted to your Crew: only your percentage counts it."
            }
            let deadline = item.end.addingTimeInterval(Attendance.unverifiedDeadline).formatted(date: .abbreviated, time: .shortened)
            return "There was no photo, and no answer by \(deadline), 24 hours after class. So it counts as Missed. Nothing is posted to your Crew: only your percentage counts it."
        }
    }

    /// What I wrote when I said it was cancelled, in the Crew on screen or else in the first that has it.
    private var myReason: String? {
        let social = SocialModel.shared
        guard let me = CrewScreens.myID else { return nil }
        let mine = social.myCancellation(sessionID: item.id) ?? social.crewChoices.lazy.compactMap { crew in
            social.crewSnapshots[crew.groupID]?.cancellations.first { $0.posterID == me && $0.sessionID == item.id }
        }.first
        return mine?.note.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// I said it was cancelled, and my Crew didn't agree.
    private var votedDown: String? {
        let social = SocialModel.shared
        guard let c = social.myCancellation(sessionID: item.id),
              let status = social.snapshot?.cancellationStatus(c, at: now) else { return nil }
        let p = CancellationPresentation(c, status: status, me: CrewScreens.myID, names: social.names, now: now)
        return "\(p.statusTitle). \(p.statusDetail)"
    }

    private var whyNot: String {
        switch item.missing {
        case .unreadable: return "Its saved result can’t be read, so it isn’t counted here. Your Crew keeps what it already had."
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
    private var deadline: String {
        item.end.addingTimeInterval(Attendance.unverifiedDeadline).formatted(.dateTime.weekday(.wide).hour().minute())
    }

    var body: some View {
        SpeechCard(fill: Theme.accent, pointer: pointer) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).titleFont(size: 23, relativeTo: .title2)
                Text("\(CrewCopy.weekday(item.start)), \(item.times)")
                    .font(.figtree(.subheadline, .semibold))
                    .padding(.top, 2)
                Text(explanation)
                    .font(.figtree(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                switch step {
                case .ask: buttons
                case .note:
                    NoteField(note: $note, focus: $focused, ink: Theme.onAccent, paper: cream, soft: Theme.onAccent.opacity(0.85),
                              button: "Count it", save: save)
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
        case .ask where isLost: return "Its saved result can’t be read. If you went, say so by \(deadline). After that your Crew keeps what it already had."
        case .missed where isLost: return "Nothing is posted. Your Crew keeps what it already had."
        case .late where isLost: return "That was possible until \(deadline). Your Crew keeps what it already had."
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
        guard NoteField.save(note, for: item) else {
            step = .late
            return
        }
        Feedback.shared.done("\(item.shortLabel) counts")
        close()
    }
}
