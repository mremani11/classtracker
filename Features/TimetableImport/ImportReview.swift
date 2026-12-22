import Foundation
import ClassDomain

/// The check screen's state: what an import found, what the user changed, and what will be saved.
/// Pure values, so it can be tested; saving is `ImportSaver`.
struct ImportReview: Equatable {
    /// What to do with a class that's already in the timetable at another time.
    enum Decision: Hashable {
        case replace, keepBoth, skip
    }

    struct Item: Identifiable, Equatable {
        var id: String
        var draft: ClassDraft
        /// Asked in its own card ("How often is BIO lab?").
        var asksHowOften: Bool
        var notes: [ImportNote]
        /// Days it isn't in the calendar, and whether to mark them "Not on this week".
        var daysOff: [CalendarDay]
        var marksDaysOff = true
        /// The calendar says when it ends, so the term below doesn't apply.
        var hasOwnEnd: Bool
        var match: ImportMatch = .new
        var decision: Decision?

        /// Already there, or the user chose to leave the old one.
        var isSkipped: Bool {
            if case .duplicate = match { return true }
            return decision == .skip
        }

        var existingID: String? {
            switch match {
            case .new: return nil
            case .duplicate(let id), .differs(let id): return id
            }
        }
    }

    var items: [Item]
    var unplaced: [String]
    let existing: [TimetableEntry]
    /// One term for everything found.
    var termStart: Date
    var termEnd: Date
    private let calendar: Calendar
    private let now: Date

    init(result: TimetableImportResult, existing: [TimetableEntry], now: Date = .now, calendar: Calendar = .current) {
        let active = existing.filter { !$0.isArchived }
        let today = calendar.startOfDay(for: now)
        self.existing = active
        self.now = now
        self.calendar = calendar
        termStart = today
        // The same last day as the classes that are already there.
        let known = active.filter { !$0.recurrence.isExactDates }.map(\.termEnd).filter { $0 > now }.max()
        let end = known.map { calendar.startOfDay(for: $0) } ?? ClassDraft.defaultTermEnd(now: now, calendar: calendar)
        termEnd = end
        unplaced = result.unplaced
        items = result.classes.map { c in
            Item(id: c.id, draft: ClassDraft(imported: c, termStart: today, termEnd: end, calendar: calendar),
                 asksHowOften: c.recurrence == nil, notes: c.notes, daysOff: c.daysOff.filter { $0 >= CalendarDay(now, calendar: calendar) },
                 hasOwnEnd: c.lastDay != nil)
        }
        rematch()
    }

    // MARK: Duplicates

    /// Compares everything with the timetable again (after an edit). Each class that is already there is
    /// matched at most once, so a second meeting of BIO 201 isn't taken for a changed first one.
    mutating func rematch() {
        var free = existing.map {
            ExistingClass(id: $0.id, name: $0.name, weekdays: Set($0.weekdays), startMinute: $0.startMinute,
                          endMinute: $0.endMinute, recurrence: $0.recurrence)
        }
        var matches: [String: ImportMatch] = [:]
        for item in items {
            if case .duplicate(let id) = TimetableImport.match(plain(item), against: free, calendar: calendar) {
                matches[item.id] = .duplicate(existingID: id)
                free.removeAll { $0.id == id }
            }
        }
        for item in items where matches[item.id] == nil {
            let match = TimetableImport.match(plain(item), against: free, calendar: calendar)
            matches[item.id] = match
            if case .differs(let id) = match { free.removeAll { $0.id == id } }
        }
        for i in items.indices {
            let match = matches[items[i].id] ?? .new
            if match != items[i].match {
                items[i].match = match
                items[i].decision = nil
            }
        }
        let marked = TimetableImport.markSameTimes(items.map(plain))
        for (i, c) in marked.enumerated() { items[i].notes = c.notes }
    }

