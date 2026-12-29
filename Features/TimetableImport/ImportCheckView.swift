import SwiftUI
import SwiftData
import UIKit
import ClassDomain

/// "We found 5 classes" (docs/design/screens/09-timetable-2-check.jpg): always shown before anything is
/// saved. Edit, remove or add; answer what couldn't be read; then "Looks right".
struct ImportCheckView: View {
    let result: TimetableImportResult
    /// The screenshot it was read from. Kept in memory while this screen is there, and nowhere else.
    var picture: UIImage?
    var onDone: () -> Void

    @Environment(\.modelContext) private var context
    @State private var review: ImportReview?
    /// As it was found, to know if there are answers to lose.
    @State private var original: ImportReview?
    @State private var editing: Editing?
    /// "Looks right" was tapped: a second tap does nothing.
    @State private var saving = false
    @State private var failure: Failure?

    fileprivate enum Failure: Identifiable {
        case notSaved
        /// Saved, but these days couldn't be marked "Not on".
        case notMarked([ImportReview.Plan.Mark])

        var id: String { if case .notSaved = self { return "saved" } else { return "marks" } }
    }

    /// What the edit sheet is open for: a class found, or a new one.
    private struct Editing: Identifiable {
        var id: String
        var draft: ClassDraft
        /// Nil = nobody knows yet.
        var lastDay: Date?
        var isNew: Bool
    }

    var body: some View {
        Group {
            if let review {
                content(review)
            } else {
                Color.clear
            }
        }
        .background(Theme.background)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .asksBeforeLeaving(review != original, what: "These classes aren’t in your timetable yet.")
        .onAppear {
            guard review == nil else { return }
            let saved = (try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []
            review = ImportReview(result: result, existing: saved.map(\.entry), marked: Self.marked(),
                                  followed: FollowedMoveStore.all())
            original = review
        }
        .sheet(item: $editing) { target in
            ImportClassEditor(draft: target.draft, lastDay: target.lastDay, isNew: target.isNew) { draft, lastDay in
                if target.isNew { review?.add(draft, lastDay: lastDay) } else { review?.update(target.id, to: draft, lastDay: lastDay) }
            } onRemove: {
                review?.remove(target.id)
            }
        }
        .questions {
            $0.alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { failure in
                switch failure {
                case .notSaved: Button("OK", role: .cancel) {}
                case .notMarked: Button("OK", role: .cancel, action: onDone)
                }
            } message: { Text($0.message) }
        }
    }

    /// The days that are already "Not on", by class.
    private static func marked() -> [String: Set<CalendarDay>] {
        let entries = TrackingEngine.shared.schedule.notOn?.entries ?? []
        return Dictionary(grouping: entries) { TimetableConversion.classID(fromMeetingID: $0.meetingID) }
            .mapValues { Set($0.map { CalendarDay($0.scheduledStart, calendar: .current) }) }
    }

    private func content(_ review: ImportReview) -> some View {
        // Classes with a question get a card of their own under the list, as drawn.
        let rows = review.items.enumerated().filter { !review.asksHowOften($0.element) }
        let questions = review.items.enumerated().filter { review.asksHowOften($0.element) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title(review.items.count))
                    .titleFont(size: 36, relativeTo: .largeTitle)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)

                if let picture { PictureCheckCard(picture: picture) }

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(rows, id: \.element.id) { index, item in
                        ImportRow(item: item, index: index, lastDay: review.rowLastDay(item), problem: review.problem(item)) { edit(item) }
                        details(item, review)
                    }
                }
                .padding(.horizontal, 4)

                ForEach(questions, id: \.element.id) { _, item in
                    HowOftenCard(item: item, lastDay: review.rowLastDay(item), draft: draftBinding(item.id)) { edit(item) }
                    details(item, review).padding(.horizontal, 4)
                }

                if !review.withoutEnd.isEmpty {
                    LengthCard(names: review.withoutEnd.map(\.draft.name)) { self.review?.setLength($0) }
                }

                if !review.leftOut.isEmpty { leftOutCard(review.leftOut) }
                if !review.unplaced.isEmpty { unplacedNote(review.unplaced) }

