import SwiftUI
import SwiftData
import ClassDomain

/// "We found 5 classes" (docs/design/screens/09-timetable-2-check.jpg): always shown before anything is
/// saved. Edit, remove or add; answer what couldn't be read; then "Looks right".
struct ImportCheckView: View {
    let result: TimetableImportResult
    var onDone: () -> Void

    @Environment(\.modelContext) private var context
    @State private var review: ImportReview?
    @State private var editing: Editing?

    /// What the edit sheet is open for: a class found, or a new one.
    private struct Editing: Identifiable {
        var id: String
        var draft: ClassDraft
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
        .onAppear {
            guard review == nil else { return }
            let saved = (try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []
            review = ImportReview(result: result, existing: saved.map(\.entry))
        }
        .sheet(item: $editing) { target in
            ImportClassEditor(draft: target.draft, isNew: target.isNew) { draft in
                if target.isNew { review?.add(draft) } else { review?.update(target.id, to: draft) }
            } onRemove: {
                review?.remove(target.id)
            }
        }
    }

    private func content(_ review: ImportReview) -> some View {
        // Classes with a question get a card of their own under the list, as drawn.
        let rows = review.items.enumerated().filter { !$0.element.asksHowOften }
        let questions = review.items.enumerated().filter { $0.element.asksHowOften }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title(review.items.count))
                    .titleFont(size: 36, relativeTo: .largeTitle)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(rows, id: \.element.id) { index, item in
                        ImportRow(item: item, index: index, problem: review.problem(item)) { edit(item) }
                        details(item, review)
                    }
                }
                .padding(.horizontal, 4)

                ForEach(questions, id: \.element.id) { _, item in
                    HowOftenCard(item: item, draft: draftBinding(item.id)) { edit(item) }
                    details(item, review).padding(.horizontal, 4)
                }

                if !review.withoutEnd.isEmpty {
                    LengthCard(names: review.withoutEnd.map(\.draft.name)) { self.review?.setLength($0) }
                }

                if !review.unplaced.isEmpty { unplacedNote(review.unplaced) }

                Button {
                    editing = Editing(id: "new", draft: newDraft(review), isNew: true)
                } label: {
                    Label("Add a class", systemImage: "plus")
                        .font(.figtree(size: 16, .bold, relativeTo: .body))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accentLine)
                .padding(.horizontal, 4)

