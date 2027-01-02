import Foundation
import ClassDomain

/// The questions of the check screen, asked one at a time and in this order. While one is open nothing is saved.
/// Without any, `ImportReview.plan` has everything it needs.
extension ImportReview {
    enum Question: Hashable {
        /// "Is Chess club a class?"
        case isClass(String)
        /// Two codes: one is the class, the other its room.
        case name(String)
        /// Something couldn't be read, or can't be right. It's filled in by hand.
        case gap(String)
        /// One name at several times: one class, or several?
        case apart(String)
        case howOften(String)
        /// The classes that only have a start.
        case length([String])
        /// It's in the timetable already, but not quite like this.
        case have(String)
        /// Read like this, but it could be wrong: the classes with the same doubt together.
        case check([String])
        case lastDay(String)
        /// At the same time as a class in the timetable, or as another one in this import.
        case clash(String)
        case sameTime(String)
        case move(String, ImportedMove)
        case takenBack(String, FollowedMove)
        /// Days that can be marked "Not on": others see it.
        case cancelled(String, [CalendarDay])
        case missing(String, [CalendarDay])
        /// What we didn't take for a class, and names without a day or time.
        case leftOut([String])
        case unplaced([String])
        case term(first: Bool, last: Bool)

        /// The found classes it's about.
        var itemIDs: [String] {
            switch self {
            case .isClass(let id), .name(let id), .gap(let id), .apart(let id), .howOften(let id), .have(let id), .lastDay(let id), .clash(let id),
                 .sameTime(let id), .move(let id, _), .takenBack(let id, _), .cancelled(let id, _), .missing(let id, _):
                return [id]
            case .length(let ids), .check(let ids): return ids
            case .leftOut, .unplaced, .term: return []
            }
        }
    }

    /// Everything that is still open, the one to ask now first.
    var questions: [Question] {
        var out: [Question] = []
        let noEnd = withoutEnd.filter(needsEnd).isEmpty ? [] : withoutEnd.map(\.id)
        // What it is.
        for item in items {
            if !item.isSkipped, item.notes.contains(.maybeNotAClass) { out.append(.isClass(item.id)) }
            if !item.isSkipped, !item.nameChoices.isEmpty { out.append(.name(item.id)) }
            if gap(item) != nil { out.append(.gap(item.id)) }
            if canKeepApart(item), !isSettled(.apart(item.id)) { out.append(.apart(item.id)) }
            if asksHowOften(item), !item.isSkipped, item.draft.howOften == nil || !isSettled(.howOften(item.id)) { out.append(.howOften(item.id)) }
            if noEnd.first == item.id { out.append(.length(noEnd)) }
            if item.match != .new, !item.isSkipped, item.decision == nil || (item.decision == .replace && !canChange(item)) { out.append(.have(item.id)) }
        }
        // What was read.
        var checks: [(notes: Set<ImportNote>, ids: [String])] = []
        for item in items where !item.isSkipped {
            let notes = Set(item.notes.filter(\.needsCheck))
            guard !notes.isEmpty else { continue }
            if let i = checks.firstIndex(where: { $0.notes == notes }) { checks[i].ids.append(item.id) } else { checks.append((notes, [item.id])) }
        }
        out += checks.map { .check($0.ids) }
        // When it's on.
        for item in items {
            if asksLastDay(item) { out.append(.lastDay(item.id)) }
            if !item.isSkipped, item.clash != nil, !item.keepsClash { out.append(.clash(item.id)) }
            if !item.isSkipped, item.sameTimeAs != nil, !item.keepsSameTime { out.append(.sameTime(item.id)) }
            out += moves(item).filter { item.follows[$0.move] == nil }.map { .move(item.id, $0.move) }
            out += takenBack(item).filter { item.takesBack[$0.link] == nil }.map { .takenBack(item.id, $0.link) }
            let off = offDays(item)
            let days: [Question?] = [off.cancelled.isEmpty ? nil : Question.cancelled(item.id, off.cancelled), off.missing.isEmpty ? nil : .missing(item.id, off.missing)]
            out += days.compactMap { $0 }.filter { !isSettled($0) }
        }
        // What isn't in the list.
        let others = leftOut.filter { $0.canAdd && !isSettled(.leftOut([$0.id])) }.map(\.id)
        if !others.isEmpty { out.append(.leftOut(others)) }
        let names = unplaced.filter { !isSettled(.unplaced([$0])) }
        if !names.isEmpty { out.append(.unplaced(names)) }
        let term = Question.term(first: needsTermStart, last: needsTermEnd)
        let asksTerm = termProblem != nil || ((needsTermStart || needsTermEnd) && !isSettled(term))
        // Whatever else is in the way of saving is never left without a question.
        if termProblem == nil {
            for item in items where problem(item) != nil && !out.contains(where: { $0.itemIDs.contains(item.id) }) { out.append(.gap(item.id)) }
        }
        if asksTerm { out.append(term) }
        return out
    }

