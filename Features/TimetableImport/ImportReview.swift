import Foundation
import ClassDomain

/// The check screen's state: what an import found, what the user changed, and what will be saved.
/// Pure values, so it can be tested; saving is `ImportSaver`.
///
/// Whatever could cost a point is asked, and `plan` is nil until it's answered: a class that differs from
/// the one in the timetable, two classes at once, a moved class, a last day nobody knows.
struct ImportReview: Equatable {
    /// What to do with a class that's already in the timetable, but not quite like this.
    enum Decision: Hashable {
        /// Change the saved one.
        case replace
        case keepBoth
        /// Leave the saved one as it is.
        case skip
    }

    struct Item: Identifiable, Equatable {
        var id: String
        var draft: ClassDraft
        /// Asked in its own card ("How often is BIO lab?").
        var asksHowOften: Bool
        var notes: [ImportNote]
        /// As it was found: the days it was seen, cancelled or moved.
        var source: ImportedClass
        /// Its first and last day come from the calendar or the user, not from the term below.
        var hasOwnStart = false
        var hasOwnEnd = false
        /// It ends before the term does, and we don't know when.
        var asksLastDay = false
        /// Codes to choose from: one is the class, the other its room.
        var nameChoices: [String] = []

        var match: ImportMatch = .new
        var decision: Decision?
        /// The user says it's this saved class, under another name.
        var sameAs: String?
        /// Another saved class at the same time, and whether both are right.
        var clash: String?
        var keepsClash = false
        /// Another class of this import at the same time, and whether both are right.
        var sameTimeAs: String?
        var keepsSameTime = false

        /// "Not on" for the days the calendar says are cancelled.
        var marksCancelled = true
        /// …and for days it just isn't there. The calendar doesn't say why, and the Crews see it, so the user
        /// switches it on.
        var marksMissing = false
        /// The answer for each class the calendar moved.
        var follows: [ImportedMove: Bool] = [:]

        /// Already there, or the user chose to leave the old one.
        var isSkipped: Bool {
            if case .duplicate = match { return true }
            return decision == .skip
        }

        var existingID: String? {
            switch match {
            case .new: return nil
            case .duplicate(let id), .otherDates(let id), .differs(let id): return id
            }
        }
    }

    /// Something we saw but don't take for a class.
    struct LeftOut: Identifiable, Equatable {
        var id: String
        var imported: ImportedClass
        /// Ready to show.
        var reason: String
        /// Not when it's over: there is nothing left to add.
        var canAdd: Bool
    }

    /// A class the calendar moved, as far as it still matters.
    struct Move: Hashable {
        var move: ImportedMove
        /// The old day still has to be marked "Not on".
        var needsMark: Bool
        /// The new day isn't in the timetable yet.
        var needsClass: Bool
    }

    private(set) var items: [Item] = []
    private(set) var leftOut: [LeftOut] = []
    var unplaced: [String]
    let existing: [TimetableEntry]
    /// One term for everything that has no dates of its own.
    private(set) var termStart: Date
    /// Nil until the user sets it: a picture never says when the term ends.
    private(set) var termEnd: Date?
    /// `termEnd` is that of the classes that are already there.
    private(set) var termEndIsFromClasses: Bool
    /// Days already marked "Not on", by class.
    private let marked: [String: Set<CalendarDay>]
    private let lookedAt: ClosedRange<CalendarDay>?
    private let calendar: Calendar
    private let now: Date
    private let today: CalendarDay

