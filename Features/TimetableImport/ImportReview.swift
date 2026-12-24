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
        /// Found at different times on different days and taken as one class: what it was made of.
        var joined: [ImportedClass] = []
        /// "Keep them apart": one of those parts, while the timetable may have them as one class. It's compared with
        /// its own days of that class only (`mine`), and "Change mine" makes those days a class of their own.
        var isApart = false
        /// The days of the saved class this part is about.
        fileprivate(set) var mine: Set<Int> = []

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
        /// …and for each day added for an earlier move that the calendar has taken back.
        var takesBack: [FollowedMove: Bool] = [:]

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
        /// It was moved before, and this is the day added for that: it goes.
        var replaces: FollowedMove?
        /// It was moved before to a day that has been, which stays.
        var alsoOn: CalendarDay?
    }

    /// A move the user followed, which the calendar has taken back.
    struct TakenBack: Hashable {
        enum Reason: Hashable {
            /// It's on its usual day again.
            case putBack
            case cancelled
            /// It isn't on the new day any more.
            case gone
        }

        var link: FollowedMove
        var reason: Reason
        /// The usual day is marked "Not on" and goes back on.
        var unmarks: Bool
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
    /// Moves the user followed in an earlier import.
    private let followed: [FollowedMove]
    private let lookedAt: ClosedRange<CalendarDay>?
    private let calendar: Calendar
    private let now: Date
    private let today: CalendarDay

    init(result: TimetableImportResult, existing: [TimetableEntry], marked: [String: Set<CalendarDay>] = [:], followed: [FollowedMove] = [],
         now: Date = .now, calendar: Calendar = .current) {
        let active = existing.filter { !$0.isArchived }
        self.existing = active
        self.marked = marked
        self.followed = followed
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
        // The same class at other times on other days is one class.
        let current = active.map(plainExisting).filter { e in e.lastDay >= today && !followed.contains { $0.addedID == e.id } }
        for c in TimetableImport.joinedByDay(result.classes, existing: current, calendar: calendar) {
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
            c.dayTimes = old.dayTimes
            c.moves = [ImportedMove(from: from, to: to, startMinute: start, endMinute: found.endMinute, room: found.room)]
        }
        var draft = ClassDraft(imported: c, termStart: termStart, termEnd: termEnd ?? ClassDraft.defaultTermEnd(now: now, calendar: calendar),
                               calendar: calendar)
        draft.termStart = max(draft.termStart, calendar.startOfDay(for: now))
        return Item(id: c.id, draft: draft, asksHowOften: c.recurrence == nil, notes: c.notes.filter { if case .sameTime = $0 { return false } else { return true } }, source: c, hasOwnStart: c.firstDay != nil,
                    hasOwnEnd: c.lastDay != nil, asksLastDay: c.asksLastDay && c.lastDay == nil, nameChoices: c.nameChoices, joined: c.parts)
    }

    // MARK: Compared with the timetable

    /// The days a saved class meets, both ends included.
    private func days(_ e: TimetableEntry, _ from: CalendarDay, _ to: CalendarDay) -> [CalendarDay] {
        let first = CalendarDay(e.termStart, calendar: calendar), last = CalendarDay(e.termEnd, calendar: calendar)
        return ClassDays.all(weekdays: Set(e.weekdays), recurrence: e.recurrence, from: max(from, first), to: min(to, last), calendar: calendar)
    }

    private func plainExisting(_ e: TimetableEntry) -> ExistingClass {
        ExistingClass(id: e.id, name: e.name, weekdays: Set(e.weekdays), startMinute: e.startMinute, endMinute: e.endMinute, dayTimes: e.dayTimes,
                      recurrence: e.recurrence, firstDay: CalendarDay(e.termStart, calendar: calendar), lastDay: CalendarDay(e.termEnd, calendar: calendar))
    }

    /// Compares everything with the timetable and with each other again (after an edit or an answer). Each
    /// class that is already there is matched at most once, so a second meeting of BIO 201 isn't taken for
    /// a changed first one.
    mutating func rematch() {
        var free = existing.map(plainExisting)
        var matches: [String: ImportMatch] = [:]
        let mineBefore = items.map(\.mine)
        for item in items {
            guard let id = item.sameAs, let old = free.first(where: { $0.id == id }) else { continue }
            let match = match(item, [old])
            matches[item.id] = match == .new ? .differs(existingID: id) : match
            free.removeAll { $0.id == id }
        }
        // A day added for a move belongs to its class: it isn't another BIO 201 to compare with.
        let added = Set(followed.map(\.addedID))
        free.removeAll { added.contains($0.id) }
        compareApart(&free, &matches)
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
            if match != items[i].match || items[i].mine != mineBefore[i] {
                items[i].match = match
                items[i].decision = nil
            }
        }

        // Saved classes that stay, against what will be added or changed.
        let changing = Set(items.filter { $0.decision == .replace }.compactMap(\.existingID))
        let staying = existing.compactMap { changing.contains($0.id) ? rest(of: $0) : $0 }
        for i in items.indices {
            let item = items[i]
            let others = staying.filter { $0.id != item.existingID }
            let clash = item.isSkipped ? nil : TimetableImport.clashes(planned(item), with: others.map(plainExisting), calendar: calendar).first?.id
            if clash != item.clash {
                items[i].clash = clash
                items[i].keepsClash = false
            }
        }
        for i in items.indices {
            let other = items[i].isSkipped ? nil : items[..<i].first { !$0.isSkipped && TimetableImport.meetTogether(planned($0), planned(items[i]), calendar: calendar) }?.id
            if other != items[i].sameTimeAs {
                items[i].sameTimeAs = other
                items[i].keepsSameTime = false
            }
        }
    }

    /// The parts of a class that were kept apart, against a saved class that has them as one. Several parts can be
    /// about the same class, each about its own days, so that every changed day is asked about. A part on a day
    /// that class doesn't have is new; unless it has a day none of the parts has: then that day may have moved.
    private mutating func compareApart(_ free: inout [ExistingClass], _ matches: inout [String: ImportMatch]) {
        for i in items.indices { items[i].mine = [] }
        var used: Set<String> = [], asksDates: Set<String> = []
        for old in free {
            let parts = items.indices.filter {
                items[$0].isApart && matches[items[$0].id] == nil
                    && TimetableImport.nameKey(items[$0].draft.name) == TimetableImport.nameKey(old.name)
            }
            let days = weekdays(old)
            var left = days.subtracting(parts.flatMap { items[$0].draft.meetingWeekdays(calendar: calendar) })
            func compare(_ i: Int, _ mine: Set<Int>) -> Bool {
                var match = self.match(items[i], [only(mine, of: old)])
                if match == .new { return false }
                // Its dates are those of the whole class: one question.
                if case .otherDates = match, !asksDates.insert(old.id).inserted { match = .duplicate(existingID: old.id) }
                matches[items[i].id] = match
                items[i].mine = mine
                used.insert(old.id)
                return true
            }
            var others: [Int] = []
            for i in parts {
                let shared = days.intersection(items[i].draft.meetingWeekdays(calendar: calendar))
                if shared.isEmpty { others.append(i) } else { _ = compare(i, shared) }
            }
            for i in others where !left.isEmpty {
                if compare(i, left) { left = [] }
            }
        }
        free.removeAll { used.contains($0.id) }
    }

    private func weekdays(_ e: ExistingClass) -> Set<Int> { e.recurrence.dateWeekdays(calendar: calendar) ?? e.weekdays }

    /// Without the days of an exact-days class that fall on other weekdays.
    private func only(_ weekdays: Set<Int>, _ recurrence: MeetingRecurrence) -> MeetingRecurrence {
        guard case .dates(let days) = recurrence else { return recurrence }
        return .exactDates(days.filter { day in day.weekday(in: calendar).map { weekdays.contains($0) } ?? false })
    }

    private func only(_ weekdays: Set<Int>, of old: ExistingClass) -> ExistingClass {
        var out = old
        out.weekdays = weekdays
        out.recurrence = only(weekdays, old.recurrence)
        return out
    }

    private func only(_ weekdays: Set<Int>, of old: TimetableEntry) -> TimetableEntry {
        var out = old
        out.weekdays = weekdays.sorted()
        out.dayTimes = old.dayTimes.filter { weekdays.contains($0.key) }
        out.recurrence = only(weekdays, old.recurrence)
        return out
    }

    /// The parts that take their days out of the saved class `id`.
    private func leaving(_ id: String) -> [Item] {
        items.filter { item in
            if case .differs(id) = item.match { return !item.mine.isEmpty && item.decision == .replace }
            return false
        }
    }

    /// What stays of a saved class that changes: the days no part takes out. Nil: nothing, or all of it is changed.
    private func rest(of old: TimetableEntry) -> TimetableEntry? {
        guard items.contains(where: { !$0.mine.isEmpty && $0.existingID == old.id }) else { return nil }
        let days = (old.recurrence.dateWeekdays(calendar: calendar) ?? Set(old.weekdays)).subtracting(leaving(old.id).flatMap(\.mine))
        return days.isEmpty ? nil : only(days, of: old)
    }

    private func match(_ item: Item, _ against: [ExistingClass]) -> ImportMatch {
        TimetableImport.match(plain(item), against: against, knowsFirstDay: item.hasOwnStart, knowsLastDay: item.hasOwnEnd, calendar: calendar)
    }

    private func plain(_ item: Item) -> ImportedClass {
        let name = item.sameAs.flatMap { id in existing.first { $0.id == id }?.name } ?? item.draft.name
        var c = ImportedClass(id: item.id, name: name, weekdays: item.draft.weekdays, startMinute: item.draft.startMinute,
                              endMinute: item.draft.endMinute, recurrence: item.draft.recurrence(now: now, calendar: calendar))
        c.dayTimes = item.draft.dayTimes
        c.firstDay = max(CalendarDay(item.draft.termStart, calendar: calendar), today)
        c.lastDay = lastDay(item)
        return c
    }

    /// The same with the first day it will be saved with.
    private func planned(_ item: Item) -> ImportedClass {
        var c = plain(item)
        if let start = keptStart(item) { c.firstDay = max(CalendarDay(start, calendar: calendar), today) }
        return c
    }

    /// The first day of the saved class, when that one is changed and nothing says that it starts on another day.
    private func keptStart(_ item: Item) -> Date? {
        guard item.decision == .replace, !item.hasOwnStart else { return nil }
        return existingClass(for: item)?.termStart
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

    /// The dates that were found for a class that's already there, ready to show. A day we assumed (today, the
    /// end of the term) isn't called found.
    func foundDates(_ item: Item) -> String {
        let end = shownLastDay(item)
        switch (item.hasOwnStart, item.hasOwnEnd) {
        case (true, true): return "Found: \(ClassText.term(item.draft.termStart, end))"
        case (true, false): return "Found: from \(ClassText.date(item.draft.termStart))" + (end.map { "\nYour term: until \(ClassText.date($0))" } ?? "")
        case (false, true): return "Found: until \(ClassText.date(item.draft.termEnd))"
        case (false, false): return end.map { "Your term: until \(ClassText.date($0))" } ?? ""
        }
    }

    /// The saved class it's about; for a part that was kept apart, only its own days of it.
    func existingClass(for item: Item) -> TimetableEntry? {
        entry(item.existingID).map { item.mine.isEmpty ? $0 : only(item.mine, of: $0) }
    }
    func clashingClass(for item: Item) -> TimetableEntry? { entry(item.clash) }
    private func entry(_ id: String?) -> TimetableEntry? { id.flatMap { id in existing.first { $0.id == id } } }
    func item(_ id: String?) -> Item? { id.flatMap { id in items.first { $0.id == id } } }

    // MARK: Days that aren't on

    /// The class is on that day once this is saved: the saved one, the found one, or the saved one until the
    /// found one starts.
    private func isOn(_ item: Item, _ day: CalendarDay) -> Bool {
        let c = planned(item)
        if let old = existingClass(for: item), days(old, day, day) == [day],
           item.isSkipped || (item.decision == .replace && day < (c.firstDay ?? day)) { return true }
        guard !item.isSkipped else { return false }
        return !ClassDays.all(weekdays: c.weekdays, recurrence: c.recurrence ?? .weekly, from: max(day, c.firstDay ?? day),
                              to: min(day, c.lastDay ?? day), calendar: calendar).isEmpty
    }

    private func isOver(_ e: TimetableEntry, on day: CalendarDay) -> Bool {
        day < today || (day == today && (e.times.end(on: day.weekday(in: calendar)) ?? e.endMinute) <= ClassText.minute(of: now, calendar: calendar))
    }

    /// Can still be marked: not over, and not marked yet.
    private func canMark(_ item: Item, _ day: CalendarDay) -> Bool {
        if day < today { return false }
        if day == today, let end = usualEnd(item, day), end <= ClassText.minute(of: now, calendar: calendar) { return false }
        return !(item.existingID.map { marked[$0, default: []].contains(day) } ?? false)
    }

    /// When the class ends on that day, as far as it's known.
    private func usualEnd(_ item: Item, _ day: CalendarDay) -> Int? {
        let weekday = day.weekday(in: calendar)
        return item.draft.times.end(on: weekday) ?? item.draft.times.start(on: weekday)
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
        let current = links(item)
        return item.source.moves.compactMap { m in
            let link = current.first { $0.from == m.from }
            // The day we have for it, when the calendar has another one now.
            let replaces = link.flatMap { $0.to == m.to && $0.startMinute == m.startMinute && $0.endMinute == m.endMinute ? nil : $0 }
            let isThere = existing.contains { e in
                e.id != replaces?.addedID && names.contains(TimetableImport.nameKey(e.name)) && e.times.start(on: m.to.weekday(in: calendar)) == m.startMinute && days(e, m.to, m.to) == [m.to]
            }
            let isOver = m.to < today || (m.to == today && (m.endMinute ?? m.startMinute) <= ClassText.minute(of: now, calendar: calendar))
            var move = Move(move: m, needsMark: canMark(item, m.from) && isOn(item, m.from), needsClass: !isThere && !isOver, replaces: replaces)
            if link == nil, move.needsClass { move.alsoOn = links(item, thatHaveBeen: true).first { $0.from == m.from && $0.to != m.to }?.to }
            return move.needsMark || move.needsClass || replaces != nil ? move : nil
        }
    }

    // MARK: Moves that were followed before

    /// The days added for this class in an earlier import that can still change. A day that has been, or whose
    /// class has begun, never does. One the user deleted or changed is theirs.
    private func links(_ item: Item, thatHaveBeen: Bool = false) -> [FollowedMove] {
        followed.filter { link in
            guard let added = entry(link.addedID), case .dates(let days) = added.recurrence, days.contains(link.to),
                  let day = link.to.date(in: calendar), isAbout(link, item) else { return false }
            return (TimetableConversion.cutoverDay(added, now: now, calendar: calendar) > day) == thatHaveBeen
        }
    }

    private func isAbout(_ link: FollowedMove, _ item: Item) -> Bool {
        if let owner = items.first(where: { $0.existingID == link.classID }) { return owner.id == item.id }
        // The class has another id by now: the one at that day and time.
        guard let name = entry(link.addedID)?.name, let weekday = link.from.weekday(in: calendar) else { return false }
        return items.first {
            TimetableImport.nameKey($0.draft.name) == TimetableImport.nameKey(name) && $0.draft.weekdays.contains(weekday)
                && $0.draft.times.start(on: weekday) == link.usualStart
        }?.id == item.id
    }

    /// Followed moves the calendar has taken back: the class is on its usual day again, cancelled, or gone.
    /// Only when we looked at one of its two days.
    func takenBack(_ item: Item) -> [TakenBack] {
        guard let lookedAt else { return [] }
        let key = TimetableImport.nameKey(item.draft.name)
        let all = items.filter { $0.id == item.id || TimetableImport.nameKey($0.draft.name) == key }.map(\.source)
        return links(item).compactMap { link in
            // Still moved, or on that day as a plain event.
            guard !all.contains(where: { c in
                c.moves.contains { $0.from == link.from } || c.replaces == link.from || (c.times.start(on: link.to.weekday(in: calendar)) == link.startMinute && c.seenDays.contains(link.to))
            }) else { return nil }
            if item.source.seenDays.contains(link.from) {
                let isMarked = [link.classID, item.existingID].contains { $0.map { marked[$0, default: []].contains(link.from) } ?? false }
                let isPast = link.from < today || (link.from == today && (usualEnd(item, link.from) ?? link.usualStart) <= ClassText.minute(of: now, calendar: calendar))
                return TakenBack(link: link, reason: .putBack, unmarks: isMarked && !isPast)
            }
            if item.source.cancelledDays.contains(link.from) { return TakenBack(link: link, reason: .cancelled, unmarks: false) }
            guard lookedAt.contains(link.from) || lookedAt.contains(link.to) else { return nil }
            return TakenBack(link: link, reason: .gone, unmarks: false)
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
        items[i].joined = []   // they said what it is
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

    /// "They’re different classes": a lecture and its lab can have the same name.
    mutating func keepApart(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].joined.count > 1 else { return }
        let apart = items[i].joined.map { part -> Item in
            var one = item(part)
            one.isApart = true
            return one
        }
        items.replaceSubrange(i...i, with: apart)
        rematch()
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
    var withoutEnd: [Item] { items.filter { !$0.isSkipped && $0.draft.times.missesEnd(for: $0.draft.meetingWeekdays(calendar: calendar)) } }

    /// "How long are your classes?": one answer for all that miss their end.
    mutating func setLength(_ minutes: Int) {
        for id in withoutEnd.map(\.id) {
            guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
            items[i].draft.times.fillEnds(length: minutes)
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
            if let start = keptStart(item), let end = shownLastDay(item), item.draft.howOften != .exactDays, end < calendar.startOfDay(for: start) {
                return "It ends before yours starts. Check its last day."
            }
            if item.clash != nil && !item.keepsClash { return "It’s at the same time as a class you have. Choose what to do." }
            if item.sameTimeAs != nil && !item.keepsSameTime { return "It’s at the same time as another one. Choose what to do." }
        }
        if moves(item).contains(where: { item.follows[$0.move] == nil }) || takenBack(item).contains(where: { item.takesBack[$0.link] == nil }) {
            return "Say if you follow the change in your calendar."
        }
        return nil
    }

    private func usesTerm(_ item: Item) -> Bool { !item.isSkipped && item.draft.howOften != .exactDays }
    /// Does anything still need the first or last day of the term?
    var needsTermStart: Bool { items.contains { usesTerm($0) && !$0.hasOwnStart && keptStart($0) == nil } }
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
        /// Days to mark "Not on", or to put back on.
        var marks: [Mark] = []
        /// Classes with exact days that have none left, by the user's choice only.
        var removals: [String] = []
        /// Followed moves to remember, and to forget.
        var links: [FollowedMove] = []
        var unlinks: [FollowedMove] = []

        struct Change: Equatable {
            var entry: TimetableEntry
            var room: String
            /// Without a room of its own it gets that of this class, whose days it takes over.
            var roomFrom: String?
        }

        struct Mark: Equatable {
            var day: CalendarDay
            /// The class that is on that day: one of these.
            var classIDs: [String]
            var name: String
            /// "Not on" goes away again.
            var putsBack = false
        }

        var isEmpty: Bool { inserts.isEmpty && updates.isEmpty && marks.isEmpty && removals.isEmpty }

        /// Said once it's saved.
        var doneText: String {
            inserts.isEmpty ? "Timetable changed" : inserts.count == 1 ? "1 class added" : "\(inserts.count) classes added"
        }
    }

    /// Everything that will be saved, or nil while something still has to be answered.
    func plan(makeID: () -> String = { UUID().uuidString }) -> Plan? {
        guard firstProblem == nil else { return nil }
        var out = Plan()
        // Saved classes that parts are taken out of, changed once for all of them.
        var apart: [String: [String]] = [:], done: Set<String> = []
        for item in items where item.decision == .replace && !item.mine.isEmpty {
            guard let id = item.existingID, done.insert(id).inserted, let old = entry(id) else { continue }
            guard let changes = changeApart(old, makeID) else { return nil }
            out.updates += changes.plan.updates
            out.inserts += changes.plan.inserts
            apart.merge(changes.ids) { a, _ in a }
        }
        for item in items {
            let old = existingClass(for: item)
            var ids = apart[item.id] ?? old.map { [$0.id] } ?? []
            var placeID = ClassMeeting.noPlaceID
            if !item.isSkipped {
                var draft = item.draft
                // The import knows nothing about buildings: a changed class keeps the one it had.
                if let old, item.decision == .replace, !item.mine.isEmpty {
                    placeID = old.placeID   // it's in the plan already
                } else if let old, item.decision == .replace {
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
            let back = takenBack(item).filter { item.takesBack[$0.link] == true }
            out.unlinks += followed.compactMap(\.replaces) + back.map(\.link)
            for b in back where b.unmarks { out.marks.append(Plan.Mark(day: b.link.from, classIDs: ids + [b.link.classID], name: name, putsBack: true)) }
            // The moved classes at one time are one class with exact days.
            let extra = Dictionary(grouping: followed.filter(\.needsClass).map(\.move)) { [$0.startMinute, $0.endMinute ?? -1] }
            for moves in extra.values.sorted(by: { $0[0].to < $1[0].to }) {
                var draft = item.draft
                draft.name = name
                draft.placeID = old?.placeID ?? placeID
                draft.dayTimes = [:]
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
                for m in moves {
                    // A class that changes later on is two: the one that is on that day.
                    let isSecond = ids.count > 1 && m.from >= CalendarDay(item.draft.termStart, calendar: calendar)
                    guard let id = isSecond ? ids[1] : ids.first else { continue }
                    out.links.append(FollowedMove(classID: id, from: m.from, usualStart: usualStart(item, m.from), to: m.to,
                                                  startMinute: m.startMinute, endMinute: m.endMinute, addedID: entry.id))
                }
            }
        }
        // The days added for moves that are no more.
        for (id, links) in Dictionary(grouping: out.unlinks, by: \.addedID).sorted(by: { $0.key < $1.key }) {
            guard var added = entry(id), case .dates(let days) = added.recurrence, !out.updates.contains(where: { $0.entry.id == id }) else { continue }
            let left = days.filter { day in !links.contains { $0.to == day } }
            if left.contains(where: { $0 >= today }) {
                added.recurrence = .exactDates(left)
                added.weekdays = Set(left.compactMap { $0.weekday(in: calendar) }).sorted()
                out.updates.append(Plan.Change(entry: added, room: ""))
            } else {
                out.removals.append(id)
            }
        }
        return out
    }

    private func usualStart(_ item: Item, _ day: CalendarDay) -> Int {
        let weekday = day.weekday(in: calendar)
        return item.source.times.start(on: weekday) ?? item.draft.times.start(on: weekday) ?? 0
    }

    /// "Change mine" for parts that were kept apart while mine is one class: their days leave it and become classes
    /// of their own. When none of its days stays, the first part takes its place. The days of a part that starts
    /// later go on as they are until then, so no day has two classes or none.
    ///
    /// - Returns: also the classes that have each part's days after this, by item: until it starts, and from then on.
    private func changeApart(_ old: TimetableEntry, _ makeID: () -> String) -> (plan: Plan, ids: [String: [String]])? {
        var out = Plan(), ids: [String: [String]] = [:], parts = leaving(old.id)
        func asFound(_ item: Item) -> ClassDraft {
            var draft = item.draft
            draft.placeID = old.placeID
            if draft.room.isEmpty { draft.room = item.mine.sorted().compactMap { old.dayTimes[$0]?.room }.first ?? "" }
            return draft
        }
        if var rest = rest(of: old) {
            if let item = items.first(where: { $0.existingID == old.id && $0.decision == .replace && !leaving(old.id).contains($0) }) {
                rest = withDates(of: item, item.draft, rest)
            }
            guard let entry = ClassDraft(entry: rest).entry(id: old.id, now: now, calendar: calendar) else { return nil }
            out.updates.append(Plan.Change(entry: entry, room: ""))
        } else if let first = parts.first {
            guard let changes = replace(only(first.mine, of: old), with: asFound(first), first, makeID) else { return nil }
            out = changes
            ids[first.id] = [old.id] + changes.inserts.map(\.entry.id)
            parts.removeFirst()
        }
        // Mine keeps today when its class of today has begun, so everything new starts after that.
        let cutover = TimetableConversion.cutoverDay(old, now: now, calendar: calendar)
        for item in parts {
            var draft = asFound(item)
            ids[item.id] = [old.id]
            let mine = only(item.mine, of: old)
            if startsLater(item, instead: mine), let before = calendar.date(byAdding: .day, value: -1, to: draft.termStart) {
                var until = ClassDraft(entry: mine)
                until.termStart = max(mine.termStart, cutover)
                until.termEnd = min(mine.termEnd, before)
                let first = CalendarDay(until.termStart, calendar: calendar), last = CalendarDay(until.termEnd, calendar: calendar)
                until.dates = until.dates.filter { first <= $0 && $0 <= last }
                if first <= last, until.howOften != .exactDays || !until.dates.isEmpty {
                    guard let entry = until.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
                    out.inserts.append(Plan.Change(entry: entry, room: "", roomFrom: old.id))
                    ids[item.id] = [entry.id]
                }
            }
            if draft.howOften != .exactDays { draft.termStart = max(draft.termStart, cutover) }
            guard let entry = draft.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
            out.inserts.append(Plan.Change(entry: entry, room: draft.room, roomFrom: old.id))
            // Today's class can still be the old one.
            ids[item.id, default: []] += [entry.id, old.id]
        }
        return (out, ids)
    }

    /// The saved class with the first and last day that were found.
    private func withDates(of item: Item, _ draft: ClassDraft, _ old: TimetableEntry) -> TimetableEntry {
        var entry = old
        if item.hasOwnStart { entry.termStart = min(old.termStart, draft.termStart) }
        entry.termEnd = draft.termEnd
        return entry
    }

    /// What was found starts on a later day, and `old` still has classes before that.
    private func startsLater(_ item: Item, instead old: TimetableEntry) -> Bool {
        let start = item.draft.termStart
        guard item.hasOwnStart, CalendarDay(start, calendar: calendar) > today,
              let before = calendar.date(byAdding: .day, value: -1, to: start) else { return false }
        return days(old, today, CalendarDay(before, calendar: calendar)).contains { !isOver(old, on: $0) }
    }

    /// "Change mine". Past classes stay as they were in every case (`TimetableConversion.applyEdit`).
    private func replace(_ old: TimetableEntry, with draft: ClassDraft, _ item: Item, _ makeID: () -> String) -> Plan? {
        var draft = draft
        // What was found says nothing about a room we have: it stays, like the class's own.
        for (weekday, day) in old.dayTimes where day.room != nil && draft.dayTimes[weekday]?.room == nil {
            draft.dayTimes[weekday, default: DayTime()].room = day.room
        }
        if case .otherDates = item.match {
            // Only its dates change.
            return Plan(updates: [Plan.Change(entry: withDates(of: item, draft, old), room: "")])
        }
        let first = CalendarDay(draft.termStart, calendar: calendar)
        if startsLater(item, instead: old), let before = calendar.date(byAdding: .day, value: -1, to: draft.termStart) {
            // The new time starts later: until then the old one goes on, as a class of its own.
            var until = old
            until.termEnd = min(old.termEnd, before)
            guard let entry = draft.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
            return Plan(inserts: [Plan.Change(entry: entry, room: draft.room, roomFrom: old.id)], updates: [Plan.Change(entry: until, room: "")])
        }
        if !item.hasOwnStart {
            // A picture doesn't say when it starts: that stays as it was.
            draft.termStart = old.termStart
        } else if first <= today {
            draft.termStart = min(old.termStart, draft.termStart)
        }
        guard let entry = draft.entry(id: old.id, now: now, calendar: calendar) else { return nil }
        return Plan(updates: [Plan.Change(entry: entry, room: draft.room)])
    }
}