    /// How many of the found classes a question is about.
    static func classCount(_ questions: [Question]) -> Int { Set(questions.flatMap(\.itemIDs)).count }

    private func needsEnd(_ item: Item) -> Bool {
        if let lead = self.item(item.partOf), lead.decision != .skip { return lacksEnd(item) }
        return !item.isSkipped && (isTogether(item) ? lacksEnd(item) : true)
    }

    /// What has to be filled in by hand, ready to show. Not what has a question of its own.
    func gap(_ item: Item) -> String? {
        guard item.nameChoices.isEmpty else { return nil }
        if let lead = self.item(item.partOf), lead.decision != .skip { return isNameless(item) ? "Give the class a name." : nil }
        guard !item.isSkipped else { return nil }
        if isTogether(item) { return isNameless(item) ? "Give the class a name." : nil }
        var draft = item.draft
        if draft.howOften == nil { draft.howOften = .weekly }
        draft.times.fillEnds(length: 50)
        // Its dates are asked about later.
        draft.termEnd = max(draft.termEnd, draft.termStart)
        return draft.problem(calendar: calendar)
    }

    /// Why we ask how often it is.
    func howOftenDoubt(_ item: Item) -> HowOftenDoubt {
        TimetableImport.howOftenDoubt(item.source, lookedAt: lookedAt, today: today, calendar: calendar)
    }

    /// Every other week, and nothing says which week is next: that comes right after it.
    func asksWhichWeek(_ item: Item) -> Bool {
        item.draft.howOften == .everyTwoWeeks || (item.draft.howOften == nil && howOftenDoubt(item) == .saysEveryOther)
    }

    /// The next day in each of the two weeks it can be.
    func weekChoices(_ item: Item) -> [CalendarDay] { item.draft.twoWeekChoices(now: now, calendar: calendar) }

    // MARK: Answers

    /// An answer to "Is … every week?". "Every other" is only the whole answer when it was seen on a day: else we
    /// also have to know which week is next.
    mutating func setHowOften(_ id: String, _ answer: ClassDraft.HowOften) {
        guard let item = self.item(id) else { return }
        var draft = item.draft
        draft.howOften = answer
        if answer != .everyTwoWeeks || item.source.seenOn != nil { settle(.howOften(id)) }
        self.answer(id, with: draft)
    }

    /// Every other week, with this day in one of its weeks.
    mutating func setNextDay(_ id: String, _ day: CalendarDay) {
        guard var draft = item(id)?.draft else { return }
        (draft.howOften, draft.anchor) = (.everyTwoWeeks, day)
        settle(.howOften(id))
        answer(id, with: draft)
    }

    /// Only these days.
    mutating func setDays(_ id: String, _ days: Set<CalendarDay>) {
        guard var draft = item(id)?.draft, !days.isEmpty else { return }
        (draft.howOften, draft.dates) = (.exactDays, days)
        settle(.howOften(id))
        answer(id, with: draft)
    }

    /// "Yes, that's right": what was unsure no longer is.
    mutating func confirm(_ ids: [String]) {
        for id in ids { change(id) { $0.notes.removeAll(where: \.needsCheck) } }
    }

    mutating func confirmClass(_ id: String) { change(id) { $0.notes.removeAll { $0 == .maybeNotAClass } } }

    /// Days to mark "Not on", or not.
    mutating func markDays(_ question: Question, _ marks: Bool) {
        switch question {
        case .cancelled(let id, _): change(id) { $0.marksCancelled = marks }
        case .missing(let id, _): change(id) { $0.marksMissing = marks }
        default: return
        }
        settle(question)
    }

    /// Answered, with nothing that changes. What was left out is remembered one by one: adding one of them leaves the
    /// others asked about.
    mutating func settle(_ question: Question) {
        switch question {
        case .leftOut(let ids): settled.formUnion(ids.map { Question.leftOut([$0]) })
        case .unplaced(let names): settled.formUnion(names.map { Question.unplaced([$0]) })
        default: settled.insert(question)
        }
    }

    /// "Your term" in the list: its days can be changed again.
    mutating func askTermAgain() {
        settled = settled.filter { if case .term = $0 { return false } else { return true } }
    }

    private func isSettled(_ question: Question) -> Bool { settled.contains(question) }

    /// A name without a day or time, filled in by hand.
    mutating func addUnplaced(_ name: String, as draft: ClassDraft, lastDay: Date?) {
        unplaced.removeAll { $0 == name }
        add(draft, lastDay: lastDay)
    }
}