                Button {
                    editing = Editing(id: "new", draft: newDraft(review), lastDay: review.termEnd, isNew: true)
                } label: {
                    Label("Add a class", systemImage: "plus")
                        .font(.figtree(size: 16, .bold, relativeTo: .body))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .foregroundStyle(Theme.accentLine)
                .padding(.horizontal, 4)

                if review.needsTermStart || review.needsTermEnd { term(review) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(review) }
    }

    private func title(_ count: Int) -> String {
        count == 0 ? "We found no classes" : count == 1 ? "We found 1 class" : "We found \(count) classes"
    }

    private func edit(_ item: ImportReview.Item) {
        editing = Editing(id: item.id, draft: item.draft, lastDay: review?.shownLastDay(item), isNew: false)
    }

    private func newDraft(_ review: ImportReview) -> ClassDraft {
        var draft = ClassDraft()
        draft.termStart = review.termStart
        if let end = review.termEnd { draft.termEnd = end }
        return draft
    }

    private func draftBinding(_ id: String) -> Binding<ClassDraft> {
        Binding(
            get: { review?.items.first { $0.id == id }?.draft ?? ClassDraft() },
            set: { review?.answer(id, with: $0) }
        )
    }

    // MARK: Under a class

    /// The questions about it, and the days it isn't on.
    @ViewBuilder
    private func details(_ item: ImportReview.Item, _ review: ImportReview) -> some View {
        if review.canKeepApart(item) {
            JoinedNote(text: "\(item.draft.name) has different times: \(ClassText.summary(item.draft, showsEnd: true)). We took it as one class.") {
                self.review?.keepApart(item.id)
            }
        }
        if !item.nameChoices.isEmpty {
            NameCard(choices: item.nameChoices) { self.review?.chooseName(item.id, $0) } onAll: { self.review?.chooseAllNames(item.id) }
        }
        if review.asksLastDay(item) {
            QuestionCard("When is the last \(item.draft.name.isEmpty ? "one" : item.draft.name)?", "Your calendar doesn’t say.") {
                DayQuestion(title: "Last day", date: nil, earliest: item.draft.termStart) { self.review?.setLastDay(item.id, $0) }
            }
        }
        if let old = review.savedPeriod(for: item) { difference(item, old, review) }
        if !item.isSkipped, let other = review.clashingClass(for: item) {
            QuestionCard("You already have \(other.name) then", "Yours: \(ClassText.summary(ClassDraft(entry: other), showsEnd: true))") {
                ChoicePill(title: "It’s the same class", selected: false, wraps: true) { change(item) { $0.sameAs = other.id } }
                ChoicePill(title: "Keep both", selected: item.keepsClash, wraps: true) { change(item) { $0.keepsClash = true } }
            }
        }
        if !item.isSkipped, let other = review.item(item.sameTimeAs) {
            QuestionCard("At the same time as \(other.draft.name.isEmpty ? "another one" : other.draft.name)", "You can only be in one of them. Is it the same class?") {
                ChoicePill(title: "Remove this one", selected: false, wraps: true) { self.review?.remove(item.id) }
                ChoicePill(title: "Keep both", selected: item.keepsSameTime, wraps: true) { change(item) { $0.keepsSameTime = true } }
            }
        }
        ForEach(review.moves(item), id: \.self) { move in moveCard(item, move) }
        ForEach(review.takenBack(item), id: \.self) { back in takenBackCard(item, back) }
        let off = review.offDays(item)
        if !off.cancelled.isEmpty {
            NotOnSwitch(text: "Cancelled in your calendar: \(ClassText.dates(off.cancelled)). Mark as not on",
                        isOn: Binding(get: { self.review?.item(item.id)?.marksCancelled ?? true }, set: { on in change(item) { $0.marksCancelled = on } }))
        }
        if !off.missing.isEmpty {
            NotOnSwitch(text: "Not in your calendar on \(ClassText.dates(off.missing)). Mark as not on",
                        isOn: Binding(get: { self.review?.item(item.id)?.marksMissing ?? false }, set: { on in change(item) { $0.marksMissing = on } }))
        }
    }

    private func change(_ item: ImportReview.Item, _ body: (inout ImportReview.Item) -> Void) { review?.change(item.id, body) }

