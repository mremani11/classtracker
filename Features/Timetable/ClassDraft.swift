import Foundation
import SwiftUI
import ClassDomain

/// A class while it is being typed in, edited or checked after an import. Plain values; nothing is
/// saved until `entry(id:calendar:now:)` goes through `TimetableConversion` and SwiftData.
struct ClassDraft: Equatable {
    enum HowOften: String, CaseIterable, Identifiable {
        case weekly, everyTwoWeeks, exactDays
        var id: String { rawValue }
    }

    var name = ""
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    var weekdays: Set<Int> = []
    /// Minutes after midnight. Nil = not known yet (an import that couldn't read it).
    var startMinute: Int?
    var endMinute: Int?
    /// Weekdays with another time or room. An empty one is a day the user is about to change. A day that is
    /// unticked keeps its time here until it's saved, for when it's ticked again.
    var dayTimes: [Int: DayTime] = [:]
    /// Nil = not answered yet ("How often is BIO lab?").
    var howOften: HowOften?
    /// Every 2 weeks: a day in one of its weeks. Nil = the first one coming up.
    var anchor: CalendarDay?
    /// Exact days.
    var dates: Set<CalendarDay> = []
    var room = ""
    var placeID = ClassMeeting.noPlaceID
    var termStart: Date
    var termEnd: Date

    /// A new class: every week, 9:00 to 9:50, from today for four months.
    init(now: Date = .now, calendar: Calendar = .current) {
        startMinute = 9 * 60
        endMinute = 9 * 60 + 50
        howOften = .weekly
        termStart = calendar.startOfDay(for: now)
        termEnd = Self.defaultTermEnd(now: now, calendar: calendar)
    }

