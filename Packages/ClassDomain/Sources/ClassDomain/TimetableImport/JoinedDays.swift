import Foundation

extension TimetableImport {
    /// A class at 8:30 on Tuesdays and at 9:30 on Fridays is one class: found as one per time, joined here.
    ///
    /// Only when nothing speaks against it: the same name, rhythm and dates, and each weekday once. With two
    /// times on one weekday it isn't clear which belong together, so then they all stay apart, and so do
    /// classes that the timetable already has apart (each with its own days). What was joined is in `parts`, to
    /// take it apart again.
    ///
    /// - Parameter existing: the saved classes that count, so without the days added for a class that was moved.
    public static func joinedByDay(_ classes: [ImportedClass], existing: [ExistingClass] = [], calendar: Calendar) -> [ImportedClass] {
        var families: [[Int]] = []
        for i in classes.indices {
            if let f = families.firstIndex(where: { $0.allSatisfy { isSameSeries(classes[$0], classes[i], calendar) } }) {
                families[f].append(i)
            } else {
                families.append([i])
            }
        }
        var joined: [Int: ImportedClass] = [:], gone: Set<Int> = []
        for family in families where family.count > 1 {
            let members = family.map { classes[$0] }
            guard Set(members.flatMap(\.weekdays)).count == members.reduce(0, { $0 + $1.weekdays.count }) else { continue }
            let owners = members.map { saved($0, in: existing, calendar) }
            let ids = Set(owners.compactMap { $0 }).sorted()
            let together: [[Int]] = ids.count < 2 ? [family] : ids.map { id in zip(family, owners).filter { $0.1 == id }.map(\.0) }
            for one in together where one.count > 1 {
                joined[one[0]] = join(one.map { classes[$0] })
                gone.formUnion(one.dropFirst())
            }
        }
        return classes.indices.filter { !gone.contains($0) }.map { joined[$0] ?? classes[$0] }
    }

    /// The saved class of that name on one of these weekdays.
    private static func saved(_ c: ImportedClass, in existing: [ExistingClass], _ calendar: Calendar) -> String? {
        existing.first {
            nameKey($0.name) == nameKey(c.name) && !($0.recurrence.dateWeekdays(calendar: calendar) ?? $0.weekdays).isDisjoint(with: c.weekdays)
        }?.id
    }

    /// The same class but for its weekday and time.
    private static func isSameSeries(_ a: ImportedClass, _ b: ImportedClass, _ calendar: Calendar) -> Bool {
        let key = nameKey(a.name)
        guard !key.isEmpty, key == nameKey(b.name) else { return false }
        for c in [a, b] {
            // A class seen only on the day it was moved to says nothing about the week.
            guard c.nameChoices.isEmpty, c.startMinute != nil, !c.weekdays.isEmpty, c.replaces == nil, !c.notes.contains(.movedOnce) else { return false }
        }
        if a.firstDay == nil && b.firstDay == nil {
            // From a picture. A rhythm we have to ask about can be another one for each of them.
            guard let rhythm = a.recurrence, !rhythm.isExactDates else { return false }
            return rhythm == b.recurrence && a.lastDay == b.lastDay && a.asksLastDay == b.asksLastDay
        }
        return CalendarRepetition.sameRhythmAndDates(a, b, calendar)
    }

    private static func join(_ all: [ImportedClass]) -> ImportedClass {
        // The shared time is the one of most days.
        let most = all.map(\.weekdays.count).max() ?? 0
        let main = all.first { $0.weekdays.count == most } ?? all[0]
        var out = main
        out.id = all[0].id
        out.notes = []
        out.parts = all
        for c in all {
            for weekday in c.weekdays {
                var day = c.dayTimes[weekday] ?? DayTime()
                if !day.hasOwnTime, c.startMinute != main.startMinute || c.endMinute != main.endMinute {
                    day.startMinute = c.startMinute
                    day.endMinute = c.endMinute
                }
                if day.room == nil, c.room != main.room { day.room = c.room }
                out.dayTimes[weekday] = day == DayTime() ? nil : day
            }
            out.weekdays.formUnion(c.weekdays)
            out.listedDays.formUnion(c.listedDays)
            out.weekdayEnds.merge(c.weekdayEnds) { max($0, $1) }
            out.pausedDays = Set(out.pausedDays + c.pausedDays).sorted()
            out.daysOff = Set(out.daysOff + c.daysOff).sorted()
            out.cancelledDays = Set(out.cancelledDays + c.cancelledDays).sorted()
            out.seenDays = Set(out.seenDays + c.seenDays).sorted()
            for move in c.moves where !out.moves.contains(move) { out.moves.append(move) }
            out.firstDay = [out.firstDay, c.firstDay].compactMap { $0 }.min()
            out.lastDay = [out.lastDay, c.lastDay].compactMap { $0 }.max()
            if case .dates(let a)? = out.recurrence, case .dates(let b)? = c.recurrence { out.recurrence = .exactDates(a + b) }
            for note in c.notes where !out.notes.contains(where: { $0.message == note.message }) { out.add(note) }
        }
        return out
    }
}