    /// The class with all its times, as it is and as the calendar has it, and what goes.
    private static func timelines(_ item: ImportReview.Item, _ review: ImportReview) -> String? {
        guard let lines = review.timelines(item) else { return nil }
        var parts = ["Yours:\n" + ClassText.timeline(lines.yours), "With your calendar:\n" + (lines.after.isEmpty ? "No classes" : ClassText.timeline(lines.after))]
        if let end = review.endsSooner(item) { parts.append(ClassText.endsSooner(end.last, end.nothing)) }
        return parts.joined(separator: "\n\n")
    }

    /// "You already have BIO 201", at another time or until another day.
    @ViewBuilder
    private func difference(_ item: ImportReview.Item, _ old: TimetableEntry, _ review: ImportReview) -> some View {
        switch item.match {
        case .differs:
            QuestionCard("You already have \(old.name)", Self.timelines(item, review) ?? """
                Yours: \(ClassText.summary(ClassDraft(entry: old), showsEnd: true))
                Found\(review.startsLater(item).map { " from \(ClassText.date($0))" } ?? ""): \(ClassText.summary(item.draft, showsEnd: true))
                """) {
                if review.canChange(item) {
                    ChoicePill(title: "Change mine", selected: item.decision == .replace, wraps: true) { change(item) { $0.decision = .replace } }
                }
                // The same class with the same days: a second one would only be there twice.
                if review.canKeepBoth(item) {
                    ChoicePill(title: "Keep both", selected: item.decision == .keepBoth, wraps: true) { change(item) { $0.decision = .keepBoth } }
                }
                ChoicePill(title: "Leave mine as it is", selected: item.decision == .skip, wraps: true) { change(item) { $0.decision = .skip } }
            }
        case .otherDates:
            QuestionCard("You already have \(old.name)", """
                Yours: \(ClassText.term(old.termStart, old.termEnd))
                \(review.foundDates(item))
                """) {
                ChoicePill(title: "Change my dates", selected: item.decision == .replace, wraps: true) { change(item) { $0.decision = .replace } }
                ChoicePill(title: "Leave mine as it is", selected: item.decision == .skip, wraps: true) { change(item) { $0.decision = .skip } }
            }
        case .new, .duplicate:
            EmptyView()
        }
    }

    /// "Your calendar moved BIO 201": both the new day and the old one, or neither.
    private func moveCard(_ item: ImportReview.Item, _ move: ImportReview.Move) -> some View {
        let m = move.move
        func time(_ start: Int, _ end: Int?) -> String { end.map { ClassText.timeRange(start, $0) } ?? ClassText.time(start) }
        let answer = item.follows[m]
        let name = item.draft.name.isEmpty ? "a class" : item.draft.name
        var text = "From \(Self.day(m.from)) to \(Self.day(m.to)), \(time(m.startMinute, m.endMinute))."
        if let before = move.replaces { text += "\nYou have it on \(Self.day(before.to)), \(time(before.startMinute, before.endMinute)) now. That one goes." }
        if let before = move.alsoOn { text += "\nYou also had it on \(Self.day(before)). That stays as it was." }
        if move.needsMark { text += "\nYour Crews will see “Not on” for \(Self.day(m.from))." }
        return QuestionCard("Your calendar moved \(name)\(move.replaces == nil ? "" : " again")", text) {
            ChoicePill(title: "Move it", selected: answer == true, wraps: true) { change(item) { $0.follows[m] = true } }
            ChoicePill(title: move.alsoOn != nil ? "Leave it as it is" : "Leave it on \(Self.day(move.replaces?.to ?? m.from))", selected: answer == false, wraps: true) {
                change(item) { $0.follows[m] = false }
            }
        }
    }

    private static func day(_ d: CalendarDay) -> String { d.date(in: .current).map(ClassText.shortDay) ?? "" }