    private func plain(_ item: Item) -> ImportedClass {
        var c = ImportedClass(id: item.id, name: item.draft.name, weekdays: item.draft.weekdays, startMinute: item.draft.startMinute,
                              endMinute: item.draft.endMinute, recurrence: item.draft.recurrence(now: now, calendar: calendar))
        c.notes = item.notes
        return c
    }

    func existingClass(for item: Item) -> TimetableEntry? {
        item.existingID.flatMap { id in existing.first { $0.id == id } }
    }

    // MARK: Changes

    /// The user looked at it: what was unsure is now right.
    mutating func update(_ id: String, to draft: ClassDraft) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].draft = draft
        items[i].notes = []
        rematch()
    }

    mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
        rematch()
    }

    /// Adds a class typed in on this screen. Returns its id.
    @discardableResult
    mutating func add(_ draft: ClassDraft) -> String {
        let id = "added-\(UUID().uuidString)"
        items.append(Item(id: id, draft: draft, asksHowOften: false, notes: [], daysOff: [], hasOwnEnd: false))
        rematch()
        return id
    }

    /// Classes that have a start but no end.
    var withoutEnd: [Item] { items.filter { !$0.isSkipped && $0.draft.startMinute != nil && $0.draft.endMinute == nil } }

    /// "How long are your classes?": one answer for all that miss their end.
    mutating func setLength(_ minutes: Int) {
        for id in withoutEnd.map(\.id) {
            guard let i = items.firstIndex(where: { $0.id == id }), let start = items[i].draft.startMinute else { continue }
            items[i].draft.endMinute = min(start + minutes, 24 * 60 - 1)
        }
        rematch()
    }

    // MARK: Saving

    /// What still has to be answered before `item` can be saved. Nil = fine.
    func problem(_ item: Item) -> String? {
        if item.isSkipped { return nil }
        if let problem = item.draft.problem(calendar: calendar) { return problem }
        if case .differs = item.match, item.decision == nil { return "Choose what to do with the one you already have." }
        return nil
    }

    var termProblem: String? {
        termEnd < termStart && items.contains { !$0.isSkipped && !$0.hasOwnEnd && $0.draft.howOften != .exactDays }
            ? "The term must end after it starts." : nil
    }

    /// The first thing in the way, with the class it's about.
    var firstProblem: String? {
        if let termProblem { return termProblem }
        for item in items {
            guard let problem = problem(item) else { continue }
            return item.draft.name.isEmpty ? problem : "\(item.draft.name): \(problem.prefix(1).lowercased())\(problem.dropFirst())"
        }
        return nil
    }

    struct Plan: Equatable {
        /// New classes, with their room.
        var inserts: [Change] = []
        /// Classes that change, by the user's choice only. The entry carries the existing class's id.
        var updates: [Change] = []

        struct Change: Equatable {
            var entry: TimetableEntry
            var room: String
            /// To mark "Not on this week".
            var daysOff: [CalendarDay]
        }
    }

    /// Everything that will be saved, or nil while something still has to be answered.
    func plan(makeID: () -> String = { UUID().uuidString }) -> Plan? {
        guard firstProblem == nil else { return nil }
        var out = Plan()
        for item in items where !item.isSkipped {
            var draft = item.draft
            let old = item.decision == .replace ? existingClass(for: item) : nil
            if !item.hasOwnEnd { draft.termEnd = termEnd }
            draft.termStart = min(old?.termStart ?? termStart, draft.termEnd)
            // The import knows nothing about buildings: a changed class keeps the one it had.
            if let old { draft.placeID = old.placeID }
            guard let entry = draft.entry(id: old?.id ?? makeID(), now: now, calendar: calendar) else { return nil }
            let change = Plan.Change(entry: entry, room: draft.room, daysOff: item.marksDaysOff ? item.daysOff : [])
            if old == nil { out.inserts.append(change) } else { out.updates.append(change) }
        }
        return out
    }
}