    static func defaultTermEnd(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .month, value: 4, to: today) ?? today
    }

    /// A saved class. Its recurrence is kept, so saving without a change changes nothing.
    init(entry: TimetableEntry, room: String = "") {
        name = entry.name
        weekdays = Set(entry.weekdays)
        startMinute = entry.startMinute
        endMinute = entry.endMinute
        dayTimes = entry.dayTimes
        placeID = entry.placeID
        termStart = entry.termStart
        termEnd = entry.termEnd
        self.room = room
        set(entry.recurrence)
    }

    /// An imported class: what couldn't be read stays empty.
    init(imported: ImportedClass, termStart: Date, termEnd: Date, calendar: Calendar) {
        name = imported.name
        weekdays = imported.weekdays
        startMinute = imported.startMinute
        endMinute = imported.endMinute
        dayTimes = imported.dayTimes
        room = imported.room ?? ""
        self.termStart = imported.firstDay?.date(in: calendar) ?? termStart
        self.termEnd = imported.lastDay?.date(in: calendar) ?? termEnd
        if let recurrence = imported.recurrence { set(recurrence) }
        if anchor == nil { anchor = imported.seenOn }
    }

    private mutating func set(_ recurrence: MeetingRecurrence) {
        switch recurrence {
        case .weekly:
            howOften = .weekly
        case .everyTwoWeeks(let day):
            howOften = .everyTwoWeeks
            anchor = day
        case .dates(let days):
            howOften = .exactDays
            dates = Set(days)
        }
    }

    // MARK: Times

    var times: WeekTimes {
        get { WeekTimes(startMinute: startMinute, endMinute: endMinute, days: dayTimes) }
        set {
            startMinute = newValue.startMinute
            endMinute = newValue.endMinute
            dayTimes = newValue.days
        }
    }

    /// The weekdays the class is on: with exact days, the ones those fall on.
    func meetingWeekdays(calendar: Calendar = .current) -> Set<Int> {
        howOften == .exactDays ? Set(dates.compactMap { $0.weekday(in: calendar) }) : weekdays
    }

    // MARK: Which days

    /// Nil while it isn't clear yet: no answer, or no exact day picked.
    func recurrence(now: Date = .now, calendar: Calendar = .current) -> MeetingRecurrence? {
        switch howOften {
        case .weekly: return .weekly
        case .everyTwoWeeks:
            guard let day = anchor ?? twoWeekChoices(now: now, calendar: calendar).first else { return nil }
            return .everyTwoWeeks(anchor: day)
        case .exactDays: return dates.isEmpty ? nil : .exactDates(Array(dates))
        case nil: return nil
        }
    }

    /// For "Next one is on": the first class day in each of the next two weeks it could be.
    func twoWeekChoices(now: Date = .now, calendar: Calendar = .current) -> [CalendarDay] {
        var out: [CalendarDay] = []
        var weeks: [DateInterval] = []
        for day in ClassDays.next(14, weekdays: weekdays, recurrence: .weekly, from: firstOpenDay(now: now, calendar: calendar), calendar: calendar) {
            guard let date = day.date(in: calendar) else { continue }
            let week = Scoring.weekInterval(containing: date, calendar: calendar)
            if !weeks.contains(week) {
                weeks.append(week)
                out.append(day)
            }
            if out.count == 2 { break }
        }
        return out
    }

    /// The next day of an every-2-weeks class.
    func nextTwoWeekDay(now: Date = .now, calendar: Calendar = .current) -> CalendarDay? {
        guard howOften == .everyTwoWeeks, let recurrence = recurrence(now: now, calendar: calendar) else { return nil }
        return ClassDays.next(1, weekdays: weekdays, recurrence: recurrence, from: firstOpenDay(now: now, calendar: calendar), calendar: calendar).first
    }

    /// The first day a class can still be on: the first day of the class, or today, or tomorrow when the
    /// class would be over by now.
    private func firstOpenDay(now: Date, calendar: Calendar) -> Date {
        let first = calendar.startOfDay(for: termStart), today = calendar.startOfDay(for: now)
        guard first <= today else { return first }
        let weekday = calendar.component(.weekday, from: now)
        if let end = times.end(on: weekday) ?? times.start(on: weekday), end <= ClassText.minute(of: now, calendar: calendar) {
            return calendar.date(byAdding: .day, value: 1, to: today) ?? now
        }
        return today
    }

    // MARK: Saving

    /// What stops it from being saved, ready to show. Nil = fine.
    func problem(calendar: Calendar = .current) -> String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the class a name." }
        if howOften == nil { return "Choose how often it is." }
        if howOften == .exactDays {
            if dates.isEmpty { return "Pick at least one day." }
        } else if weekdays.isEmpty {
            return "Pick at least one weekday."
        }
        let days = meetingWeekdays(calendar: calendar)
        let times = self.times.kept(for: days)
        guard let start = times.startMinute else { return "Set when it starts." }
        guard let end = times.endMinute else { return "Set when it ends." }
        if end <= start { return "The class must end after it starts (same day)." }
        for weekday in WeekTimes.ordered(days) {
            guard let start = times.start(on: weekday), let end = times.end(on: weekday) else { return "Set when it ends on \(ClassText.weekday(weekday))." }
            if end <= start { return "On \(ClassText.weekday(weekday)), the class must end after it starts." }
        }
        if howOften != .exactDays, calendar.startOfDay(for: termEnd) < calendar.startOfDay(for: termStart) {
            return "The term must end after it starts."
        }
        return nil
    }

    /// The timetable entry, or nil while there is a `problem`. Exact days are bounded by the term, so
    /// the term is widened to cover all of them.
    func entry(id: String, now: Date = .now, calendar: Calendar = .current) -> TimetableEntry? {
        // With exact days the class can be on some of its weekdays only. The times of the others stay, for when
        // it goes back to every week; unless they were never filled in.
        let meeting = meetingWeekdays(calendar: calendar), usual = meeting.union(weekdays)
        let all = self.times.tidied(for: usual)
        let times = all.isComplete(for: usual) ? all : self.times.tidied(for: meeting)
        guard problem(calendar: calendar) == nil, let startMinute = times.startMinute, let endMinute = times.endMinute,
              let recurrence = recurrence(now: now, calendar: calendar) else { return nil }
        var first = calendar.startOfDay(for: termStart)
        var last = calendar.startOfDay(for: termEnd)
        var days = weekdays
        if case .dates(let picked) = recurrence {
            let all = picked.compactMap { $0.date(in: calendar) }
            first = min(first, all.min() ?? first)
            last = max(last, all.max() ?? last)
            // The timetable's weekday stays, so the month calendar can keep pointing at it.
            if days.isEmpty { days = recurrence.dateWeekdays(calendar: calendar) ?? [] }
        }
        return TimetableEntry(id: id, name: name.trimmingCharacters(in: .whitespaces), placeID: placeID,
                              weekdays: days.sorted(), startMinute: startMinute, endMinute: endMinute,
                              termStart: first, termEnd: last, recurrence: recurrence, dayTimes: times.days)
    }
}

