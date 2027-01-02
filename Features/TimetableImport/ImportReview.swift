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
        /// New times that are part of the change that is asked about with this other one.
        var partOf: String?
        /// The user said that it's another class with the same name.
        var isApart = false
        /// On a weekday the class never has, and seen only once: a class that was moved, or a new weekday. It's asked
        /// about by itself.
        var isLone = false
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
    /// Saved classes that were found as several, or have a change still to come, by id.
    private var together: [String: Together] = [:]
    /// The coming days as numbers.
    private let line: DayLine
    /// Days already marked "Not on", by class.
    private let marked: [String: Set<CalendarDay>]
    /// Moves the user followed in an earlier import.
    private let followed: [FollowedMove]
    let lookedAt: ClosedRange<CalendarDay>?
    let calendar: Calendar
    let now: Date
    let today: CalendarDay
    /// Questions answered with something that doesn't show in a class itself ("Leave them out").
    var settled: Set<Question> = []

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
        line = DayLine(from: today, calendar: calendar)
        termStart = calendar.startOfDay(for: now)
        // The same last day as the classes that are already there, unless their term is nearly over.
        let soon = calendar.date(byAdding: .day, value: 21, to: now) ?? now
        let known = active.filter { !$0.recurrence.isExactDates }.map(\.termEnd).filter { $0 > soon }.max()
        termEnd = known.map { calendar.startOfDay(for: $0) }
        termEndIsFromClasses = known != nil
        unplaced = result.unplaced
        let (classes, lone) = Self.lone(in: result.classes, periods: periods.filter { p in
            CalendarDay(p.termEnd, calendar: calendar) >= today && !followed.contains { $0.addedID == p.id }
        }, calendar: calendar)
        // The same class at other times on other days is one class.
        let current = periods.map(plainExisting).map { e -> ExistingClass in
            var e = e
            e.id = TimetableConversion.classID(fromMeetingID: e.id)
            return e
        }.filter { e in e.lastDay >= today && !followed.contains { $0.addedID == e.id } }
        for c in TimetableImport.joinedByDay(classes, existing: current, calendar: calendar) + lone {
            if let last = Self.over(c, today: today, calendar: calendar) {
                let text = last.date(in: calendar).map(ClassText.shortDay) ?? ""
                leftOut.append(LeftOut(id: "over-\(c.id)", imported: c, reason: "It’s over: the last one was on \(text)", canAdd: false))
            } else {
                var found = item(c)
                found.isLone = lone.contains { $0.id == c.id }
                items.append(found)
            }
        }
        for c in result.leftOut {
            let reason = c.notes.first { $0 == .cancelled || $0 == .notAClass }?.message ?? ""
            leftOut.append(LeftOut(id: "out-\(c.id)", imported: c, reason: reason, canAdd: true))
        }
        rematch()
    }

    /// Takes out the weekdays that a saved class of that name never has and on which it was seen only once.
    private static func lone(in found: [ImportedClass], periods: [TimetableEntry], calendar: Calendar) -> (rest: [ImportedClass], lone: [ImportedClass]) {
        var rest: [ImportedClass] = [], lone: [ImportedClass] = []
        for c in found {
            let saved = periods.filter { TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name) }
            let known = saved.reduce(into: Set<Int>()) { $0.formUnion($1.recurrence.dateWeekdays(calendar: calendar) ?? Set($1.weekdays)) }
            func days(_ all: [CalendarDay], _ weekday: Int) -> [CalendarDay] { all.filter { $0.weekday(in: calendar) == weekday } }
            let once = saved.isEmpty || c.replaces != nil ? [] : c.weekdays.subtracting(known).filter { weekday in
                c.listedDays.contains(weekday) && days(c.seenDays, weekday).count == 1 && days(c.cancelledDays, weekday).isEmpty
            }
            for weekday in once.sorted() {
                var one = c
                (one.id, one.weekdays, one.recurrence) = ("\(c.id)-\(weekday)", [weekday], nil)
                (one.seenDays, one.cancelledDays, one.daysOff) = (days(c.seenDays, weekday), [], [])
                (one.firstDay, one.lastDay, one.asksLastDay, one.notes) = (one.seenDays.first, nil, false, [.seenOnce])
                (one.dayTimes, one.listedDays, one.parts) = (c.dayTimes.filter { $0.key == weekday }, [weekday], [])
                lone.append(one)
            }
            var left = c
            left.weekdays.subtract(once)
            // All its days are asked about by themselves. One that was found without a day stays: its day is asked.
            guard !left.weekdays.isEmpty || once.isEmpty else { continue }
            if !once.isEmpty {
                let kept = left.weekdays
                left.seenDays = kept.sorted().flatMap { days(c.seenDays, $0) }.sorted()
                left.cancelledDays = kept.sorted().flatMap { days(c.cancelledDays, $0) }.sorted()
                left.firstDay = (left.seenDays + left.cancelledDays).min()
            }
            rest.append(left)
        }
        return (rest, lone)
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
            for item in items where matches[item.id] == nil && !item.isLone {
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
        matchTheRest(&matches)
        together = [:]
        var parts: [String: String] = [:]
        for id in Set(matches.values.compactMap { $0.savedID.map(TimetableConversion.classID(fromMeetingID:)) }) {
            guard let all = findTogether(id, matches) else { continue }
            together[id] = all
            for item in all.items {
                guard let period = matches[item]?.savedID else { continue }
                matches[item] = item == all.lead ? .differs(existingID: period) : .duplicate(existingID: period)
                if let lead = all.lead, item != lead, all.new.contains(item) { parts[item] = lead }
            }
        }
        for i in items.indices {
            items[i].partOf = parts[items[i].id]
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
            // Also the other times of the same change.
            let mine = [item] + items.filter { $0.partOf == item.id }
            let found = item.isSkipped ? [] : mine.flatMap { TimetableImport.clashes(planned($0), with: others.map(plainExisting), calendar: calendar) }
            let clash = found.first.map { TimetableConversion.classID(fromMeetingID: $0.id) }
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

    /// What nothing was found for, but belongs to a saved class of that name: a calendar can have one class as several
    /// series, for each weekday or one after the other. It does when it has one of its weekdays, or comes when another
    /// weekday stopped; never when both are on on one day.
    private func matchTheRest(_ matches: inout [String: ImportMatch]) {
        let added = Set(followed.map(\.addedID))
        let byStart = items.filter { $0.hasOwnStart && !$0.isApart && !$0.isLone }.sorted { firstDay($0) < firstDay($1) }
        var found = -1
        // One that belongs to it can bring the next one.
        while found != matches.count {
            found = matches.count
            for item in byStart where matches[item.id] == nil {
                let c = plain(item), key = TimetableImport.nameKey(c.name)
                guard !key.isEmpty else { continue }
                var best: (id: String, score: Int)?
                for old in existing where TimetableImport.nameKey(old.name) == key && !added.contains(old.id) {
                    let own = periods(of: old.id)
                    let mine = byStart.filter { matches[$0.id]?.savedID.map(TimetableConversion.classID(fromMeetingID:)) == old.id }
                    guard !mine.contains(where: { !Set($0.source.seenDays).isDisjoint(with: item.source.seenDays) }) else { continue }
                    // Over: what is found now is a new one.
                    guard !mine.isEmpty || CalendarDay(old.termEnd, calendar: calendar) >= today else { continue }
                    let known = own.reduce(into: Set<Int>()) { $0.formUnion(weekdays($1)) }.union(mine.flatMap { $0.draft.weekdays })
                    let sharesDay = !known.isDisjoint(with: c.weekdays)
                    // A series that ended before this one: the class can have moved to another weekday.
                    let follows = mine.contains { one in one.source.weekdayEnds.values.contains { $0 < firstDay(item) } }
                    guard sharesDay || follows || (!mine.isEmpty && stops(old.id, matches)) else { continue }
                    // Of two with this name, the one with these times.
                    let sameTime = sharesDay && own.contains { p in
                        weekdays(p).intersection(c.weekdays).contains { p.times.start(on: $0) == c.times.start(on: $0) && p.times.end(on: $0) == c.times.end(on: $0) }
                    }
                    let score = (sameTime ? 2 : 0) + (sharesDay ? 1 : 0)
                    if best.map({ score > $0.score }) ?? true { best = (old.id, score) }
                }
                if let best { matches[item.id] = .differs(existingID: best.id) }
            }
        }
    }

    /// With what was found so far, the class isn't on any more on one of its weekdays.
    private func stops(_ classID: String, _ matches: [String: ImportMatch]) -> Bool {
        guard let lookedAt, let old = entry(classID), let all = findTogether(classID, matches) else { return false }
        let first = line.number(lookedAt.lowerBound), last = min(line.number(lookedAt.upperBound) + 7, line.days.count - 1)
        let end = max(line.number(CalendarDay(old.termEnd, calendar: calendar)), line.number(lookedAt.upperBound))
        guard first <= last else { return false }
        var known: Set<Int> = []
        for day in first...last where day <= end {
            let weekday = line.weekday(day)
            if all.seen.contains(day) { known.insert(weekday) }
            if all.afterDays[day] == nil, all.beforeDays[day] != nil || known.contains(weekday), all.isOn(line.week(day)) { return true }
        }
        return false
    }

    private func firstDay(_ item: Item) -> CalendarDay { item.hasOwnStart ? max(CalendarDay(item.draft.termStart, calendar: calendar), today) : today }

    private func sharesADay(_ item: Item, with id: String) -> Bool {
        guard let old = period(id) else { return false }
        return !weekdays(old).isDisjoint(with: item.draft.meetingWeekdays(calendar: calendar))
    }

    private func weekdays(_ e: TimetableEntry) -> Set<Int> { e.recurrence.dateWeekdays(calendar: calendar) ?? Set(e.weekdays) }

    private func match(_ item: Item, _ against: [ExistingClass]) -> ImportMatch {
        TimetableImport.match(plain(item), against: against, knowsFirstDay: item.hasOwnStart, knowsLastDay: item.hasOwnEnd, calendar: calendar)
    }

    private func plain(_ item: Item) -> ImportedClass {
        let name = item.sameAs.flatMap { id in existing.first { $0.id == id }?.name } ?? item.draft.name
        var c = ImportedClass(id: item.id, name: name, weekdays: item.draft.weekdays, startMinute: item.draft.startMinute,
                              endMinute: item.draft.endMinute, recurrence: item.draft.recurrence(now: now, calendar: calendar))
        c.dayTimes = item.draft.dayTimes
        c.seenDays = item.source.seenDays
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

    /// The last day to show with it. Not one that doesn't count for the class it belongs to.
    func rowLastDay(_ item: Item) -> Date? {
        if let id = item.existingID, together[id]?.openEnds.contains(item.id) == true { return nil }
        return shownLastDay(item)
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
        if let id = item.existingID, let all = together[id], all.items.contains(item.id) { return classDays(all, day, day) == [day] }
        let c = planned(item)
        if let old = existingClass(for: item), classDays(old, day, day) == [day],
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
            if let all = together[old.id], all.items.contains(item.id) {
                // Each day with one of them: the one that is on then.
                let owners = all.items.compactMap { self.item($0) }
                let mine = classDays(all, lookedAt.lowerBound, lookedAt.upperBound).filter { day in
                    let weekday = day.weekday(in: calendar) ?? 0
                    let theirs = owners.filter { $0.draft.weekdays.contains(weekday) }
                    // After its own last day it's the question that is about it.
                    if item.hasOwnEnd, let last = lastDay(item), day > last, self.item(all.lead)?.decision != .skip { return false }
                    return (theirs.last { firstDay($0) <= day } ?? theirs.first ?? owners.first)?.id == item.id
                }
                missing.formUnion(Set(mine).subtracting(accounted))
            } else {
                missing.formUnion(Set(classDays(old, lookedAt.lowerBound, until)).subtracting(accounted))
            }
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
        settled.insert(.howOften(id))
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
        var classes = items[i].joined, one = 0
        if isSavedAsOne(items[i]) {
            let new = addedParts(items[i])
            guard !new.isEmpty else { return }
            let same = TimetableImport.joinedByDay(classes.filter { !new.contains($0) }, calendar: calendar)
            (classes, one) = (same + new, same.count)
        }
        let apart: [Item] = classes.enumerated().map { n, c in
            var found = item(c)
            found.isApart = n >= one
            return found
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
    var withoutEnd: [Item] { items.filter { (!$0.isSkipped || $0.partOf != nil) && $0.draft.times.missesEnd(for: $0.draft.meetingWeekdays(calendar: calendar)) } }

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
        if let lead = self.item(item.partOf), lead.decision != .skip, let problem = unread(item) { return problem }
        if !item.isSkipped {
            if !item.nameChoices.isEmpty { return "Choose which one is the class." }
            if let problem = isTogether(item) && item.decision != .keepBoth ? unread(item) : item.draft.problem(calendar: calendar) { return problem }
            if item.decision == .replace, !canChange(item) { return "Choose what to do with the one you already have." }
            if asksLastDay(item) { return "Set its last day." }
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

    private func usesTerm(_ item: Item) -> Bool { !item.isSkipped && !isTogether(item) && item.draft.howOften != .exactDays }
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
        guard case .differs = item.match, let old = existingClass(for: item), together[old.id] == nil, hasClass(old, before: firstDay(item)) else { return nil }
        return firstDay(item).date(in: calendar)
    }

    /// It still has a class from now to the day before `day`.
    private func hasClass(_ old: TimetableEntry, before day: CalendarDay) -> Bool {
        guard day > today else { return false }
        return periods(of: old.id).contains { p in days(p, today, shifted(day, by: -1)).contains { !isOver(p, on: $0) } }
    }

    /// "Change mine": what changes about one saved class, first to last. It stays one class whatever happens, so
    /// its streak, room, marks and photos stay, and past classes stay as they were (`TimetableConversion.applyEdit`).
    private func changes(to old: TimetableEntry) -> [Plan.Change]? {
        guard let all = together[old.id] else {
            guard let item = items.first(where: { $0.existingID == old.id && $0.decision == .replace }), let period = savedPeriod(for: item) else { return nil }
            let startsOn = startsLater(item) == nil ? nil : firstDay(item)
            return changed(old, period, item, startsOn: startsOn).map { [$0] }
        }
        guard all.canChange, let first = all.firstChange else { return [] }
        func date(_ n: Int) -> Date? { n < 0 ? shifted(today, by: n).date(in: calendar) : line.days[n].date(in: calendar) }
        // What is there already stays: the last stretch before which every day is the same.
        let start = all.after.lastIndex { $0.stretch.from <= first } ?? 0
        var out: [Plan.Change] = []
        // It stops for a while first. The old times end there: nothing else would say so.
        if all.after.isEmpty || first < all.after[start].stretch.from {
            guard let last = date(first - 1) else { return nil }
            var entry = old
            entry.termEnd = last
            out.append(Plan.Change(entry: entry, room: "", startsOn: line.days[first]))
        }
        for part in all.after.dropFirst(start) {
            guard let from = date(part.stretch.from), let last = date(part.stretch.to) else { return nil }
            var entry = part.entry
            (entry.id, entry.termStart, entry.termEnd) = (old.id, min(old.termStart, from), last)
            out.append(Plan.Change(entry: entry, room: part.room, startsOn: line.days[part.stretch.from], period: part.period ?? old))
        }
        return out
    }

    // MARK: Several times of one class

    /// A saved class with more to it than one change: it was found as several series, or it has a change that is
    /// still to come. `TimetableMerge` says what it becomes, and that is one question.
    private struct Together: Equatable {
        struct Part: Equatable {
            var stretch: TimetableMerge.Stretch
            /// Its days and times, as they are saved.
            var entry: TimetableEntry
            var room = ""
            /// The saved period with these times.
            var period: TimetableEntry?
        }

        /// The items this is about, first to last, and those with times that aren't saved yet.
        var items: [String]
        var new: Set<String>
        /// The one the question is with. Nil: nothing changes.
        var lead: String?
        var before: [Part]
        var after: [Part]
        /// The same by day (`line`).
        var beforeDays: TimetableMerge.Days
        var afterDays: TimetableMerge.Days
        /// The days the calendar has it on.
        var seen: Set<Int>
        /// Items with a last day that doesn't count yet: it wasn't looked at what comes after it.
        var openEnds: Set<String>
        /// Nil: every week. Else the class is on in weeks like this one, or in the others.
        var isOnThisWeek: Bool?
        /// False: one class can't be like this (every week on one day, every two weeks on another).
        var canChange: Bool

        func isOn(_ week: Int) -> Bool { isOnThisWeek.map { (week % 2 == 0) == $0 } ?? true }

        var firstChange: Int? {
            Set(beforeDays.keys).union(afterDays.keys).filter { beforeDays[$0] != afterDays[$0] }.min()
        }
    }

    func isTogether(_ item: Item) -> Bool { item.existingID.flatMap { together[$0] }?.items.contains(item.id) ?? false }

    /// The week of a class, as slots.
    private func week(_ weekdays: Set<Int>, _ times: WeekTimes) -> [Int: ClassSlot] {
        weekdays.reduce(into: [:]) { week, day in
            if let start = times.start(on: day) { week[day] = ClassSlot(start: start, end: times.end(on: day)) }
        }
    }

    /// Everything from a calendar goes this way. Nil: a picture of a class without a coming change, a class with exact
    /// days, or one that gets another rhythm as a whole, where there is nothing to put together.
    private func findTogether(_ classID: String, _ matches: [String: ImportMatch]) -> Together? {
        let own = periods(of: classID)
        // One without a day is left out until its day is filled in: here it would go unnoticed.
        let mine = items.filter { $0.decision != .keepBoth && !$0.draft.meetingWeekdays(calendar: calendar).isEmpty
            && matches[$0.id]?.savedID.map(TimetableConversion.classID(fromMeetingID:)) == classID }
            .sorted { firstDay($0) < firstDay($1) }
        guard let old = entry(classID), let current = own.last, !mine.isEmpty else { return nil }
        let isSingle = own.count == 1 && mine.count == 1
        if isSingle, !mine[0].hasOwnStart { return nil }

        // One rhythm for all of it.
        let rhythm = current.recurrence
        if rhythm.isExactDates { return nil }
        func isRhythm(_ other: MeetingRecurrence?) -> Bool {
            switch (rhythm, other) {
            case (.weekly, .weekly?): return true
            case (.everyTwoWeeks(let a), .everyTwoWeeks?): return a.date(in: calendar).map { other?.includes($0, calendar: calendar) ?? false } ?? false
            default: return false
            }
        }
        func fits(_ item: Item) -> Bool {
            let found = item.draft.recurrence(now: now, calendar: calendar)
            if item.draft.howOften == nil || isRhythm(found) { return true }
            // Only the days it was seen on, in a calendar that lists each class: the others can be holidays.
            return found == item.source.recurrence && item.source.weekdays.isSubset(of: item.source.listedDays)
        }
        var canChange = own.allSatisfy { isRhythm($0.recurrence) } && mine.allSatisfy(fits)
        if isSingle, !canChange { return nil }
        let isOnThisWeek = rhythm == .weekly ? nil : today.date(in: calendar).map { rhythm.includes($0, calendar: calendar) }
        func isOn(_ n: Int) -> Bool { isOnThisWeek.map { (line.week(n) % 2 == 0) == $0 } ?? true }

        // As it is.
        var beforeDays: TimetableMerge.Days = [:]
        let weeks = own.map { week(weekdays($0), $0.times) }
        for (p, week) in zip(own, weeks) {
            let from = line.number(CalendarDay(TimetableConversion.firstDay(p), calendar: calendar)), last = CalendarDay(p.termEnd, calendar: calendar)
            guard last >= today else { continue }
            beforeDays.merge(TimetableMerge.days([.init(from: from, to: line.number(last), week: week)], line: line, isOn: isOn)) { _, new in new }
        }

        // As it was found.
        var series: [(item: Item, series: TimetableMerge.Series)] = []
        for item in mine {
            var found = week(item.draft.weekdays, item.draft.times)
            // An end that couldn't be read is the one we have.
            for (day, slot) in found where slot.end == nil { found[day]?.end = weeks.compactMap { $0[day] }.last { $0.start == slot.start }?.end }
            let isPicture = !item.hasOwnStart
            // A picture of times that we have, now or later: nothing new.
            if isPicture, weeks.contains(found) { continue }
            let from = line.number(firstDay(item))
            var seen = Set((item.source.seenDays + item.source.cancelledDays + item.source.moves.map(\.from)).compactMap(line.exactNumber))
                .filter { $0 >= from && found[line.weekday($0)] != nil }
            // Nothing says when (typed in, or changed by hand): from its first day on.
            if !isPicture {
                for day in found.keys where !seen.contains(where: { line.weekday($0) == day }) {
                    if let first = (from..<(from + 14)).first(where: { line.weekday($0) == day && isOn($0) }), first < line.days.count { seen.insert(first) }
                }
            }
            let last = item.hasOwnEnd ? lastDay(item) : nil, paused = Set(item.source.pausedDays.compactMap(line.exactNumber))
            // Each weekday by itself, with its own last day, unless the user set one.
            for (day, slot) in found.sorted(by: { $0.key < $1.key }) {
                let end = last == item.source.lastDay ? item.source.weekdayEnds[day] ?? last : last
                series.append((item: item, series: TimetableMerge.Series(week: [day: slot], from: from, last: end.map(line.number),
                                                                        seen: seen.filter { line.weekday($0) == day }, listed: item.source.listedDays, paused: paused,
                                                                        isEndGiven: last != nil && last != item.source.lastDay)))
            }
        }
        // Pictures say nothing about the calendar's days, and the other way round.
        if series.contains(where: { !$0.series.seen.isEmpty }) { series.removeAll { $0.series.seen.isEmpty } }

        let savedEnd = line.number(CalendarDay(old.termEnd, calendar: calendar)), lastSeen = series.flatMap { $0.series.seen }.max() ?? 0
        let isPicture = series.allSatisfy { $0.series.seen.isEmpty }
        let looked = lookedAt.map { line.number($0.lowerBound)...line.number($0.upperBound) } ?? 0...lastSeen
        var until = max(savedEnd, lastSeen, series.compactMap { $0.series.last }.max() ?? 0)
        if lastSeen > savedEnd { until = max(until, looked.upperBound, termEnd.map { line.number(CalendarDay($0, calendar: calendar)) } ?? 0) }
        let afterDays = TimetableMerge.after(saved: beforeDays, current: weeks[0], found: series.map(\.series), looked: isPicture ? nil : looked, until: until, line: line, isOn: isOn)

        let before = TimetableMerge.stretches(beforeDays, until: until, line: line, ends: [savedEnd], isOn: isOn)
        // An end that doesn't count yet isn't shown or saved.
        let ends = isPicture ? [] : series.map(\.series).filter { one in
            one.week.keys.contains { TimetableMerge.hasEnded(one, on: $0, found: series.map(\.series), looked: looked, line: line, isOn: isOn) }
        }
        let after = TimetableMerge.stretches(afterDays, until: until, line: line, ends: ends.compactMap(\.last) + [savedEnd], isOn: isOn)
        // Never offer what lacks a class that was seen, or what can't be saved like this.
        let isWhole = series.allSatisfy { one in one.series.seen.allSatisfy { afterDays[$0] == one.series.week[line.weekday($0)] } }
        if !isWhole || TimetableMerge.days(after, line: line, isOn: isOn) != afterDays { canChange = false }
        func part(_ stretch: TimetableMerge.Stretch) -> Together.Part {
            if let n = weeks.lastIndex(where: { $0 == stretch.week }) { return .init(stretch: stretch, entry: own[n], period: own[n]) }
            var entry = old, times = WeekTimes(startMinute: nil, endMinute: nil), rooms: [Int: String] = [:]
            // The time of most days is the shared one.
            let most = Dictionary(grouping: stretch.week.values) { $0 }.max { ($0.value.count, $1.key.start) < ($1.value.count, $0.key.start) }?.key
            (times.startMinute, times.endMinute) = (most?.start, most?.end)
            for (day, slot) in stretch.week {
                let item = series.last { $0.series.week[day] == slot }?.item
                if let room = item.map({ $0.draft.dayTimes[day]?.room ?? $0.draft.room }), !room.isEmpty { rooms[day] = room }
                if slot != most { times.days[day] = DayTime(startMinute: slot.start, endMinute: slot.end) }
            }
            let room = Dictionary(grouping: rooms.values) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? ""
            for day in stretch.week.keys {
                // What was found says nothing about a room we have: it stays.
                let theirs = rooms[day].flatMap { $0 == room ? nil : $0 } ?? (rooms[day] == nil ? old.dayTimes[day]?.room : nil)
                if let theirs { times.days[day, default: DayTime()].room = theirs }
            }
            entry.weekdays = stretch.week.keys.sorted()
            (entry.startMinute, entry.endMinute, entry.dayTimes) = (times.startMinute ?? old.startMinute, times.endMinute ?? old.endMinute, times.days)
            return .init(stretch: stretch, entry: entry, room: room)
        }
        let new = series.filter { one in one.series.week.contains { day, slot in !weeks.contains { $0[day] == slot } } }.map(\.item.id)
        let lead = beforeDays == afterDays ? nil : new.last ?? series.last?.item.id
        return Together(items: mine.map(\.id), new: Set(new), lead: lead, before: before.map(part), after: after.map(part),
                        beforeDays: beforeDays, afterDays: afterDays, seen: series.reduce(into: []) { $0.formUnion($1.series.seen) },
                        openEnds: Set(series.filter { one in one.series.last != nil && !ends.contains { $0 == one.series } }.map(\.item.id)),
                        isOnThisWeek: isOnThisWeek, canChange: canChange)
    }

    /// What couldn't be read of an item whose days are known.
    private func unread(_ item: Item) -> String? {
        if isNameless(item) { return "Give the class a name." }
        return lacksEnd(item) ? "Set when it ends." : nil
    }

    func isNameless(_ item: Item) -> Bool { item.draft.name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// It has no end, and the class we have doesn't say either.
    func lacksEnd(_ item: Item) -> Bool {
        guard item.draft.times.missesEnd(for: item.draft.weekdays) else { return false }
        let saved = item.existingID.map { periods(of: $0) } ?? []
        return !item.draft.weekdays.allSatisfy { day in
            item.draft.times.end(on: day) != nil || saved.contains { weekdays($0).contains(day) && $0.times.start(on: day) == item.draft.times.start(on: day) }
        }
    }

    /// "Change mine" is a choice: the times can be put together into one class.
    func canChange(_ item: Item) -> Bool { !isTogether(item) || item.existingID.flatMap { together[$0] }?.canChange ?? true }

    /// How often it is still has to be asked. Not when it's a part of a class we know.
    func asksHowOften(_ item: Item) -> Bool { item.asksHowOften && !isTogether(item) }

    /// The same for its last day.
    func asksLastDay(_ item: Item) -> Bool { item.asksLastDay && !item.isSkipped && item.draft.howOften != .exactDays && !isTogether(item) }

    /// The days of a class that was found together, as they are or as they will be.
    private func classDays(_ all: Together, _ from: CalendarDay, _ to: CalendarDay) -> [CalendarDay] {
        let days = item(all.lead)?.decision == .replace ? all.afterDays : all.beforeDays
        return days.keys.sorted().map { line.days[$0] }.filter { from <= $0 && $0 <= to }
    }

    /// One line of the question about a class with several times.
    struct Line: Equatable {
        var from: Date
        var to: Date
        var draft: ClassDraft
    }

    /// The class as it is, and as "Change mine" makes it, down to its last day. Nil: an ordinary question.
    func timelines(_ item: Item) -> (yours: [Line], after: [Line])? {
        guard let id = item.existingID, let all = together[id], all.lead == item.id else { return nil }
        func lines(_ parts: [Together.Part]) -> [Line] {
            parts.compactMap { part in
                guard let from = line.days[part.stretch.from].date(in: calendar), let to = line.days[part.stretch.to].date(in: calendar) else { return nil }
                return Line(from: from, to: to, draft: ClassDraft(entry: part.entry))
            }
        }
        return (lines(all.before), lines(all.after))
    }

    /// The class would end sooner than it does now, because the calendar has nothing after some day. The days that
    /// were looked at without finding it, or nil when the calendar gave its last day further on.
    func endsSooner(_ item: Item) -> (last: CalendarDay, nothing: ClosedRange<CalendarDay>?)? {
        guard let id = item.existingID, let all = together[id], all.lead == item.id, let before = all.beforeDays.keys.max(),
              before > all.afterDays.keys.max() ?? -1 else { return nil }
        let last = all.after.last?.stretch.to ?? -1, looked = lookedAt.map { line.number($0.upperBound) } ?? 0
        return (last < 0 ? shifted(today, by: -1) : line.days[last], looked > last ? line.days[last + 1]...line.days[looked] : nil)
    }

    /// "Keep both" would only add times that the class has already, or leave a part of it behind.
    func canKeepBoth(_ item: Item) -> Bool {
        if let id = item.existingID, let all = together[id], all.lead == item.id, all.canChange, all.new != [item.id] { return false }
        return !isSavedAsOne(item)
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