    init(result: TimetableImportResult, existing: [TimetableEntry], marked: [String: Set<CalendarDay>] = [:], now: Date = .now,
         calendar: Calendar = .current) {
        let active = existing.filter { !$0.isArchived }
        self.existing = active
        self.marked = marked
        self.now = now
        self.calendar = calendar
        lookedAt = result.lookedAt
        today = CalendarDay(now, calendar: calendar)
        termStart = calendar.startOfDay(for: now)
        // The same last day as the classes that are already there, unless their term is nearly over.
        let soon = calendar.date(byAdding: .day, value: 21, to: now) ?? now
        let known = active.filter { !$0.recurrence.isExactDates }.map(\.termEnd).filter { $0 > soon }.max()
        termEnd = known.map { calendar.startOfDay(for: $0) }
        termEndIsFromClasses = known != nil
        unplaced = result.unplaced
        for c in result.classes {
            if let last = Self.over(c, today: today, calendar: calendar) {
                let text = last.date(in: calendar).map(ClassText.shortDay) ?? ""
                leftOut.append(LeftOut(id: "over-\(c.id)", imported: c, reason: "It’s over: the last one was on \(text)", canAdd: false))
            } else {
                items.append(item(c))
            }
        }
        for c in result.leftOut {
            let reason = c.notes.first { $0 == .cancelled || $0 == .notAClass }?.message ?? ""
            leftOut.append(LeftOut(id: "out-\(c.id)", imported: c, reason: reason, canAdd: true))
        }
        rematch()
    }

    /// The last day of a class that has no classes left.
    private static func over(_ c: ImportedClass, today: CalendarDay, calendar: Calendar) -> CalendarDay? {
        guard !c.moves.contains(where: { $0.to >= today }) else { return nil }
        if case .dates(let days)? = c.recurrence { return days.last.flatMap { $0 < today ? $0 : nil } }
        guard let last = c.lastDay else { return nil }
        let left = ClassDays.all(weekdays: c.weekdays, recurrence: c.recurrence ?? .weekly, from: max(today, c.firstDay ?? today), to: last,
                                 calendar: calendar)
        return left.isEmpty ? last : nil
    }