                if !review.items.isEmpty { term }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(review) }
    }

    private func title(_ count: Int) -> String {
        count == 1 ? "We found 1 class" : "We found \(count) classes"
    }

    private func edit(_ item: ImportReview.Item) {
        editing = Editing(id: item.id, draft: item.draft, isNew: false)
    }

    private func newDraft(_ review: ImportReview) -> ClassDraft {
        var draft = ClassDraft()
        draft.termStart = review.termStart
        draft.termEnd = review.termEnd
        return draft
    }

    private func draftBinding(_ id: String) -> Binding<ClassDraft> {
        Binding(
            get: { review?.items.first { $0.id == id }?.draft ?? ClassDraft() },
            set: { new in
                guard let i = review?.items.firstIndex(where: { $0.id == id }) else { return }
                review?.items[i].draft = new
                review?.rematch()
            }
        )
    }

    // MARK: Under a class

    /// Its duplicate question and the days it isn't in the calendar.
    @ViewBuilder
    private func details(_ item: ImportReview.Item, _ review: ImportReview) -> some View {
        if case .differs = item.match, let old = review.existingClass(for: item) {
            DifferenceCard(name: old.name, old: ClassText.summary(ClassDraft(entry: old)), new: ClassText.summary(item.draft),
                           decision: item.decision) { decision in
                guard let i = self.review?.items.firstIndex(where: { $0.id == item.id }) else { return }
                self.review?.items[i].decision = decision
            }
        }
        if !item.daysOff.isEmpty && !item.isSkipped {
            Toggle(isOn: Binding(
                get: { self.review?.items.first { $0.id == item.id }?.marksDaysOff ?? true },
                set: { on in
                    guard let i = self.review?.items.firstIndex(where: { $0.id == item.id }) else { return }
                    self.review?.items[i].marksDaysOff = on
                }
            )) {
                Text("Not in your calendar on \(ClassText.dates(item.daysOff)). Mark as not on")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
            }
            .padding(.leading, 28)
            .padding(.bottom, 8)
        }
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

    private var term: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your term").titleFont(size: 20, relativeTo: .title3).accessibilityAddTraits(.isHeader)
            DatePicker("First day", selection: Binding(
                get: { review?.termStart ?? .now }, set: { review?.termStart = $0 }), displayedComponents: .date)
            DatePicker("Last day", selection: Binding(
                get: { review?.termEnd ?? .now }, set: { review?.termEnd = $0 }), displayedComponents: .date)
        }
        .padding(20)
        .cardBackground()
    }

    private func footer(_ review: ImportReview) -> some View {
        let problem = review.firstProblem
        let nothingToAdd = !review.items.isEmpty && review.items.allSatisfy(\.isSkipped)
        return VStack(spacing: 8) {
            if let problem {
                Text(problem)
                    .font(.figtree(.subheadline, .semibold))
                    .foregroundStyle(Theme.accentLine)
                    .multilineTextAlignment(.center)
            } else if nothingToAdd {
                Text("You already have all of these.").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
            }
            Button(nothingToAdd ? "Done" : "Looks right") { save(review) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(problem != nil || review.items.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private func save(_ review: ImportReview) {
        guard let plan = review.plan() else { return }
        if !plan.inserts.isEmpty || !plan.updates.isEmpty { ImportSaver.save(plan, in: context) }
        onDone()
    }
}

// MARK: - Parts

/// One class: colour, name, when, what to check, and a pencil.
private struct ImportRow: View {
    var item: ImportReview.Item
    var index: Int
    var problem: String?
    var onEdit: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ClassStripe(index: index)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.draft.name.isEmpty ? "No name yet" : item.draft.name)
                    .titleFont(size: 20, relativeTo: .title3)
                Text(ClassText.summary(item.draft))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                if item.isSkipped {
                    note("checkmark.circle", item.decision == .skip ? "We’ll leave yours as it is" : "Already in your timetable")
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

/// What's missing and what to check, each with a sign, not only a colour.
private struct ImportNotes: View {
    var item: ImportReview.Item
    var problem: String?

    var body: some View {
        if let problem, item.match == .new {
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
        .buttonStyle(.plain)
        .accessibilityLabel(name.isEmpty ? "Edit this class" : "Edit \(name)")
    }
}

/// "How often is BIO lab?"
private struct HowOftenCard: View {
    var item: ImportReview.Item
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
                    if item.isSkipped {
                        Label(item.decision == .skip ? "We’ll leave yours as it is" : "Already in your timetable", systemImage: "checkmark.circle")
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
            .buttonStyle(.plain)
            .accessibilityHint("Opens a month calendar")
            .padding(.top, 4)
            .padding(.bottom, -8)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .navigationDestination(isPresented: $pickingDays) {
            ExactDaysView(draft: $draft)
        }
    }

    /// "Thursday, 14:30 to 16:30".
    private var when: String {
        let days = draft.weekdays.isEmpty ? "No day yet" : ClassText.longDays(draft.weekdays)
        guard let start = draft.startMinute else { return days }
        guard let end = draft.endMinute else { return "\(days), \(ClassText.time(start))" }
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

/// "You already have BIO 201": the user says what happens to it. Nothing is replaced without this.
private struct DifferenceCard: View {
    var name: String
    var old: String
    var new: String
    var decision: ImportReview.Decision?
    var onPick: (ImportReview.Decision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("You already have \(name)")
                .titleFont(size: 20, relativeTo: .title3)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 2) {
                Text("Yours: \(old)")
                Text("Found: \(new)")
            }
            .font(.figtree(.subheadline))
            .foregroundStyle(Theme.inkMute)
            VStack(spacing: 8) {
                ChoicePill(title: "Change mine", selected: decision == .replace) { onPick(.replace) }
                ChoicePill(title: "Keep both", selected: decision == .keepBoth) { onPick(.keepBoth) }
                ChoicePill(title: "Leave mine as it is", selected: decision == .skip) { onPick(.skip) }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .padding(.bottom, 8)
    }
}

/// Edits one found class (or adds one) before anything is saved.
private struct ImportClassEditor: View {
    @State var draft: ClassDraft
    var isNew: Bool
    var onSave: (ClassDraft) -> Void
    var onRemove: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ClassFormSections(draft: $draft)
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(draft.problem() != nil)
                }
            }
        }
        .tendanceTheme()
    }
}