    /// The calendar took back a move that was followed before: the day added for it goes, if the user agrees.
    private func takenBackCard(_ item: ImportReview.Item, _ back: ImportReview.TakenBack) -> some View {
        let link = back.link, name = item.draft.name, to = Self.day(link.to), from = Self.day(link.from)
        let answer = item.takesBack[link]
        let title: String, text: String, yes: String
        switch back.reason {
        case .putBack:
            title = "Your calendar put \(name) back on \(from)"
            text = "You have it on \(to) now. That one goes" + (back.unmarks ? ", and \(from) is on again." : ".")
            yes = "Put it back"
        case .cancelled:
            title = "\(name) on \(to) is cancelled"
            text = "You have it there because your calendar had moved it from \(from)."
            yes = "Remove \(to)"
        case .gone:
            title = "\(name) on \(to) isn’t in your calendar any more"
            text = "You have it there because your calendar had moved it from \(from)."
            yes = "Remove \(to)"
        }
        return QuestionCard(title, text) {
            ChoicePill(title: yes, selected: answer == true, wraps: true) { change(item) { $0.takesBack[link] = true } }
            ChoicePill(title: "Keep it on \(to)", selected: answer == false, wraps: true) { change(item) { $0.takesBack[link] = false } }
        }
    }

    /// What we saw and don't take for a class: never dropped without a word.
    private func leftOutCard(_ all: [ImportReview.LeftOut]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("We left these out").titleFont(size: 20, relativeTo: .title3).accessibilityAddTraits(.isHeader)
            ForEach(all) { out in
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(out.imported.name.isEmpty ? "No name" : out.imported.name).font(.figtree(.body, .semibold))
                        Text(ClassText.summary(ClassDraft(imported: out.imported, termStart: .now, termEnd: .now, calendar: .current), showsEnd: true))
                            .font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                        Text(out.reason).font(.figtree(.subheadline)).foregroundStyle(Theme.inkSoft)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if out.canAdd {
                        Button("Add") { review?.addLeftOut(out.id) }
                            .font(.figtree(size: 16, .bold, relativeTo: .body))
                            .foregroundStyle(Theme.accentLine)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(.pressable)
                            .accessibilityLabel("Add \(out.imported.name)")
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func unplacedNote(_ names: [String]) -> some View {
        Label {
            Text("We also saw \(names.joined(separator: ", ")), but no day or time. Add \(names.count == 1 ? "it" : "them") yourself if you need \(names.count == 1 ? "it" : "them").")
        } icon: {
            Image(systemName: "questionmark.circle")
        }
        .font(.figtree(.subheadline))
        .foregroundStyle(Theme.inkSoft)
        .padding(.horizontal, 4)
    }

    private func term(_ review: ImportReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your term").titleFont(size: 20, relativeTo: .title3).accessibilityAddTraits(.isHeader)
            if review.needsTermStart {
                DayRow(title: "First day", date: Binding(get: { self.review?.termStart ?? .now }, set: { self.review?.setTerm(start: $0) }))
                Text("Counting starts on this day. Change it if classes start later.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.bottom, 6)
            }
            if review.needsTermEnd {
                DayQuestion(title: "Last day", date: review.termEnd, earliest: review.termStart) { self.review?.setTerm(end: $0) }
                Text(review.termEndIsFromClasses ? "The same last day as the classes you have. Check it."
                     : "After this day, classes stop counting.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func footer(_ review: ImportReview) -> some View {
        let problem = review.firstProblem
        let nothingToAdd = problem == nil && !review.items.isEmpty && review.plan()?.isEmpty == true
        return VStack(spacing: 8) {
            if let problem {
                Text(problem)
                    .font(.figtree(.subheadline, .semibold))
                    .foregroundStyle(Theme.accentLine)
                    .multilineTextAlignment(.center)
            } else if nothingToAdd {
                Text("Nothing changes in your timetable.").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
            }
            Button(nothingToAdd ? "Done" : "Looks right") { save(review) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(problem != nil || review.items.isEmpty || saving)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private func save(_ review: ImportReview) {
        guard !saving, let plan = review.plan() else { return }
        guard !plan.isEmpty else { return onDone() }
        saving = true
        do {
            let failed = try ImportSaver.save(plan, in: context)
            // Saved: the button stays off, also while the alert is up.
            if failed.isEmpty {
                Feedback.shared.done(plan.doneText)
                onDone()
            } else {
                failure = .notMarked(failed)
                Haptics.warning()
            }
        } catch {
            saving = false
            Haptics.warning()
            failure = .notSaved
        }
    }
}

private extension ImportCheckView.Failure {
    var title: String {
        switch self {
        case .notSaved: return "Your classes weren’t saved"
        case .notMarked: return "Your classes are saved, but not everything worked"
        }
    }

    var message: String {
        switch self {
        case .notSaved: return "Nothing in your timetable has changed. Check that your phone has space left and try again."
        case .notMarked(let marks):
            func days(_ marks: [ImportReview.Plan.Mark]) -> String { marks.map { "\($0.name) on \(ClassText.dates([$0.day]))" }.joined(separator: ", ") }
            let off = marks.filter { !$0.putsBack }, back = marks.filter(\.putsBack)
            return [off.isEmpty ? nil : "We couldn’t mark \(days(off)) as not on. Open the class in your timetable and tap “It’s not on”.",
                    back.isEmpty ? nil : "We couldn’t put \(days(back)) back on. Open the class in your timetable and tap “Undo”."]
                .compactMap { $0 }.joined(separator: "\n")
        }
    }
}

// MARK: - Parts

/// One class: colour, name, when, what to check, and a pencil.
private struct ImportRow: View {
    var item: ImportReview.Item
    var index: Int
    var lastDay: Date?
    var problem: String?
    var onEdit: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ClassStripe(index: index)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .titleFont(size: 20, relativeTo: .title3)
                Text(ClassText.summary(item.draft, showsEnd: true))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                OwnDates(item: item, lastDay: lastDay)
                if item.isSkipped {
                    note("checkmark.circle", item.decision == .skip ? "We’ll leave yours as it is" : item.partOf != nil ? "Part of the change to this class" : "Already in your timetable")
                } else {
                    ImportNotes(item: item, problem: problem)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            EditButton(name: item.draft.name, action: onEdit)
        }
        .frame(minHeight: 62)
        .opacity(item.isSkipped ? 0.7 : 1)
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.figtree(.subheadline, .semibold)).foregroundStyle(Theme.inkSoft)
    }
}

private extension ImportReview.Item {
    var title: String {
        if !draft.name.isEmpty { return draft.name }
        return nameChoices.isEmpty ? "No name yet" : nameChoices.joined(separator: " or ") + "?"
    }
}

/// "Jan 11 to Apr 9", for a class with dates of its own.
private struct OwnDates: View {
    var item: ImportReview.Item
    var lastDay: Date?

    var body: some View {
        if (item.hasOwnStart || item.hasOwnEnd) && item.draft.howOften != .exactDays {
            // Today, when nothing says when it starts, isn't its first day.
            Text(item.hasOwnStart ? ClassText.term(item.draft.termStart, lastDay) : "Until \(ClassText.date(item.draft.termEnd))")
                .font(.figtree(.subheadline))
                .foregroundStyle(Theme.inkMute)
        }
    }
}

/// What's missing and what to check, each with a sign, not only a colour.
private struct ImportNotes: View {
    var item: ImportReview.Item
    var problem: String?

    var body: some View {
        // The other questions have a card of their own under the row.
        if let problem, item.nameChoices.isEmpty, item.draft.problem() != nil {
            Label(problem, systemImage: "exclamationmark.circle.fill")
                .font(.figtree(.subheadline, .semibold))
                .foregroundStyle(Theme.accentLine)
        }
        ForEach(item.notes, id: \.self) { note in
            Label(note.message, systemImage: "eye")
                .font(.figtree(.subheadline))
                .foregroundStyle(Theme.inkSoft)
        }
    }
}

private struct EditButton: View {
    var name: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "pencil")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.inkSoft)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(name.isEmpty ? "Edit this class" : "Edit \(name)")
    }
}

/// "How often is BIO lab?"
private struct HowOftenCard: View {
    var item: ImportReview.Item
    var lastDay: Date?
    @Binding var draft: ClassDraft
    var onEdit: () -> Void

    @State private var pickingDays = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("How often is \(draft.name.isEmpty ? "this class" : draft.name)?")
                        .titleFont(size: 23, relativeTo: .title2)
                        .accessibilityAddTraits(.isHeader)
                    Text(when).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                    OwnDates(item: item, lastDay: lastDay)
                    if item.isSkipped {
                        Label(item.decision == .skip ? "We’ll leave yours as it is" : item.partOf != nil ? "Part of the change to this class" : "Already in your timetable", systemImage: "checkmark.circle")
                            .font(.figtree(.subheadline, .semibold))
                            .foregroundStyle(Theme.inkSoft)
                    }
                    ForEach(item.notes, id: \.self) { note in
                        Label(note.message, systemImage: "eye").font(.figtree(.subheadline)).foregroundStyle(Theme.inkSoft)
                    }
                }
                Spacer(minLength: 0)
                EditButton(name: draft.name, action: onEdit)
                    .padding(.trailing, -10)
                    .padding(.top, -8)
            }
            if item.isLone, let day = item.source.seenDays.first {
                Text("We only saw it on \(ClassText.dates([day])).").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute).padding(.top, 10)
                ChoicePill(title: "Only that day", selected: draft.howOften == .exactDays && draft.dates == [day], wraps: true) {
                    draft.howOften = .exactDays
                    draft.dates = [day]
                }
                .padding(.top, 8)
            }
            HowOftenPicker(selection: $draft.howOften)
                .padding(.top, 14)
            if draft.howOften == .everyTwoWeeks {
                NextWeekRow(draft: $draft).padding(.top, 8)
            }
            Button {
                pickingDays = true
            } label: {
                Text(draft.howOften == .exactDays ? "On \(ClassText.dates(draft.dates))" : "Pick the exact days")
                    .font(.figtree(size: 16, .bold, relativeTo: .body))
                    .foregroundStyle(Theme.accentLine)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Opens a month calendar")
            .padding(.top, 4)
            .padding(.bottom, -8)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .navigationDestination(isPresented: $pickingDays) {
            ExactDaysView(draft: $draft).plainBack()
        }
    }

    /// "Thursday, 14:30 to 16:30".
    private var when: String {
        let slots = draft.times.slots(for: draft.weekdays)
        if slots.count > 1 {
            var weekly = draft
            weekly.howOften = .weekly
            return ClassText.summary(weekly, showsEnd: true)
        }
        let days = draft.weekdays.isEmpty ? "No day yet" : ClassText.longDays(draft.weekdays)
        guard let start = slots.first?.startMinute ?? draft.startMinute else { return days }
        guard let end = slots.isEmpty ? draft.endMinute : slots[0].endMinute else { return "\(days), \(ClassText.time(start)), no end yet" }
        return "\(days), \(ClassText.timeRange(start, end))"
    }
}

/// "How long are your classes?" when the timetable only shows when they start.
private struct LengthCard: View {
    var names: [String]
    var onPick: (Int) -> Void

