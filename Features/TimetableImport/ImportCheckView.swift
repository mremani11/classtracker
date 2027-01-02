import SwiftUI
import SwiftData
import UIKit
import ClassDomain

/// "We found 5 classes": always shown before anything is saved. Where the app isn't sure it asks, one question at a
/// time (`ImportReview.questions`); the rest is a list to tap and change. "Looks right" saves, and only when nothing
/// is open any more.
struct ImportCheckView: View {
    let result: TimetableImportResult
    /// The screenshot it was read from. Kept in memory while this screen is there, and nowhere else.
    var picture: UIImage?
    var onDone: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var review: ImportReview?
    /// As it was before each answer, for "Undo". The first is as it was found.
    @State private var history: [ImportReview] = []
    /// As it was found, to know if there are answers to lose.
    @State private var original: ImportReview?
    @State private var editing: Editing?
    /// The class whose exact days are picked on the month calendar.
    @State private var pickingDays: String?
    /// "Looks right" was tapped with a question open.
    @State private var remindsOfQuestion = false
    /// "Looks right" was tapped: a second tap does nothing.
    @State private var saving = false
    @State private var failure: Failure?
    @AccessibilityFocusState private var focus: Spot?

    private enum Spot: Hashable { case question, save }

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
        /// A name we saw without a day or time.
        var unplaced: String?
    }

    var body: some View {
        Group {
            if let review {
                content(review, review.questions)
            } else {
                Color.clear
            }
        }
        .background(Theme.background)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !history.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Undo", action: undo).accessibilityHint("Takes back your last answer or change")
                }
            }
        }
        .asksBeforeLeaving(review != original, what: "These classes aren’t in your timetable yet.")
        .onAppear {
            guard review == nil else { return }
            let saved = (try? context.fetch(FetchDescriptor<TimetableClass>())) ?? []
            review = ImportReview(result: result, existing: saved.map(\.entry), marked: Self.marked(),
                                  followed: FollowedMoveStore.all())
            original = review
        }
        .navigationDestination(item: $pickingDays) { id in
            ExactDaysView(draft: daysBinding(id)).plainBack()
        }
        .sheet(item: $editing) { target in
            ImportClassEditor(draft: target.draft, lastDay: target.lastDay, isNew: target.isNew) { draft, lastDay in
                answer { review in
                    if let name = target.unplaced {
                        review.addUnplaced(name, as: draft, lastDay: lastDay)
                    } else if target.isNew {
                        review.add(draft, lastDay: lastDay)
                    } else {
                        review.update(target.id, to: draft, lastDay: lastDay)
                    }
                }
            } onRemove: {
                answer { $0.remove(target.id) }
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

    private func content(_ review: ImportReview, _ questions: [ImportReview.Question]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.title(review.items.count))
                            .titleFont(size: 36, relativeTo: .largeTitle)
                            .accessibilityAddTraits(.isHeader)
                        if let text = Self.subtitle(ImportReview.classCount(questions)) {
                            Text(text).font(.figtree(.body)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .padding(.horizontal, 4)

                    if let picture { PictureCheckCard(picture: picture) }

                    if let question = questions.first {
                        card(question, review)
                            .id(question)
                            .transition(.opacity)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("check.question")
                    }

                    if !review.items.isEmpty { list(review) }
                    leftOutList(review, questions)
                    if questions.isEmpty, review.needsTermStart || review.needsTermEnd { termRow(review) }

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
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .calmAnimation(questions.first, reduceMotion: reduceMotion)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                footer(review, questions) {
                    guard let question = questions.first else { return save(review) }
                    remindsOfQuestion = true
                    Haptics.warning()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { scroll.scrollTo(question, anchor: .center) }
                    focus = .question
                }
            }
            .onChange(of: questions.first) { old, next in
                // Asked again from the end of the list: the card is above, out of sight.
                if old == nil, let next { withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { scroll.scrollTo(next, anchor: .center) } }
                // VoiceOver goes on with the next question, not at the top of the page.
                if !history.isEmpty { focus = next == nil ? .save : .question }
            }
        }
    }

    private static func title(_ count: Int) -> String {
        count == 0 ? "We found no classes" : count == 1 ? "We found 1 class" : "We found \(count) classes"
    }

    /// Nil when we're sure of all of them.
    private static func subtitle(_ count: Int) -> String? {
        count == 0 ? nil : count == 1 ? "One needs a look" : "\(count) need a look"
    }

    // MARK: Answers

    /// Each answer can be taken back.
    private func answer(_ change: (inout ImportReview) -> Void) {
        guard let before = review else { return }
        var after = before
        change(&after)
        guard after != before else { return }
        history.append(before)
        review = after
        remindsOfQuestion = false
    }

    private func undo() {
        guard let before = history.popLast() else { return }
        review = before
        remindsOfQuestion = false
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

    /// The month calendar writes the days first, then that they are all there is.
    private func daysBinding(_ id: String) -> Binding<ClassDraft> {
        Binding(
            get: { review?.item(id)?.draft ?? ClassDraft() },
            set: { draft in
                let now = review?.item(id)?.draft
                if draft.dates != now?.dates || draft.howOften != now?.howOften { answer { $0.setDays(id, draft.dates) } }
            }
        )
    }

    // MARK: The question

    @ViewBuilder
    private func card(_ question: ImportReview.Question, _ review: ImportReview) -> some View {
        switch question {
        case .isClass(let id):
            if let item = review.item(id) {
                ask("Is \(item.label) a class?", ClassText.summary(item.draft, showsEnd: true)) {
                    AnswerButtons([.init("Yes") { answer { $0.confirmClass(id) } },
                                   .init("No, remove it") { answer { $0.remove(id) } }])
                }
            }
        case .name(let id):
            if let item = review.item(id) {
                ask("Which one is the class?", "\(ClassText.summary(item.draft, showsEnd: true)). The other one is probably the room.") {
                    let names: [Answer] = item.nameChoices.map { name in Answer(name) { answer { $0.chooseName(id, name) } } }
                    let all = Answer("They’re all classes") { answer { $0.chooseAllNames(id) } }
                    AnswerButtons(names + [all], stacked: true, hasMain: false)
                }
            }
        case .gap(let id):
            if let item = review.item(id), let problem = review.gap(item) ?? review.problem(item) {
                ask(item.draft.name.isEmpty ? Self.plain(problem) : "\(item.draft.name): \(problem.prefix(1).lowercased())\(Self.plain(problem).dropFirst())",
                    ClassText.summary(item.draft, showsEnd: true)) {
                    AnswerButtons([.init("Change it") { edit(item) }, .init("Remove it") { answer { $0.remove(id) } }])
                }
            }
        case .apart(let id):
            if let item = review.item(id) {
                ask("Is \(item.label) one class?", "It has different times: \(ClassText.summary(item.draft, showsEnd: true)).") {
                    AnswerButtons([.init("One class") { answer { $0.settle(question) } },
                                   .init("Keep them apart") { answer { $0.keepApart(id) } }])
                }
            }
        case .howOften(let id):
            if let item = review.item(id) { howOften(item, review) }
        case .length(let ids):
            lengthCard(ids, review)
        case .have(let id):
            if let item = review.item(id), let old = review.savedPeriod(for: item) ?? review.existingClass(for: item) { difference(item, old, review) }
        case .check(let ids):
            checkCard(ids.compactMap { review.item($0) })
        case .lastDay(let id):
            if let item = review.item(id) {
                ask("When is the last \(item.draft.name.isEmpty ? "one" : item.draft.name)?", "Your calendar doesn’t say.") {
                    DayQuestion(title: "Last day", date: nil, earliest: item.draft.termStart) { day in answer { $0.setLastDay(id, day) } }
                }
            }
        case .clash(let id):
            if let item = review.item(id), let other = review.clashingClass(for: item) {
                ask("\(item.capitalLabel) is at the same time as \(other.name)", """
                    You already have \(other.name): \(ClassText.summary(ClassDraft(entry: other), showsEnd: true))
                    Found: \(ClassText.summary(item.draft, showsEnd: true))
                    """) {
                    AnswerButtons([.init("It’s the same class") { change(id) { $0.sameAs = other.id } },
                                   .init("Keep both") { change(id) { $0.keepsClash = true } }], hasMain: false)
                }
            }
        case .sameTime(let id):
            if let item = review.item(id), let other = review.item(item.sameTimeAs) {
                ask("\(item.capitalLabel) is at the same time as \(other.draft.name.isEmpty ? "another one" : other.draft.name)",
                    "You can only be in one of them. Is it the same class?") {
                    AnswerButtons([.init("Remove \(item.draft.name.isEmpty ? "this one" : item.draft.name)") { answer { $0.remove(id) } },
                                   .init("Keep both") { change(id) { $0.keepsSameTime = true } }], hasMain: false)
                }
            }
        case .move(let id, let imported):
            if let item = review.item(id), let move = review.moves(item).first(where: { $0.move == imported }) { moveCard(item, move) }
        case .takenBack(let id, let link):
            if let item = review.item(id), let back = review.takenBack(item).first(where: { $0.link == link }) { takenBackCard(item, back) }
        case .cancelled(let id, let days):
            if let item = review.item(id) { notOnCard(question, item, days, "Cancelled in your calendar: \(ClassText.dates(days)).") }
        case .missing(let id, let days):
            if let item = review.item(id) { notOnCard(question, item, days, "Not in your calendar on \(ClassText.dates(days)).") }
        case .leftOut(let ids):
            ask("We left \(ids.count == 1 ? "this" : "these") out", nil) {
                ForEach(review.leftOut.filter { ids.contains($0.id) }) { leftOutRow($0) }
                AnswerButtons([.init(ids.count == 1 ? "Leave it out" : "Leave them out") { answer { $0.settle(question) } }])
            }
        case .unplaced(let names):
            if let name = names.first {
                ask("When is \(name)?", "We saw it, but no day or time.") {
                    AnswerButtons([.init("Add it") {
                        var draft = newDraft(review)
                        draft.name = name
                        editing = Editing(id: "new", draft: draft, lastDay: review.termEnd, isNew: true, unplaced: name)
                    }, .init("Leave it out") { answer { $0.settle(.unplaced([name])) } }])
                }
            }
        case .term:
            termCard(question, review)
        }
    }

    private func ask<Content: View>(_ title: String, _ text: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.figtree(size: 18, .semibold, relativeTo: .headline))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focus, equals: .question)
            if let text {
                Text(text)
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 8) { content() }.padding(.top, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func change(_ id: String, _ body: (inout ImportReview.Item) -> Void) { answer { $0.change(id, body) } }

    /// Without the full stop: it's a title here.
    private static func plain(_ text: String) -> String { text.hasSuffix(".") ? String(text.dropLast()) : text }

    /// "Is CHEM 110 Lab every week?", and for a class every other week that we never saw on a day: which week.
    @ViewBuilder
    private func howOften(_ item: ImportReview.Item, _ review: ImportReview) -> some View {
        let id = item.id, doubt = review.howOftenDoubt(item)
        if review.asksWhichWeek(item) {
            ask("When is the next \(item.draft.name.isEmpty ? "one" : item.draft.name)?",
                doubt == .saysEveryOther ? "Your timetable says every other week." : "Every other week.") {
                AnswerButtons(review.weekChoices(item).map { day in Answer(ClassText.day(day)) { answer { $0.setNextDay(id, day) } } }, hasMain: false)
                link("Every week") { answer { $0.setHowOften(id, .weekly) } }
                link("Pick the exact days") { pickingDays = id }
            }
        } else {
            ask("Is \(item.label) every week?", Self.reason(doubt)) {
                let usual: [Answer] = [.init("Every week") { answer { $0.setHowOften(id, .weekly) } },
                                       .init("Every other") { answer { $0.setHowOften(id, .everyTwoWeeks) } }]
                if item.isLone, let day = item.source.seenDays.first {
                    AnswerButtons([Answer("Only that day") { answer { $0.setDays(id, [day]) } }] + usual, stacked: true)
                } else {
                    AnswerButtons(usual)
                }
                link("Pick the exact days") { pickingDays = id }
            }
        }
    }

    private static func reason(_ doubt: HowOftenDoubt) -> String {
        switch doubt {
        case .saysEveryOther: return "Your timetable says every other week."
        case .saysSomeWeeks: return "Your timetable says it’s only in some weeks."
        case .thisMonth(let times): return "It’s in your calendar \(times == 1 ? "once" : times == 2 ? "twice" : "\(times) times") this month."
        case .seen(let days): return "We \(days.count == 1 ? "only " : "")saw it on \(ClassText.dates(days))."
        case .notSaid: return "Your picture doesn’t say."
        }
    }

    /// "How long are your classes?" when the timetable only shows when they start.
    private func lengthCard(_ ids: [String], _ review: ImportReview) -> some View {
        let one = ids.count == 1 ? review.item(ids.first) : nil
        let text = one.map { "We couldn’t see when \($0.draft.name.isEmpty ? "it" : $0.draft.name) ends. Pick a length, or tap it in the list to set its end." }
            ?? "We couldn’t see when \(ids.count) of them end. Pick a length for all of them, or tap one in the list to set its own."
        let lengths: [(minutes: Int, label: String)] = [(50, "50 min"), (60, "1 hour"), (75, "1 h 15"), (90, "1 h 30"), (120, "2 hours")]
        return ask(one == nil ? "How long are your classes?" : "How long is \(one?.label ?? "it")?", text) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(lengths, id: \.minutes) { length in
                    ChoicePill(title: length.label, selected: false) { answer { $0.setLength(length.minutes) } }
                }
            }
        }
    }

    /// What was read but could be wrong. Several classes with the same doubt are one question.
    @ViewBuilder
    private func checkCard(_ items: [ImportReview.Item]) -> some View {
        let ids = items.map(\.id)
        let messages = (items.first?.notes ?? []).filter(\.needsCheck).map { "\($0.message)." }.joined(separator: "\n")
        if items.count == 1, let item = items.first {
            ask("Is \(item.label) right?", item.checkText + "\n" + messages) {
                AnswerButtons([.init("Yes") { answer { $0.confirm(ids) } }, .init("Change it") { edit(item) }])
            }
        } else {
            ask("Are these right?", messages) {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        ListRow(title: item.title, value: "", detail: item.checkText, showsLine: item.id != ids.last) { edit(item) }
                    }
                }
                AnswerButtons([.init("Yes") { answer { $0.confirm(ids) } }])
            }
        }
    }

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
        let leave = Answer("Leave mine as it is") { change(item.id) { $0.decision = .skip } }
        let replace: () -> Void = { change(item.id) { $0.decision = .replace } }
        if case .otherDates = item.match {
            ask("You already have \(old.name)", """
                Yours: \(ClassText.term(old.termStart, old.termEnd))
                \(review.foundDates(item))
                """) {
                AnswerButtons([.init("Change my dates", replace), leave], stacked: true, hasMain: false)
            }
        } else {
            ask("You already have \(old.name)", Self.timelines(item, review) ?? """
                Yours: \(ClassText.summary(ClassDraft(entry: old), showsEnd: true))
                Found\(review.startsLater(item).map { " from \(ClassText.date($0))" } ?? ""): \(ClassText.summary(item.draft, showsEnd: true))
                """) {
                // Not "Keep both" for the same class with the same days: a second one would only be there twice.
                let both = Answer("Keep both") { change(item.id) { $0.decision = .keepBoth } }
                let answers: [Answer?] = [review.canChange(item) ? Answer("Change mine", replace) : nil, review.canKeepBoth(item) ? both : nil, leave]
                AnswerButtons(answers.compactMap { $0 }, stacked: true, hasMain: false)
            }
        }
    }

    /// "Your calendar moved BIO 201": both the new day and the old one, or neither.
    private func moveCard(_ item: ImportReview.Item, _ move: ImportReview.Move) -> some View {
        let m = move.move
        func time(_ start: Int, _ end: Int?) -> String { end.map { ClassText.timeRange(start, $0) } ?? ClassText.time(start) }
        let name = item.draft.name.isEmpty ? "a class" : item.draft.name
        var text = "From \(Self.day(m.from)) to \(Self.day(m.to)), \(time(m.startMinute, m.endMinute))."
        if let before = move.replaces { text += "\nYou have it on \(Self.day(before.to)), \(time(before.startMinute, before.endMinute)) now. That one goes." }
        if let before = move.alsoOn { text += "\nYou also had it on \(Self.day(before)). That stays as it was." }
        if move.needsMark { text += "\nYour Crews will see “Not on” for \(Self.day(m.from))." }
        return ask("Your calendar moved \(name)\(move.replaces == nil ? "" : " again")", text) {
            AnswerButtons([.init("Move it") { change(item.id) { $0.follows[m] = true } },
                           .init(move.alsoOn != nil ? "Leave it as it is" : "Leave it on \(Self.day(move.replaces?.to ?? m.from))") {
                               change(item.id) { $0.follows[m] = false }
                           }], stacked: true)
        }
    }

    private static func day(_ d: CalendarDay) -> String { d.date(in: .current).map(ClassText.shortDay) ?? "" }

    /// The calendar took back a move that was followed before: the day added for it goes, if the user agrees.
    private func takenBackCard(_ item: ImportReview.Item, _ back: ImportReview.TakenBack) -> some View {
        let link = back.link, name = item.draft.name, to = Self.day(link.to), from = Self.day(link.from)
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
        return ask(title, text) {
            AnswerButtons([.init(yes) { change(item.id) { $0.takesBack[link] = true } },
                           .init("Keep it on \(to)") { change(item.id) { $0.takesBack[link] = false } }], stacked: true)
        }
    }

    /// Marks days "Not on", and says that others will see it.
    private func notOnCard(_ question: ImportReview.Question, _ item: ImportReview.Item, _ days: [CalendarDay], _ why: String) -> some View {
        ask("Mark \(item.label) as not on?",
            "\(why)\n\(days.count == 1 ? "That day" : "Those days") won’t count for or against you. Your Crews will see “Not on”.") {
            AnswerButtons([.init("Mark as not on") { answer { $0.markDays(question, true) } },
                           .init("Leave it on") { answer { $0.markDays(question, false) } }])
        }
    }

    private func termCard(_ question: ImportReview.Question, _ review: ImportReview) -> some View {
        ask("When is your term?", nil) {
            if review.needsTermStart {
                DayRow(title: "First day", date: Binding(get: { self.review?.termStart ?? .now }, set: { day in answer { $0.setTerm(start: day) } }))
                Text("Counting starts on this day. Change it if classes start later.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.bottom, 6)
            }
            if review.needsTermEnd {
                DayQuestion(title: "Last day", date: review.termEnd, earliest: review.termStart) { day in answer { $0.setTerm(end: day) } }
                Text(review.termEndIsFromClasses ? "The same last day as the classes you have. Check it."
                     : "After this day, classes stop counting.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
            }
            if let problem = review.termProblem, review.termEnd != nil {
                Text(problem).font(.figtree(.subheadline, .semibold)).foregroundStyle(Theme.accentLine)
            }
            if review.termProblem == nil {
                AnswerButtons([.init(review.needsTermStart && review.needsTermEnd ? "Use these days" : "Use this day") { answer { $0.settle(question) } }])
            }
        }
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.figtree(size: 16, .bold, relativeTo: .body))
            .foregroundStyle(Theme.accentLine)
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.pressable)
    }

    // MARK: The list

    /// Every class, also the one that is asked about: a tap changes or removes it.
    private func list(_ review: ImportReview) -> some View {
        VStack(spacing: 0) {
            ForEach(review.items) { item in
                // The times of a picture can be read wrong, so they are there to compare. A calendar knows them.
                ListRow(title: item.title, value: item.daysText, detail: item.skippedText ?? (review.lookedAt == nil ? item.timesText : nil),
                        showsLine: item.id != review.items.last?.id) { edit(item) }
                    .opacity(item.isSkipped ? 0.7 : 1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .cardBackground()
    }

    /// What we saw and don't take for a class: never dropped without a word.
    @ViewBuilder
    private func leftOutList(_ review: ImportReview, _ questions: [ImportReview.Question]) -> some View {
        let asked = questions.reduce(into: Set<String>()) { ids, question in
            if case .leftOut(let some) = question { ids.formUnion(some) }
        }
        let rest = review.leftOut.filter { !asked.contains($0.id) }
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("We left \(rest.count == 1 ? "this" : "these") out")
                    .font(.figtree(size: 18, .semibold, relativeTo: .headline))
                    .accessibilityAddTraits(.isHeader)
                ForEach(rest) { leftOutRow($0) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
        }
    }

    private func leftOutRow(_ out: ImportReview.LeftOut) -> some View {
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
                Button("Add") { answer { $0.addLeftOut(out.id) } }
                    .font(.figtree(size: 16, .bold, relativeTo: .body))
                    .foregroundStyle(Theme.accentLine)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Add \(out.imported.name)")
            }
        }
    }

    /// The days of the term once they are given, to change them again.
    private func termRow(_ review: ImportReview) -> some View {
        let text = !review.needsTermStart ? review.termEnd.map { "Until \(ClassText.date($0))" } ?? ""
            : ClassText.term(review.termStart, review.needsTermEnd ? review.termEnd : nil)
        return ListRow(title: "Your term", value: text, showsLine: false) { answer { $0.askTermAgain() } }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .cardBackground()
    }

    // MARK: Saving

    private func footer(_ review: ImportReview, _ questions: [ImportReview.Question], onTap: @escaping () -> Void) -> some View {
        let problem = questions.isEmpty ? review.firstProblem : remindsOfQuestion ? "Answer the question first." : nil
        let nothingToAdd = questions.isEmpty && !review.items.isEmpty && review.plan()?.isEmpty == true
        return VStack(spacing: 8) {
            if let problem {
                Text(problem)
                    .font(.figtree(.subheadline, .semibold))
                    .foregroundStyle(Theme.accentLine)
                    .multilineTextAlignment(.center)
            } else if nothingToAdd {
                Text("Nothing changes in your timetable.").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
            }
            Button(nothingToAdd ? "Done" : "Looks right", action: onTap)
                .buttonStyle(PrimaryButtonStyle())
                .disabled((questions.isEmpty && problem != nil) || review.items.isEmpty || saving)
                .accessibilityFocused($focus, equals: .save)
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

private extension ImportReview.Item {
    var title: String {
        if !draft.name.isEmpty { return draft.name }
        return nameChoices.isEmpty ? "No name yet" : nameChoices.joined(separator: " or ") + "?"
    }

    /// In a question: "Is CHEM 110 Lab every week?"
    var label: String { draft.name.isEmpty ? "this class" : draft.name }
    var capitalLabel: String { draft.name.isEmpty ? "This class" : draft.name }

    /// "Mon, Wed", "Thu every 2 weeks", "Jan 7, 21".
    var daysText: String {
        if draft.howOften == .exactDays { return draft.dates.isEmpty ? "No days yet" : ClassText.dates(draft.dates) }
        return draft.weekdays.isEmpty ? "No day yet" : ClassText.days(draft.weekdays) + (draft.howOften == .everyTwoWeeks ? " every 2 weeks" : "")
    }

    /// "9:00 to 9:50", or "Tue, 8:30 to 9:20 · Fri, 9:30 to 10:20".
    var timesText: String {
        let slots = draft.times.slots(for: draft.meetingWeekdays())
        guard slots.count <= 1 else { return ClassText.summary(draft, showsEnd: true) }
        guard let start = slots.first?.startMinute ?? draft.startMinute else { return "No time yet" }
        guard let end = slots.isEmpty ? draft.endMinute : slots[0].endMinute else { return "\(ClassText.time(start)), no end yet" }
        return ClassText.timeRange(start, end)
    }

    /// What there is to look at when something could be wrong: with its dates, when those are the question.
    var checkText: String {
        let dates = notes.contains(.ownDates) && draft.howOften != .exactDays && (hasOwnStart || hasOwnEnd)
        let term = hasOwnStart ? ClassText.term(draft.termStart, hasOwnEnd ? draft.termEnd : nil) : "Until \(ClassText.date(draft.termEnd))"
        return ClassText.summary(draft, showsEnd: true) + (dates ? "\n\(term)" : "")
    }

    /// Why it won't be added.
    var skippedText: String? {
        guard isSkipped else { return nil }
        return decision == .skip ? "We’ll leave yours as it is" : partOf != nil ? "Part of the change to this class" : "Already in your timetable"
    }
}

/// One answer to a question.
private struct Answer {
    var title: String
    var action: () -> Void

    init(_ title: String, _ action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
}

/// Two beside each other when the words fit, else one under the other. The likely answer is filled; where none is
/// (`hasMain` false) they all look the same.
private struct AnswerButtons: View {
    var answers: [Answer]
    var stacked: Bool
    var hasMain: Bool

    init(_ answers: [Answer], stacked: Bool = false, hasMain: Bool = true) {
        self.answers = answers
        self.stacked = stacked
        self.hasMain = hasMain
    }

    var body: some View {
        if stacked || answers.count > 2 {
            VStack(spacing: 8) { buttons }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
    }

    private var buttons: some View {
        ForEach(answers.indices, id: \.self) { n in
            let isMain = hasMain && n == 0
            Button(answers[n].title, action: answers[n].action)
                .buttonStyle(PillButtonStyle(fill: isMain ? Theme.accent : Theme.raised, text: isMain ? Theme.onAccent : Theme.ink, height: 46))
        }
    }
}

/// "BIO 201    Mon, Wed ›": 56 pt high, a tap opens it. With very large text the value goes under the name.
private struct ListRow: View {
    var title: String
    var value: String
    var detail: String?
    var showsLine: Bool
    var action: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Button(action: action) {
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    layout {
                        Text(title)
                            .font(.figtree(size: 17, .medium, relativeTo: .body))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !value.isEmpty {
                            Text(value)
                                .font(.figtree(.subheadline))
                                .foregroundStyle(Theme.inkMute)
                                .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                        }
                    }
                    if let detail {
                        Text(detail)
                            .font(.figtree(.subheadline))
                            .foregroundStyle(Theme.inkMute)
                            .multilineTextAlignment(.leading)
                    }
                }
                SVGIcon.chevronRight.stroked(size: 17, lineWidth: 2).foregroundStyle(Theme.inkMute)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Change it")
        .overlay(alignment: .bottom) {
            if showsLine { Rectangle().fill(Theme.line).frame(height: 1) }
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
                    Button("Use this day") {
                        picking = false   // after "Undo" it asks again
                        onPick(picked)
                    }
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