/// Days, times and dates of a class as text.
enum ClassText {
    /// "9:00" or "9:00 AM", as the phone is set.
    static func time(_ minute: Int) -> String {
        date(minute).formatted(date: .omitted, time: .shortened)
    }

    /// A clock time today, for the time wheels. Set by hour and minute, so a day when the clocks change
    /// doesn't move it.
    static func date(_ minute: Int, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: .now)
        return ClassTime.session(on: today, startMinute: minute, endMinute: minute + 1, calendar: calendar)?.start
            ?? today.addingTimeInterval(Double(minute) * 60)
    }

    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        ClassTime.minute(of: date, calendar: calendar)
    }

    static func timeRange(_ start: Int, _ end: Int) -> String { "\(time(start)) to \(time(end))" }

    /// Monday first.
    static func ordered(_ weekdays: some Sequence<Int>) -> [Int] { WeekTimes.ordered(weekdays) }

    /// "Mon". Calendar weekdays: 1 = Sunday.
    static func shortWeekday(_ weekday: Int) -> String { Calendar.current.shortWeekdaySymbols[(weekday - 1 + 7) % 7] }

    /// "Monday".
    static func weekday(_ weekday: Int) -> String { Calendar.current.weekdaySymbols[(weekday - 1 + 7) % 7] }

    /// "Mon, Wed, Fri".
    static func days(_ weekdays: some Sequence<Int>) -> String {
        ordered(weekdays).map(shortWeekday).joined(separator: ", ")
    }

    /// "Thursday", or "Mon, Wed" for several.
    static func longDays(_ weekdays: some Collection<Int>) -> String {
        guard weekdays.count == 1, let only = weekdays.first else { return days(weekdays) }
        return weekday(only)
    }

    /// "7 January" in the phone's order.
    static func day(_ day: CalendarDay, calendar: Calendar = .current) -> String {
        guard let date = day.date(in: calendar) else { return "" }
        return date.formatted(.dateTime.day().month(.wide))
    }

    /// "Thu 7 Jan".
    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "Jan 7, 21 · Feb 4".
    static func dates(_ days: some Sequence<CalendarDay>, calendar: Calendar = .current) -> String {
        let byMonth = Dictionary(grouping: days) { MonthPage(containing: $0) }
        return byMonth.keys.sorted().map { month in
            let numbers = byMonth[month, default: []].sorted().map { "\($0.day)" }.joined(separator: ", ")
            return "\(shortMonth(month, calendar: calendar)) \(numbers)"
        }.joined(separator: " · ")
    }

    static func month(_ month: MonthPage, calendar: Calendar = .current) -> String {
        let first = CalendarDay(year: month.year, month: month.month, day: 1).date(in: calendar) ?? .now
        let thisYear = calendar.component(.year, from: .now) == month.year
        return thisYear ? first.formatted(.dateTime.month(.wide)) : first.formatted(.dateTime.month(.wide).year())
    }

    static func shortMonth(_ month: MonthPage, calendar: Calendar = .current) -> String {
        let first = CalendarDay(year: month.year, month: month.month, day: 1).date(in: calendar) ?? .now
        return first.formatted(.dateTime.month(.abbreviated))
    }

    /// "Mon, Wed at 9:00", "Thu every 2 weeks at 14:30", "Jan 7, 21 at 14:30". With another time on some
    /// days: "Tue at 8:30 · Fri at 9:30".
    ///
    /// - Parameter showsEnd: "Mon, Wed, 9:00 to 9:50": where the user checks what we read.
    static func summary(_ draft: ClassDraft, showsEnd: Bool = false, calendar: Calendar = .current) -> String {
        let slots = draft.times.slots(for: draft.meetingWeekdays(calendar: calendar))
        guard slots.count > 1 else {
            let time = at(slots.first?.startMinute ?? draft.startMinute, slots.isEmpty ? draft.endMinute : slots[0].endMinute, showsEnd: showsEnd)
            if draft.howOften == .exactDays {
                return (draft.dates.isEmpty ? "No days yet" : dates(draft.dates, calendar: calendar)) + time
            }
            let on = draft.weekdays.isEmpty ? "No day yet" : days(draft.weekdays)
            return on + (draft.howOften == .everyTwoWeeks ? " every 2 weeks" : "") + time
        }
        let all = slots.map { slot -> String in
            let on = draft.howOften == .exactDays
                ? dates(draft.dates.filter { slot.weekdays.contains($0.weekday(in: calendar) ?? 0) }, calendar: calendar) : days(slot.weekdays)
            return on + at(slot.startMinute, slot.endMinute, showsEnd: showsEnd)
        }
        return (all + (draft.howOften == .everyTwoWeeks ? ["every 2 weeks"] : [])).joined(separator: " · ")
    }

    /// " at 9:00", ", 9:00 to 9:50".
    private static func at(_ start: Int?, _ end: Int?, showsEnd: Bool) -> String {
        switch (start, end) {
        case let (start?, end?) where showsEnd: return ", \(timeRange(start, end))"
        case let (nil, end?) where showsEnd: return ", until \(time(end))"
        case (nil, nil) where showsEnd: return ", no time yet"
        case let (start?, _): return showsEnd ? ", \(time(start)), no end yet" : " at \(time(start))"
        default: return ""
        }
    }

    /// Said before "Change mine" ends a class: what the calendar has nothing for goes, also after those days.
    static func endsSooner(_ last: CalendarDay, _ nothing: ClosedRange<CalendarDay>?, calendar: Calendar = .current) -> String {
        func text(_ day: CalendarDay) -> String { day.date(in: calendar).map { date($0) } ?? "" }
        guard let nothing else { return "In your calendar it stops on \(text(last)). Your classes after that go." }
        let days = nothing.lowerBound == nothing.upperBound ? "on \(text(nothing.lowerBound))" : "from \(text(nothing.lowerBound)) to \(text(nothing.upperBound))"
        return "Nothing in your calendar \(days). Your classes after that go too."
    }

    /// A class with several times, a line for each: "Mon, 9:00 to 9:50", "From Jan 18: Mon, 10:00 to 10:50, until
    /// Apr 9". The last day of the class is always there, and so is a time without class in between.
    static func timeline(_ lines: [ImportReview.Line], now: Date = .now, calendar: Calendar = .current) -> String {
        lines.enumerated().map { n, line in
            let next = n + 1 < lines.count ? lines[n + 1].from : nil
            let goesOn = next.map { calendar.isDate($0, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: line.to) ?? line.to) } ?? false
            return (line.from > now ? "From \(date(line.from)): " : "") + summary(line.draft, showsEnd: true, calendar: calendar)
                + (goesOn ? "" : ", until \(date(line.to))")
        }.joined(separator: "\n")
    }

    /// "SCI 101", or "SCI 101 · Fri in LAB 2" when a day has a room of its own.
    static func rooms(_ shared: String?, _ dayTimes: [Int: DayTime]) -> String {
        let own = ordered(dayTimes.keys).compactMap { day in dayTimes[day]?.room.map { "\(shortWeekday(day)) in \($0)" } }
        let all = [shared].compactMap { $0 } + own
        return all.isEmpty ? "No place" : all.joined(separator: " · ")
    }

    /// "Jan 11 to Apr 9", with the year when it isn't this one.
    static func term(_ first: Date, _ last: Date?) -> String {
        last.map { "\(date(first)) to \(date($0))" } ?? "From \(date(first))"
    }

    /// "Jan 11", with the year when it isn't this one.
    static func date(_ date: Date) -> String {
        let isThisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(isThisYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }

    /// Whether to say "lab" on the screens that pick exact days.
    static func isLab(_ name: String) -> Bool {
        name.range(of: #"\b(lab|labs|laboratory|practical)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// A class as the timetable shows it: what's on now, and a line for each change that is still to come.
struct ClassNowText {
    var now: TimetableEntry
    /// Where it is now.
    var place: String
    /// "From Jan 18: Mon at 10:00", with the new room if that changes too.
    var coming: [String] = []
    /// From when the times are those in the form. Nil: they are now.
    var changesOn: Date?

    /// - Parameter building: the name of a watched place, for a class without a room.
    init(_ entry: TimetableEntry, at date: Date = .now, calendar: Calendar = .current, defaults: UserDefaults = AppGroup.defaults,
         building: (String) -> String?) {
        func place(_ p: TimetableEntry) -> String {
            let rooms = ClassRoomStore.rooms(of: p, defaults: defaults)
            let shared = !rooms.shared.isEmpty ? rooms.shared : p.hasPlace ? building(p.placeID) ?? "Unknown place" : nil
            return ClassText.rooms(shared, rooms.days)
        }
        let all = TimetableConversion.shownPeriods(entry, now: date, calendar: calendar)
        now = all.first ?? entry
        self.place = place(now)
        var before = (times: ClassText.summary(ClassDraft(entry: now), showsEnd: true, calendar: calendar), place: self.place)
        for p in all.dropFirst() {
            let draft = ClassDraft(entry: p)
            let next = (times: ClassText.summary(draft, showsEnd: true, calendar: calendar), place: place(p))
            // The same again: only its building or its last day changed.
            guard next != before else { continue }
            let from = TimetableConversion.firstDay(p)
            coming.append("From \(ClassText.date(from)): \(ClassText.summary(draft, calendar: calendar))" + (next.place == before.place ? "" : " · \(next.place)"))
            before = next
        }
        // From here on it has the times in the form, also when nothing else is new about them.
        if all.count > 1 { changesOn = all.last.map(TimetableConversion.firstDay) }
    }
}

/// What the class's own screen says about a change that is still to come. The form has the times after it, so
/// nobody may think that they change this week there.
enum LaterChangeText {
    static func aboveForm(_ day: Date) -> String {
        "The days, times and room you can change below are the ones from \(ClassText.date(day)). Your classes before that day don’t change."
    }

    static func belowForm(_ day: Date) -> String {
        "New days, times or a new room start on \(ClassText.date(day)). A new name, building or last day starts with the next class that hasn’t begun. Past classes stay as they were."
    }

    static func saved(_ name: String, _ day: Date) -> String { "\(name) saved. New times start \(ClassText.date(day))" }
}

/// The colour stripe of a class in the lists (from `docs/design/source/PickTime.html`), only to tell
/// neighbours apart: the name is always next to it.
struct ClassStripe: View {
    var index: Int
    var height: CGFloat = 42

    static let fill = Color(uiColor: UIColor(hex: 0xB9C8CE))
    static let onFill = Color(uiColor: UIColor(hex: 0x14202A))
    private static let colours: [UInt32] = [0xB9C8CE, 0xF2A27A, 0xC5CDA6, 0xE3B567]

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color(uiColor: UIColor(hex: Self.colours[index % Self.colours.count])))
            .frame(width: 14, height: height)
            .accessibilityHidden(true)
    }
}

/// The room of each class ("SCI 101"), only to show it: it's text, not a watched place. Kept on this
/// phone beside the timetable (a new App Group key), like `TimetableRecurrenceStore`; never sent anywhere.
enum ClassRoomStore {
    static let key = "timetable.room.v1"

    static func room(for classID: String, defaults: UserDefaults = AppGroup.defaults) -> String {
        all(defaults)[classID] ?? ""
    }

    static func set(_ room: String, for classID: String, defaults: UserDefaults = AppGroup.defaults) {
        var map = all(defaults)
        let trimmed = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (map[classID] ?? "") != trimmed else { return }
        map[classID] = trimmed.isEmpty ? nil : trimmed
        defaults.set(map, forKey: key)
    }

    /// Where a class is on one day (1 = Sunday), for a line that has to be right: empty also while a change of
    /// rooms makes it unsure which one it is.
    static func room(for classID: String, on weekday: Int, defaults: UserDefaults = AppGroup.defaults) -> String {
        guard let days = TimetableDayTimesStore.all(defaults) else { return "" }
        let map = all(defaults), shared = map[classID] ?? ""
        let own = days[classID]?.map { $0.days[weekday]?.room ?? shared } ?? []
        // Kept under another period of the class: a change is still to come, or a class of a second period.
        let kept = map.filter { $0.key != classID && TimetableConversion.classID(fromMeetingID: $0.key) == classID }.map(\.value)
        let rooms = Set((own.isEmpty ? [shared] : own) + kept)
        return rooms.count == 1 ? rooms.first ?? "" : ""
    }

    // MARK: While a change is still to come

    /// The rooms of one period of a class (`TimetableConversion.periods`). Until a change starts, what goes on has
    /// the room it had: kept under the period's id, those of single days under their meeting's.
    static func rooms(of period: TimetableEntry, defaults: UserDefaults = AppGroup.defaults) -> (shared: String, days: [Int: DayTime]) {
        let map = all(defaults), classID = TimetableConversion.classID(fromMeetingID: period.id)
        guard period.id != classID, let shared = map[period.id] else { return (map[classID] ?? "", period.dayTimes) }
        var days: [Int: DayTime] = [:]
        for weekday in period.weekdays {
            if let room = map["\(period.id)#d\(weekday)"] { days[weekday] = DayTime(room: room) }
        }
        return (shared, days)
    }

    /// `after` starts later: until then the class keeps the rooms it has in `before`. Call it before the new
    /// room is saved.
    static func keep(_ before: TimetableEntry, until after: TimetableEntry, now: Date = .now, calendar: Calendar = .current,
                     defaults: UserDefaults = AppGroup.defaults) {
        let ids = TimetableConversion.periods(after, now: now, calendar: calendar).map(\.id)
        let id = "\(before.id)#r\(before.revision)"
        var map = all(defaults)
        if ids.contains(id) {
            map[id] = map[before.id] ?? ""
            for (weekday, day) in before.dayTimes { map["\(id)#d\(weekday)"] = day.room }
        }
        save(map, of: before.id, periods: ids, defaults)
    }

    /// After an edit, which can give what goes on until a change another id.
    static func follow(_ before: TimetableEntry, to after: TimetableEntry, now: Date = .now, calendar: Calendar = .current,
                       defaults: UserDefaults = AppGroup.defaults) {
        let old = TimetableConversion.periods(before, now: now, calendar: calendar).map(\.id)
        let new = TimetableConversion.periods(after, now: now, calendar: calendar).map(\.id)
        var map = all(defaults)
        for (from, to) in zip(old.dropLast().reversed(), new.dropLast().reversed()) where from != to {
            for (key, room) in map where key == from || key.hasPrefix(from + "#d") { map[to + key.dropFirst(from.count)] = room }
        }
        save(map, of: before.id, periods: new, defaults)
    }

    /// The class is gone.
    static func forget(_ classID: String, defaults: UserDefaults = AppGroup.defaults) {
        var map = all(defaults)
        map[classID] = nil
        save(map, of: classID, periods: [], defaults)
    }

    /// Without the rooms of periods that are over.
    private static func save(_ map: [String: String], of classID: String, periods: [String], _ defaults: UserDefaults) {
        let kept = map.filter { key, _ in
            !key.hasPrefix(classID + "#") || periods.contains { key == $0 || key.hasPrefix($0 + "#d") }
        }
        if kept != all(defaults) { defaults.set(kept, forKey: key) }
    }

    private static func all(_ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}