    private static let lengths: [(minutes: Int, label: String)] = [
        (50, "50 min"), (60, "1 hour"), (75, "1 h 15"), (90, "1 h 30"), (120, "2 hours"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How long are your classes?")
                .titleFont(size: 23, relativeTo: .title2)
                .accessibilityAddTraits(.isHeader)
            Text("We couldn’t see when \(names.count == 1 && !names[0].isEmpty ? names[0] + " ends" : "\(names.count) of them end"). Pick a length for \(names.count == 1 ? "it" : "all of them"), or tap the pencil to set one by hand.")
                .font(.figtree(.subheadline))
                .foregroundStyle(Theme.inkMute)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(Self.lengths, id: \.minutes) { length in
                    ChoicePill(title: length.label, selected: false) { onPick(length.minutes) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

/// A question with a few answers. Nothing is saved before it's answered.
private struct QuestionCard<Answers: View>: View {
    var title: String
    var text: String
    var answers: Answers

    init(_ title: String, _ text: String, @ViewBuilder answers: () -> Answers) {
        self.title = title
        self.text = text
        self.answers = answers()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .titleFont(size: 20, relativeTo: .title3)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.figtree(.subheadline))
                .foregroundStyle(Theme.inkMute)
            VStack(spacing: 8) { answers }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .padding(.bottom, 8)
    }
}

/// "Which one is the class?": two codes that look the same, one of them the room.
private struct NameCard: View {
    var choices: [String]
    var onPick: (String) -> Void
    var onAll: () -> Void

    var body: some View {
        QuestionCard("Which one is the class?", "The other one is probably the room.") {
            ForEach(choices, id: \.self) { name in
                ChoicePill(title: name, selected: false, wraps: true) { onPick(name) }
            }
            ChoicePill(title: "They’re all classes", selected: false, wraps: true, action: onAll)
        }
    }
}

/// A day nobody knows yet: "Set the day" until it's picked, never a date we made up.
private struct DayQuestion: View {
    var title: String
    var date: Date?
    var earliest: Date
    var onPick: (Date) -> Void

    @State private var picking = false
    @State private var picked = Date.now

    var body: some View {
        if let date {
            DayRow(title: title, date: Binding(get: { date }, set: onPick))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if picking {
                    DatePicker(title, selection: $picked, in: earliest..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    Button("Use this day") { onPick(picked) }
                        .font(.figtree(size: 16, .bold, relativeTo: .body))
                        .foregroundStyle(Theme.accentLine)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.pressable)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(title)
                            Spacer(minLength: 12)
                            button
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title)
                            button
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var button: some View {
        Button("Set the day") {
            picked = max(.now, earliest)
            picking = true
        }
        .font(.figtree(size: 16, .bold, relativeTo: .body))
        .foregroundStyle(Theme.accentLine)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .buttonStyle(.pressable)
        .accessibilityLabel("\(title): set the day")
    }
}

/// One name at several times: taken as one class, which a lecture and its lab aren't.
private struct JoinedNote: View {
    var text: String
    var onKeepApart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).font(.figtree(.subheadline)).foregroundStyle(Theme.inkSoft)
            Button("Keep them apart", action: onKeepApart)
                .font(.figtree(size: 16, .bold, relativeTo: .body))
                .foregroundStyle(Theme.accentLine)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.pressable)
        }
        .padding(.leading, 28)
    }
}

/// Marks days "Not on", and says that others will see it.
private struct NotOnSwitch: View {
    var text: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Text(text).font(.figtree(.subheadline)).foregroundStyle(Theme.inkSoft)
            }
            .accessibilityHint("Your Crews will see Not on")
            Text("Those days won’t count for or against you. Your Crews will see “Not on”.")
                .font(.figtree(.footnote))
                .foregroundStyle(Theme.inkMute)
        }
        .padding(.leading, 28)
        .padding(.bottom, 8)
    }
}

