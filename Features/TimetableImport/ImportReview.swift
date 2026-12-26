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

        /// The saved class. Its match can be one stretch of it, while a change is still to come.
        var existingID: String? { match.savedID.map(TimetableConversion.classID(fromMeetingID:)) }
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
    /// The same classes in stretches with one set of times (`TimetableConversion.periods`): what was found is
    /// compared with these.
    private let periods: [TimetableEntry]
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
        let periods = active.flatMap { TimetableConversion.periods($0, now: now, calendar: calendar) }
        self.periods = periods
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
        let current = periods.map(plainExisting).map { e -> ExistingClass in
            var e = e
            e.id = TimetableConversion.classID(fromMeetingID: e.id)
            return e
        }.filter { e in e.lastDay >= today && !followed.contains { $0.addedID == e.id } }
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
           let old = periods.first(where: { TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name) && days($0, from, from) == [from] }) {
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

    /// The stretches of a saved class, the first one first.
    private func periods(of classID: String) -> [TimetableEntry] { periods.filter { TimetableConversion.classID(fromMeetingID: $0.id) == classID } }

    /// The part of the saved class that was matched: what "yours" is.
    func savedPeriod(for item: Item) -> TimetableEntry? { period(item.match.savedID) }
    private func period(_ id: String?) -> TimetableEntry? { id.flatMap { id in periods.first { $0.id == id } } }

    /// The days a saved class meets, both ends included, whatever its times are then.
    private func classDays(_ e: TimetableEntry, _ from: CalendarDay, _ to: CalendarDay) -> [CalendarDay] {
        Set(periods(of: e.id).flatMap { days($0, from, to) }).sorted()
    }

    private func shifted(_ day: CalendarDay, by days: Int) -> CalendarDay {
        day.date(in: calendar).flatMap { calendar.date(byAdding: .day, value: days, to: $0) }.map { CalendarDay($0, calendar: calendar) } ?? day
    }

    /// The days one stretch of a saved class meets, both ends included.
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
        var free = periods.map(plainExisting)
        var matches: [String: ImportMatch] = [:]
        for item in items {
            let own = free.filter { TimetableConversion.classID(fromMeetingID: $0.id) == item.sameAs }
            guard let last = own.last else { continue }
            var found = match(item, own)
            if found == .new { found = .differs(existingID: last.id) }
            matches[item.id] = found
            free.removeAll { $0.id == found.savedID }
        }
        // A day added for a move belongs to its class: it isn't another BIO 201 to compare with.
        let added = Set(followed.map(\.addedID))
        free.removeAll { added.contains($0.id) }
        // First those that are there already, then a change on a day the saved class has (its lecture, not a new
        // lab with the same name), then any.
        for step in 1...3 {
            for item in items where matches[item.id] == nil {
                // Not the rest of a class that something was matched with already.
                let taken = step < 3 ? [] : Set(matches.values.compactMap { $0.savedID.map(TimetableConversion.classID(fromMeetingID:)) })
                let match = match(item, taken.isEmpty ? free : free.filter { !taken.contains(TimetableConversion.classID(fromMeetingID: $0.id)) })
                switch match {
                case .duplicate(let id), .otherDates(let id):
                    matches[item.id] = match
                    free.removeAll { $0.id == id }
                case .differs(let id) where step == 3 || (step == 2 && sharesADay(item, with: id)):
                    matches[item.id] = match
                    free.removeAll { $0.id == id }
                default: break
                }
            }
        }
        matchLaterTimes(&matches)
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
            let others = existing.filter { !changing.contains($0.id) && $0.id != item.existingID }.flatMap { periods(of: $0.id) }
            let clash = item.isSkipped ? nil : TimetableImport.clashes(planned(item), with: others.map(plainExisting), calendar: calendar).first
                .map { TimetableConversion.classID(fromMeetingID: $0.id) }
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

    /// A class that gets another time during the term is found as two: one that stops, and one that starts after
    /// it. When one of them is a saved class, so is the other, and the change of time is the one question.
    private func matchLaterTimes(_ matches: inout [String: ImportMatch]) {
        let byStart = items.sorted { firstDay($0) < firstDay($1) }
        for (n, item) in byStart.enumerated() where matches[item.id] == nil && item.hasOwnStart {
            let key = TimetableImport.nameKey(plain(item).name)
            // The one just before it first.
            for other in Array(byStart[..<n].reversed()) + Array(byStart[(n + 1)...]) {
                guard !key.isEmpty, TimetableImport.nameKey(plain(other).name) == key, let old = period(matches[other.id]?.savedID),
                      isOver(other, before: item, old) || isOver(item, before: other, old) else { continue }
                let found = match(item, [plainExisting(old)])
                if found != .new {
                    matches[item.id] = found
                    break
                }
            }
        }
        // It stops because of the change, which is asked about with the one that comes after it.
        for item in items {
            guard case .otherDates(let id)? = matches[item.id], item.hasOwnEnd, let old = period(id), let last = lastDay(item),
                  last < CalendarDay(old.termEnd, calendar: calendar) else { continue }
            let isAsked = items.contains { other in
                guard let match = matches[other.id], match.savedID.map(TimetableConversion.classID(fromMeetingID:)) == TimetableConversion.classID(fromMeetingID: id),
                      other.decision != .keepBoth, isOver(item, before: other, old) else { return false }
                if case .duplicate = match { return false } else { return true }
            }
            var endless = plain(item)
            endless.lastDay = nil
            if isAsked, case .duplicate = TimetableImport.match(endless, against: [plainExisting(old)], knowsFirstDay: item.hasOwnStart, calendar: calendar) {
                matches[item.id] = .duplicate(existingID: id)
            }
        }
    }

    private func firstDay(_ item: Item) -> CalendarDay { item.hasOwnStart ? max(CalendarDay(item.draft.termStart, calendar: calendar), today) : today }

    /// The calendar has the one until some day, and the other only after that.
    private func isOver(_ a: Item, before b: Item, _ old: TimetableEntry) -> Bool {
        guard b.hasOwnStart else { return false }
        if a.hasOwnEnd { return CalendarDay(a.draft.termEnd, calendar: calendar) < firstDay(b) }
        // A calendar that lists each class doesn't say that it stops, but the saved class would have gone on.
        guard let lookedAt, a.asksLastDay || a.source.recurrence == nil, let last = (a.source.seenDays + a.source.cancelledDays).max(),
              last < firstDay(b) else { return false }
        return !days(old, shifted(last, by: 1), lookedAt.upperBound).isEmpty
    }

    private func sharesADay(_ item: Item, with id: String) -> Bool {
        guard let old = period(id) else { return false }
        return !weekdays(old).isDisjoint(with: item.draft.meetingWeekdays(calendar: calendar))
    }

    private func weekdays(_ e: TimetableEntry) -> Set<Int> { e.recurrence.dateWeekdays(calendar: calendar) ?? Set(e.weekdays) }

    private func match(_ item: Item, _ against: [ExistingClass]) -> ImportMatch {
        let match = TimetableImport.match(plain(item), against: against, knowsFirstDay: item.hasOwnStart, knowsLastDay: item.hasOwnEnd, calendar: calendar)
        // The times that go on until a change, in a picture or in dates that end before it: nothing says that they
        // stay after that. The end of the term is only what we assume.
        if case .otherDates(let id) = match, !item.hasOwnEnd, id != TimetableConversion.classID(fromMeetingID: id), let old = period(id),
           lastSeen(item) <= CalendarDay(old.termEnd, calendar: calendar), !item.hasOwnStart || firstDay(item) >= CalendarDay(old.termStart, calendar: calendar) {
            return .duplicate(existingID: id)
        }
        return match
    }

    /// The last day it was found on. A picture only speaks for today.
    private func lastSeen(_ item: Item) -> CalendarDay { max(item.source.seenDays.max() ?? firstDay(item), firstDay(item)) }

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

    func existingClass(for item: Item) -> TimetableEntry? { entry(item.existingID) }
    func clashingClass(for item: Item) -> TimetableEntry? { entry(item.clash) }
    private func entry(_ id: String?) -> TimetableEntry? { id.flatMap { id in existing.first { $0.id == id } } }
    func item(_ id: String?) -> Item? { id.flatMap { id in items.first { $0.id == id } } }

    // MARK: Days that aren't on

    /// The class is on that day once this is saved: the saved one, the found one, or the saved one until the
    /// found one starts.
    private func isOn(_ item: Item, _ day: CalendarDay) -> Bool {
        let c = planned(item)
        if let old = existingClass(for: item), classDays(old, day, day) == [day],
           item.isSkipped || (item.decision == .replace && day < (item.hasOwnStart ? changesOn(item) : c.firstDay ?? day)) { return true }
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
            var from = lookedAt.lowerBound, until = min(lookedAt.upperBound, item.source.lastDay ?? lookedAt.upperBound)
            // Each day with one of them, when it was found as two: one time until some day, another after it.
            for other in items where other.id != item.id && other.existingID == old.id {
                if item.hasOwnStart, firstDay(other) < firstDay(item), let last = other.source.lastDay ?? other.source.seenDays.max(), last < firstDay(item) {
                    from = max(from, shifted(last, by: 1))
                }
                if other.hasOwnStart, firstDay(item) < firstDay(other), other.decision == .replace { until = min(until, shifted(firstDay(other), by: -1)) }
            }
            missing.formUnion(Set(classDays(old, from, until)).subtracting(accounted))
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
            let isThere = periods.contains { e in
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
        let owners = items.filter { $0.existingID == link.classID }
        // Found as two, one after the other: the one that's on then.
        if let owner = owners.filter({ $0.hasOwnStart && firstDay($0) <= link.from }).max(by: { firstDay($0) < firstDay($1) }) ?? owners.first { return owner.id == item.id }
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

    /// The timetable has these times as one class too: one that is on days of several of them, or has several times
    /// itself. Then a changed day is a change to that class, which keeps its past, its streak and what is "Not on".
    func isSavedAsOne(_ item: Item) -> Bool {
        guard item.joined.count > 1 else { return false }
        return savedLike(item).contains { e in
            let days = weekdays(e)
            return item.joined.filter { !weekdays($0).isDisjoint(with: days) }.count > 1 || e.times.slots(for: days).count > 1
        }
    }

    /// The saved classes with its name that aren't over.
    private func savedLike(_ item: Item) -> [TimetableEntry] {
        let key = TimetableImport.nameKey(item.draft.name), added = Set(followed.map(\.addedID))
        return periods.filter { TimetableImport.nameKey($0.name) == key && !added.contains($0.id) && CalendarDay($0.termEnd, calendar: calendar) >= today }
    }

    private func weekdays(_ c: ImportedClass) -> Set<Int> { c.recurrence?.dateWeekdays(calendar: calendar) ?? c.weekdays }

    /// Times on days that the saved class doesn't have, while all of its own days are still there: these came
    /// on top (a new lab), so they can be a class of their own.
    private func addedParts(_ item: Item) -> [ImportedClass] {
        for e in savedLike(item) {
            let days = weekdays(e)
            let new = item.joined.filter { weekdays($0).isDisjoint(with: days) }, rest = item.joined.filter { !new.contains($0) }
            if !new.isEmpty, days.isSubset(of: Set(rest.flatMap { weekdays($0) })) { return new }
        }
        return []
    }

    /// Several times were taken as one class, and that can still be undone.
    func canKeepApart(_ item: Item) -> Bool {
        item.joined.count > 1 && !item.isSkipped && (!isSavedAsOne(item) || !addedParts(item).isEmpty)
    }

    /// "They’re different classes": a lecture and its lab can have the same name. The days of a class that is
    /// saved as one stay together.
    mutating func keepApart(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].joined.count > 1 else { return }
        var classes = items[i].joined
        if isSavedAsOne(items[i]) {
            let new = addedParts(items[i])
            guard !new.isEmpty else { return }
            classes = TimetableImport.joinedByDay(classes.filter { !new.contains($0) }, calendar: calendar) + new
        }
        let apart: [Item] = classes.map { item($0) }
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
        /// Classes that change, by the user's choice only. The entry carries the existing class's id. One class
        /// can be here more than once, for times that follow each other: in that order.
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
            /// The new times start on this day, and until then the class goes on as it is. Nil: like any edit.
            var startsOn: CalendarDay?
            /// The saved period this comes from: it has that one's room, unless another one was found.
            var period: TimetableEntry?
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
        for item in items {
            let old = existingClass(for: item)
            var ids = old.map { [$0.id] } ?? []
            if !item.isSkipped {
                if let old, item.decision == .replace {
                    if !out.updates.contains(where: { $0.entry.id == old.id }) {
                        guard let changes = self.changes(to: old) else { return nil }
                        out.updates += changes
                    }
                } else {
                    guard let entry = item.draft.entry(id: makeID(), now: now, calendar: calendar) else { return nil }
                    out.inserts.append(Plan.Change(entry: entry, room: item.draft.room))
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
                draft.placeID = old?.placeID ?? ClassMeeting.noPlaceID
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
                    guard let id = ids.first else { continue }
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

    /// The first day of the new times, when the class goes on as it is until then.
    func startsLater(_ item: Item) -> Date? {
        guard case .differs = item.match, let old = existingClass(for: item), hasClass(old, before: firstDay(item)) else { return nil }
        return firstDay(item).date(in: calendar)
    }

    /// The day the saved class changes: the first day of the new times, or already the day after the old ones
    /// stop in the calendar (Mondays until the 11th, Tuesdays from the 19th: none on Monday the 18th). Not when
    /// the new times would be on in between.
    private func changesOn(_ item: Item) -> CalendarDay {
        let first = firstDay(item)
        let ends = items.filter { $0.id != item.id && $0.existingID == item.existingID && $0.hasOwnEnd }.compactMap(lastDay).filter { $0 < first }
        guard let last = ends.max() else { return first }
        let next = max(shifted(last, by: 1), today)
        guard next < first else { return first }
        let between = ClassDays.all(weekdays: item.draft.weekdays, recurrence: item.draft.recurrence(now: now, calendar: calendar) ?? .weekly,
                                    from: next, to: shifted(first, by: -1), calendar: calendar)
        return between.isEmpty ? next : first
    }

    /// It still has a class from now to the day before `day`.
    private func hasClass(_ old: TimetableEntry, before day: CalendarDay) -> Bool {
        guard day > today else { return false }
        return periods(of: old.id).contains { p in days(p, today, shifted(day, by: -1)).contains { !isOver(p, on: $0) } }
    }

    /// "Change mine": what changes about one saved class, first to last. It stays one class whatever happens, so
    /// its streak, room, marks and photos stay, and past classes stay as they were (`TimetableConversion.applyEdit`).
    ///
    /// Each stretch that was found takes the place of the saved one from its first day on. A saved stretch after
    /// it stays if the user left it, or if what was found doesn't reach that far (`lastSeen`): a change that is
    /// still to come is never dropped without having seen that it's off.
    private func changes(to old: TimetableEntry) -> [Plan.Change]? {
        struct Stretch {
            var from: CalendarDay
            /// As far as we know about it.
            var until: CalendarDay
            var isFound: Bool
            var change: Plan.Change
        }
        let own = periods(of: old.id), isChanging = own.count > 1
        func start(_ p: TimetableEntry) -> CalendarDay { max(CalendarDay(max(p.termStart, p.effectiveFrom ?? p.termStart), calendar: calendar), today) }
        func saved(_ p: TimetableEntry, from: CalendarDay) -> Stretch {
            var entry = p
            (entry.id, entry.termStart) = (old.id, old.termStart)
            return Stretch(from: from, until: from, isFound: false, change: Plan.Change(entry: entry, room: "", startsOn: from, period: p))
        }
        var all: [Stretch] = [], seen: Set<String> = []
        for item in items where item.existingID == old.id {
            guard let period = savedPeriod(for: item) else { continue }
            guard item.decision == .replace else {
                seen.insert(period.id)
                all.append(saved(period, from: max(start(period), firstDay(item))))
                continue
            }
            let first = changesOn(item)
            let startsOn = isChanging || startsLater(item) != nil ? first : nil
            guard let change = changed(old, period, item, startsOn: startsOn) else { return nil }
            let until = (item.hasOwnEnd ? lastDay(item) : nil) ?? lastSeen(item)
            if !isChanging || start(period) <= until { seen.insert(period.id) }
            all.append(Stretch(from: first, until: until, isFound: true, change: change))
        }
        for p in own where !seen.contains(p.id) {
            let from = start(p)
            if !all.contains(where: { $0.isFound && $0.from <= from && $0.until >= from }) { all.append(saved(p, from: from)) }
        }
        all.sort { ($0.from, $0.isFound ? 1 : 0) < ($1.from, $1.isFound ? 1 : 0) }
        // What comes before the first change is there already.
        return all.drop { !$0.isFound }.enumerated().map { n, stretch -> Plan.Change in
            var change = stretch.change
            if n > 0 { change.startsOn = stretch.from }
            return change
        }
    }

    private func changed(_ old: TimetableEntry, _ period: TimetableEntry, _ item: Item, startsOn: CalendarDay?) -> Plan.Change? {
        var draft = item.draft
        if case .otherDates = item.match {
            // Only its dates change.
            var entry = period
            (entry.id, entry.termStart) = (old.id, item.hasOwnStart ? min(old.termStart, draft.termStart) : old.termStart)
            entry.termEnd = draft.termEnd
            return Plan.Change(entry: entry, room: "", startsOn: startsOn, period: period)
        }
        // The import knows nothing about buildings: a changed class keeps the one it had.
        draft.placeID = old.placeID
        if item.sameAs != nil { draft.name = old.name }
        // What was found says nothing about a room we have: it stays, like the class's own.
        for (weekday, day) in old.dayTimes where day.room != nil && draft.dayTimes[weekday]?.room == nil {
            draft.dayTimes[weekday, default: DayTime()].room = day.room
        }
        if !item.hasOwnStart {
            // A picture doesn't say when it starts: that stays as it was.
            draft.termStart = old.termStart
        } else if startsOn != nil || CalendarDay(draft.termStart, calendar: calendar) <= today {
            draft.termStart = min(old.termStart, draft.termStart)
        }
        guard let entry = draft.entry(id: old.id, now: now, calendar: calendar) else { return nil }
        return Plan.Change(entry: entry, room: draft.room, startsOn: startsOn, period: period)
    }
}

private extension ImportMatch {
    /// The id of the saved class, or of one stretch of it (`TimetableConversion.periods`).
    var savedID: String? {
        switch self {
        case .new: return nil
        case .duplicate(let id), .otherDates(let id), .differs(let id): return id
        }
    }
}