    private func item(_ found: ImportedClass) -> Item {
        var c = found
        // A class seen only on the day it was moved to: a move of the one we have.
        if let from = c.replaces, let to = c.seenDays.first, let start = c.startMinute,
           let old = existing.first(where: { TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name) && days($0, from, from) == [from] }) {
            c = ImportedClass(id: found.id, name: old.name, weekdays: Set(old.weekdays), startMinute: old.startMinute, endMinute: old.endMinute,
                              recurrence: old.recurrence)
            c.moves = [ImportedMove(from: from, to: to, startMinute: start, endMinute: found.endMinute, room: found.room)]
        }
        var draft = ClassDraft(imported: c, termStart: termStart, termEnd: termEnd ?? ClassDraft.defaultTermEnd(now: now, calendar: calendar),
                               calendar: calendar)
        draft.termStart = max(draft.termStart, calendar.startOfDay(for: now))
        return Item(id: c.id, draft: draft, asksHowOften: c.recurrence == nil, notes: c.notes.filter { if case .sameTime = $0 { return false } else { return true } }, source: c, hasOwnStart: c.firstDay != nil,
                    hasOwnEnd: c.lastDay != nil, asksLastDay: c.asksLastDay && c.lastDay == nil, nameChoices: c.nameChoices)
    }

    // MARK: Compared with the timetable

    /// The days a saved class meets, both ends included.
    private func days(_ e: TimetableEntry, _ from: CalendarDay, _ to: CalendarDay) -> [CalendarDay] {
        let first = CalendarDay(e.termStart, calendar: calendar), last = CalendarDay(e.termEnd, calendar: calendar)
        return ClassDays.all(weekdays: Set(e.weekdays), recurrence: e.recurrence, from: max(from, first), to: min(to, last), calendar: calendar)
    }

    private func plainExisting(_ e: TimetableEntry) -> ExistingClass {
        ExistingClass(id: e.id, name: e.name, weekdays: Set(e.weekdays), startMinute: e.startMinute, endMinute: e.endMinute,
                      recurrence: e.recurrence, firstDay: CalendarDay(e.termStart, calendar: calendar), lastDay: CalendarDay(e.termEnd, calendar: calendar))
    }

    /// Compares everything with the timetable and with each other again (after an edit or an answer). Each
    /// class that is already there is matched at most once, so a second meeting of BIO 201 isn't taken for
    /// a changed first one.
    mutating func rematch() {
        var free = existing.map(plainExisting)
        var matches: [String: ImportMatch] = [:]
        for item in items {
            guard let id = item.sameAs, let old = free.first(where: { $0.id == id }) else { continue }
            let match = match(item, [old])
            matches[item.id] = match == .new ? .differs(existingID: id) : match
            free.removeAll { $0.id == id }
        }
        for sameSlot in [true, false] {
            for item in items where matches[item.id] == nil {
                let match = match(item, free)
                switch match {
                case .duplicate(let id), .otherDates(let id):
                    matches[item.id] = match
                    free.removeAll { $0.id == id }
                case .differs(let id) where !sameSlot:
                    matches[item.id] = match
                    free.removeAll { $0.id == id }
                default: break
                }
            }
        }
        for i in items.indices {
            let match = matches[items[i].id] ?? .new
            if match != items[i].match {
                items[i].match = match
                items[i].decision = nil
            }
        }

        // Saved classes that stay, against what will be added or changed.
        let changing = Set(items.filter { $0.decision == .replace }.compactMap(\.existingID))
        for i in items.indices {
            let item = items[i]
            let others = existing.filter { !changing.contains($0.id) && $0.id != item.existingID }
            let clash = item.isSkipped ? nil : TimetableImport.clashes(plain(item), with: others.map(plainExisting), calendar: calendar).first?.id
            if clash != item.clash {
                items[i].clash = clash
                items[i].keepsClash = false
            }
        }
        for i in items.indices {
            let other = items[i].isSkipped ? nil : items[..<i].first { !$0.isSkipped && TimetableImport.meetTogether(plain($0), plain(items[i]), calendar: calendar) }?.id
            if other != items[i].sameTimeAs {
                items[i].sameTimeAs = other
                items[i].keepsSameTime = false
            }
        }
    }

    private func match(_ item: Item, _ against: [ExistingClass]) -> ImportMatch {
        TimetableImport.match(plain(item), against: against, knowsFirstDay: item.hasOwnStart, knowsLastDay: item.hasOwnEnd, calendar: calendar)
    }

    private func plain(_ item: Item) -> ImportedClass {
        let name = item.sameAs.flatMap { id in existing.first { $0.id == id }?.name } ?? item.draft.name
        var c = ImportedClass(id: item.id, name: name, weekdays: item.draft.weekdays, startMinute: item.draft.startMinute,
                              endMinute: item.draft.endMinute, recurrence: item.draft.recurrence(now: now, calendar: calendar))
        c.firstDay = max(CalendarDay(item.draft.termStart, calendar: calendar), today)
        c.lastDay = lastDay(item)
        return c
    }

    /// Nil while nobody knows.
    private func lastDay(_ item: Item) -> CalendarDay? {
        if item.hasOwnEnd { return CalendarDay(item.draft.termEnd, calendar: calendar) }
        return item.asksLastDay ? nil : termEnd.map { CalendarDay($0, calendar: calendar) }
    }

    /// Its last day as far as anybody knows.
    func shownLastDay(_ item: Item) -> Date? {
        item.hasOwnEnd ? item.draft.termEnd : item.asksLastDay ? nil : termEnd
    }

    func existingClass(for item: Item) -> TimetableEntry? { entry(item.existingID) }
    func clashingClass(for item: Item) -> TimetableEntry? { entry(item.clash) }
    private func entry(_ id: String?) -> TimetableEntry? { id.flatMap { id in existing.first { $0.id == id } } }
    func item(_ id: String?) -> Item? { id.flatMap { id in items.first { $0.id == id } } }

    // MARK: Days that aren't on

    /// The class is on that day once this is saved: the saved one, the found one, or the saved one until the
    /// found one starts.
    private func isOn(_ item: Item, _ day: CalendarDay) -> Bool {
        let c = plain(item)
        if let old = existingClass(for: item), days(old, day, day) == [day],
           item.isSkipped || (item.decision == .replace && day < (c.firstDay ?? day)) { return true }
        guard !item.isSkipped else { return false }
        return !ClassDays.all(weekdays: c.weekdays, recurrence: c.recurrence ?? .weekly, from: max(day, c.firstDay ?? day),
                              to: min(day, c.lastDay ?? day), calendar: calendar).isEmpty
    }

    private func isOver(_ e: TimetableEntry, on day: CalendarDay) -> Bool {
        day < today || (day == today && e.endMinute <= ClassText.minute(of: now, calendar: calendar))
    }

    /// Can still be marked: not over, and not marked yet.
    private func canMark(_ item: Item, _ day: CalendarDay) -> Bool {
        if day < today { return false }
        if day == today, let end = item.draft.endMinute ?? item.draft.startMinute, end <= ClassText.minute(of: now, calendar: calendar) { return false }
        return !(item.existingID.map { marked[$0, default: []].contains(day) } ?? false)
    }

    /// Days the calendar says are cancelled, and days it doesn't have. Also for a class that is already in
    /// the timetable: that's what importing again is for.
    func offDays(_ item: Item) -> (cancelled: [CalendarDay], missing: [CalendarDay]) {
        func open(_ days: Set<CalendarDay>) -> [CalendarDay] { days.filter { canMark(item, $0) && isOn(item, $0) }.sorted() }
        let cancelled = Set(item.source.cancelledDays)
        var missing = Set(item.source.daysOff)
        if let lookedAt, let old = existingClass(for: item) {
            // Everything we saw of this class, at any time.
            let key = TimetableImport.nameKey(item.draft.name)
            let all = items.filter { $0.id == item.id || $0.existingID == old.id || TimetableImport.nameKey($0.draft.name) == key }.map(\.source)
            let accounted = Set(all.flatMap { $0.seenDays + $0.cancelledDays + $0.moves.map(\.from) })
            let until = min(lookedAt.upperBound, item.source.lastDay ?? lookedAt.upperBound)
            missing.formUnion(Set(days(old, lookedAt.lowerBound, until)).subtracting(accounted))
        }
        return (open(cancelled), open(missing.subtracting(cancelled)))
    }

    /// The moved classes that still need an answer or a change.
    func moves(_ item: Item) -> [Move] {
        let names = Set([item.draft.name, existingClass(for: item)?.name ?? ""].map(TimetableImport.nameKey))
        return item.source.moves.compactMap { m in
            let isThere = existing.contains { e in
                names.contains(TimetableImport.nameKey(e.name)) && e.startMinute == m.startMinute && days(e, m.to, m.to) == [m.to]
            }
            let isOver = m.to < today || (m.to == today && (m.endMinute ?? m.startMinute) <= ClassText.minute(of: now, calendar: calendar))
            let move = Move(move: m, needsMark: canMark(item, m.from) && isOn(item, m.from), needsClass: !isThere && !isOver)
            return move.needsMark || move.needsClass ? move : nil
        }
    }

    // MARK: Changes

    /// The user looked at it: what was unsure is now right.
    ///
    /// - Parameter lastDay: the last day as it was in the form; nil = still not set.
    mutating func update(_ id: String, to draft: ClassDraft, lastDay: Date? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let old = items[i].draft
        var draft = draft
        if let lastDay {
            draft.termEnd = calendar.startOfDay(for: lastDay)
            if shownLastDay(items[i]) == nil { ownEnd(i) }
        }
        // Dates changed by hand are this class's own.
        if draft.termStart != old.termStart { items[i].hasOwnStart = true }
        if draft.termEnd != old.termEnd { ownEnd(i) }
        if draft.name != old.name { items[i].nameChoices = [] }
        items[i].draft = draft
        items[i].notes = []
        rematch()
    }

    /// A question of the "How often is …?" card.
    mutating func answer(_ id: String, with draft: ClassDraft) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].draft = draft
        rematch()
    }

    /// Changes one row: an answer or a switch.
    mutating func change(_ id: String, _ body: (inout Item) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        body(&items[i])
        rematch()
    }

    mutating func setLastDay(_ id: String, _ day: Date) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].draft.termEnd = calendar.startOfDay(for: day)
        ownEnd(i)
        rematch()
    }

    private mutating func ownEnd(_ i: Int) {
        items[i].hasOwnEnd = true
        items[i].asksLastDay = false
    }

    mutating func setTerm(start: Date? = nil, end: Date? = nil) {
        if let start { termStart = calendar.startOfDay(for: start) }
        if let end {
            termEnd = calendar.startOfDay(for: end)
            termEndIsFromClasses = false
        }
        for i in items.indices {
            if !items[i].hasOwnStart { items[i].draft.termStart = termStart }
            if !items[i].hasOwnEnd, let termEnd { items[i].draft.termEnd = termEnd }
        }
        rematch()
    }

    /// Which of two codes is the class; the other one is its room.
    mutating func chooseName(_ id: String, _ name: String) {
        change(id) { item in
            if item.draft.room.isEmpty { item.draft.room = item.nameChoices.first { $0 != name } ?? "" }
            item.draft.name = name
            item.nameChoices = []
        }
    }

    /// Both codes are classes, at the same time.
    mutating func chooseAllNames(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), let first = items[i].nameChoices.first else { return }
        let names = items[i].nameChoices
        items[i].draft.name = first
        items[i].nameChoices = []
        let copies = names.dropFirst().enumerated().map { n, name -> Item in
            var copy = items[i]
            copy.id = "\(id)-\(n + 2)"
            copy.draft.name = name
            return copy
        }
        items.insert(contentsOf: copies, at: i + 1)
        rematch()
        for copy in copies { change(copy.id) { $0.keepsSameTime = true } }
    }

    mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
        rematch()
    }

    /// Adds a class typed in on this screen. Returns its id.
    @discardableResult
    mutating func add(_ draft: ClassDraft, lastDay: Date? = nil) -> String {
        let id = "added-\(UUID().uuidString)"
        var draft = draft
        let last = lastDay.map(calendar.startOfDay(for:))
        if let last { draft.termEnd = last }
        items.append(Item(id: id, draft: draft, asksHowOften: false, notes: [],
                          source: ImportedClass(id: id, name: draft.name, weekdays: [], startMinute: nil, endMinute: nil),
                          hasOwnStart: calendar.startOfDay(for: draft.termStart) != termStart, hasOwnEnd: last != nil && last != termEnd))
        rematch()
        return id
    }

    /// "That is a class": something we left out.
    mutating func addLeftOut(_ id: String) {
        guard let i = leftOut.firstIndex(where: { $0.id == id && $0.canAdd }) else { return }
        var c = leftOut.remove(at: i).imported
        c.id = id
        c.notes.removeAll { $0 == .cancelled || $0 == .notAClass }
        items.append(item(c))
        rematch()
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
        if !item.isSkipped {
            if !item.nameChoices.isEmpty { return "Choose which one is the class." }
            if let problem = item.draft.problem(calendar: calendar) { return problem }
            if item.asksLastDay && item.draft.howOften != .exactDays { return "Set its last day." }
            if item.match != .new, item.decision == nil { return "Choose what to do with the one you already have." }
            if item.clash != nil && !item.keepsClash { return "It’s at the same time as a class you have. Choose what to do." }
            if item.sameTimeAs != nil && !item.keepsSameTime { return "It’s at the same time as another one. Choose what to do." }
        }
        if moves(item).contains(where: { item.follows[$0.move] == nil }) { return "Say if you follow the change in your calendar." }
        return nil
    }

    private func usesTerm(_ item: Item) -> Bool { !item.isSkipped && item.draft.howOften != .exactDays }
    /// Does anything still need the first or last day of the term?
    var needsTermStart: Bool { items.contains { usesTerm($0) && !$0.hasOwnStart } }
    var needsTermEnd: Bool { items.contains { usesTerm($0) && !$0.hasOwnEnd && !$0.asksLastDay } }

    var termProblem: String? {
        guard needsTermEnd else { return nil }
        guard let termEnd else { return "Set the last day of your term." }
        return needsTermStart && termEnd < termStart ? "The term must end after it starts." : nil
    }

    /// The first thing in the way, with the class it's about.
    var firstProblem: String? {
        for item in items {
            guard let problem = problem(item) else { continue }
            return item.draft.name.isEmpty ? problem : "\(item.draft.name): \(problem.prefix(1).lowercased())\(problem.dropFirst())"
        }
        return termProblem
    }

    struct Plan: Equatable {
        /// New classes, with their room.
        var inserts: [Change] = []
        /// Classes that change, by the user's choice only. The entry carries the existing class's id.
        var updates: [Change] = []
        /// Days to mark "Not on".
        var marks: [Mark] = []

        struct Change: Equatable {
            var entry: TimetableEntry
            var room: String
        }

        struct Mark: Equatable {
            var day: CalendarDay
            /// The class that is on that day: one of these.
            var classIDs: [String]
            var name: String
        }

        var isEmpty: Bool { inserts.isEmpty && updates.isEmpty && marks.isEmpty }
    }

    /// Everything that will be saved, or nil while something still has to be answered.
    func plan(makeID: () -> String = { UUID().uuidString }) -> Plan? {
        guard firstProblem == nil else { return nil }
        var out = Plan()
        for item in items {
            let old = existingClass(for: item)
            var ids = old.map { [$0.id] } ?? []
            var placeID = ClassMeeting.noPlaceID
            if !item.isSkipped {
                var draft = item.draft
                // The import knows nothing about buildings: a changed class keeps the one it had.
                if let old, item.decision == .replace {
                    draft.placeID = old.placeID
                    placeID = old.placeID
                    if item.sameAs != nil { draft.name = old.name }
                    guard let changes = replace(old, with: draft, item, makeID) else { return nil }
                    out.updates += changes.updates
                    out.inserts += changes.inserts
                    ids += changes.inserts.map(\.entry.id)
                } else {
                    guard let entry = draft.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
                    out.inserts.append(Plan.Change(entry: entry, room: draft.room))
                    ids = [entry.id]
                }
            }
            let name = item.isSkipped ? old?.name ?? item.draft.name : item.draft.name
            let off = offDays(item)
            var days = (item.marksCancelled ? off.cancelled : []) + (item.marksMissing ? off.missing : [])

            let followed = moves(item).filter { item.follows[$0.move] == true }
            days += followed.filter(\.needsMark).map(\.move.from)
            out.marks += Set(days).sorted().map { Plan.Mark(day: $0, classIDs: ids, name: name) }
            // The moved classes at one time are one class with exact days.
            let extra = Dictionary(grouping: followed.filter(\.needsClass).map(\.move)) { [$0.startMinute, $0.endMinute ?? -1] }
            for moves in extra.values.sorted(by: { $0[0].to < $1[0].to }) {
                var draft = item.draft
                draft.name = name
                draft.placeID = old?.placeID ?? placeID
                draft.startMinute = moves[0].startMinute
                draft.endMinute = moves[0].endMinute ?? min(moves[0].startMinute + 50, 24 * 60 - 1)
                draft.howOften = .exactDays
                draft.dates = Set(moves.map(\.to))
                draft.weekdays = Set(moves.compactMap { $0.to.weekday(in: calendar) })
                let days = draft.dates.compactMap { $0.date(in: calendar) }
                draft.termStart = days.min() ?? draft.termStart
                draft.termEnd = days.max() ?? draft.termEnd
                guard let entry = draft.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
                out.inserts.append(Plan.Change(entry: entry, room: moves[0].room ?? ""))
            }
        }
        return out
    }

    /// "Change mine". Past classes stay as they were in every case (`TimetableConversion.applyEdit`).
    private func replace(_ old: TimetableEntry, with draft: ClassDraft, _ item: Item, _ makeID: () -> String) -> Plan? {
        var draft = draft
        if case .otherDates = item.match {
            // Only its dates change.
            var entry = old
            entry.termStart = min(old.termStart, draft.termStart)
            entry.termEnd = draft.termEnd
            return Plan(updates: [Plan.Change(entry: entry, room: "")])
        }
        let first = CalendarDay(draft.termStart, calendar: calendar)
        if item.hasOwnStart, first > today, let before = calendar.date(byAdding: .day, value: -1, to: draft.termStart),
           days(old, today, CalendarDay(before, calendar: calendar)).contains(where: { !isOver(old, on: $0) }) {
            // The new time starts later: until then the old one goes on, as a class of its own.
            var until = old
            until.termEnd = min(old.termEnd, before)
            guard let entry = draft.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
            return Plan(inserts: [Plan.Change(entry: entry, room: draft.room)], updates: [Plan.Change(entry: until, room: "")])
        }
        if !item.hasOwnStart || first <= today { draft.termStart = min(old.termStart, draft.termStart) }
        guard let entry = draft.entry(id: old.id, now: now, calendar: calendar) else { return nil }
        return Plan(updates: [Plan.Change(entry: entry, room: draft.room)])
    }
}