/// Edits one found class (or adds one) before anything is saved.
private struct ImportClassEditor: View {
    @State var draft: ClassDraft
    /// Nil = nobody knows yet.
    @State var lastDay: Date?
    var isNew: Bool
    var onSave: (ClassDraft, Date?) -> Void
    var onRemove: () -> Void

    @Environment(\.dismiss) private var dismiss
    /// As it was when the sheet opened.
    @State private var original: (draft: ClassDraft, lastDay: Date?)?
    @State private var asking = false

    private var hasChanges: Bool { original.map { $0.draft != draft || $0.lastDay != lastDay } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                ClassFormSections(draft: $draft, hasChanges: hasChanges)
                if draft.howOften != .exactDays {
                    Section("Its first and last day") {
                        DayRow(title: "First day", date: $draft.termStart)
                        DayQuestion(title: "Last day", date: lastDay, earliest: draft.termStart) {
                            lastDay = $0
                            draft.termEnd = $0
                        }
                    }
                    .cardRows()
                }
                if !isNew {
                    Section {
                        Button("Remove this class", role: .destructive) {
                            onRemove()
                            dismiss()
                        }
                        .foregroundStyle(Theme.accentLine)
                    } footer: {
                        Text("Only from this list. Nothing in your timetable changes.")
                    }
                    .cardRows()
                }
                if let problem = draft.problem() {
                    Section { Text(problem).foregroundStyle(Theme.accentLine) }.cardRows()
                }
            }
            .themedList()
            .navigationTitle(isNew ? "Add class" : "Edit class")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if hasChanges { asking = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(draft, lastDay)
                        dismiss()
                    }
                    .disabled(draft.problem() != nil)
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .discardQuestion(isPresented: $asking) { dismiss() }
            .onAppear { if original == nil { original = (draft, lastDay) } }
        }
        .tendanceTheme()
    }
}
