import Foundation
import ClassDomain

/// A whole finished semester for a made-up Crew, for the yearbook (`docs/design/screens/13-yearbook-*.jpg`):
/// 16 weeks that ended with the last finished week, 8 classes a week each. I went to 118 of 128, with 6
/// weeks in a row without missing one. The others are made so that each earns another award, and the first
/// one sits in class at the same time as me most. Only the classes are made up: the awards and numbers come
/// from the same rules as with real ones (`Yearbooks`).
extension SeedData {
    public static let yearbookWeeks = 16

    public static func finishedSemester(now: Date, calendar: Calendar) -> Semester {
        let end = Recaps.lastFinishedWeek(before: now, calendar: calendar).end
        let start = calendar.date(byAdding: .day, value: -7 * yearbookWeeks, to: end) ?? end
        return Semester(id: WeekPages.weekID(start, calendar: calendar), start: start, end: end, readyAt: end)
    }

    /// One class of somebody's week: day 0 is Monday.
    private typealias Slot = (day: Int, hour: Int, label: String)

    private struct Student {
        var slots: [Slot]
        /// - Parameters: week (from 0), day (0 is Monday), place in the week (from 0).
        var misses: (Int, Int, Int) -> Bool
        /// Takes a photo in every class.
        var photographs = false
    }

    /// My missed classes, counted from the first one: single ones, so I'm back right after each.
    private static let myMisses: Set<Int> = [23, 24, 36, 47, 48, 60, 114, 115, 119, 121]

    private static let mySlots: [Slot] = [
        (0, 10, "BIO 201"), (0, 14, "ECON 101"), (1, 9, "STAT 200"), (1, 13, "HIST 120"),
        (2, 10, "BIO 201"), (2, 14, "ECON 101"), (3, 13, "HIST 120"), (4, 11, "CHEM 110"),
    ]

    private static let students: [Student] = [
        // Up early, and in class when I am.
        Student(slots: [(0, 8, "PHYS 151"), (0, 10, "BIO 201"), (1, 8, "CHEM 110"), (2, 8, "PHYS 151"),
                        (2, 10, "BIO 201"), (3, 8, "CHEM 110"), (3, 13, "HIST 120"), (4, 11, "STAT 200")],
                misses: { week, _, place in (week == 5 || week == 11) && place >= 6 }),
        // Not up early.
        Student(slots: [(0, 11, "ECON 101"), (1, 13, "HIST 120"), (2, 8, "PHYS 151"), (2, 12, "ECON 101"),
                        (3, 10, "BIO 201"), (3, 15, "STAT 200"), (4, 8, "PHYS 151"), (4, 13, "BIO 201")],
                misses: { week, _, place in week == 8 || ((3...7).contains(week) && (place == 2 || place == 6)) }),
        // Misses a class now and then, but never on a Friday.
        Student(slots: [(0, 9, "STAT 200"), (1, 11, "PHYS 151"), (2, 14, "ECON 101"), (2, 16, "HIST 120"),
                        (3, 9, "STAT 200"), (3, 14, "PHYS 151"), (4, 9, "CHEM 110"), (4, 11, "CHEM 110")],
                misses: { week, day, _ in (week == 4 || week == 12) && day < 4 }),
        Student(slots: [(0, 14, "ECON 101"), (0, 16, "BIO 201"), (1, 9, "STAT 200"), (1, 15, "HIST 120"),
                        (2, 11, "BIO 201"), (3, 11, "HIST 120"), (3, 16, "ECON 101"), (4, 10, "CHEM 110")],
                misses: { week, day, _ in week == 9 && day >= 3 }, photographs: true),
        // Gone for weeks at a time.
        Student(slots: [(0, 12, "HIST 120"), (0, 15, "PHYS 151"), (1, 10, "BIO 201"), (1, 16, "CHEM 110"),
                        (2, 9, "HIST 120"), (2, 13, "PHYS 151"), (3, 12, "BIO 201"), (4, 15, "CHEM 110")],
                misses: { week, _, _ in [2, 3, 10, 11, 12].contains(week) }),
        // Nothing special, in a bigger Crew.
        Student(slots: [(0, 12, "HIST 120"), (0, 15, "PHYS 151"), (1, 10, "BIO 201"), (1, 16, "CHEM 110"),
                        (2, 9, "HIST 120"), (2, 13, "PHYS 151"), (3, 12, "BIO 201"), (4, 15, "CHEM 110")],
                misses: { week, _, _ in week == 6 }),
    ]

    /// Everyone's classes in `finishedSemester`.
    public static func finishedSemesterSessions(memberIDs: [String], me: String, now: Date, calendar: Calendar) -> [SessionSummary] {
        let semester = finishedSemester(now: now, calendar: calendar)
        var out: [SessionSummary] = []
        func add(_ id: String, slots: [Slot], went: (Int, Int, Int) -> Bool, photo: (Int) -> Bool) {
            for week in 0..<yearbookWeeks {
                for (place, slot) in slots.enumerated() {
                    guard let day = calendar.date(byAdding: .day, value: 7 * week + slot.day, to: semester.start),
                          let start = calendar.date(bySettingHour: slot.hour, minute: 0, second: 0, of: day) else { continue }
                    let there = went(week, slot.day, place), number = week * slots.count + place
                    let classID = slot.label.lowercased().replacingOccurrences(of: " ", with: "")
                    var s = SessionSummary(id: "yearbook-\(classID)-\(slot.hour)-\(id):\(dayKey(start, calendar))",
                                           memberID: id, classID: classID, classLabel: slot.label, scheduledStart: start,
                                           scheduledEnd: start.addingTimeInterval(50 * 60),
                                           minutesPresent: there ? 50 : 0, status: there ? .verified : .missed)
                    if there, photo(number) { s.photoID = "seed-yearbook-\(id)-\(number)" }
                    out.append(s)
                }
            }
        }
        for (i, id) in memberIDs.filter({ $0 != me }).enumerated() {
            let student = students[min(i, students.count - 1)]
            add(id, slots: student.slots, went: { !student.misses($0, $1, $2) }, photo: { student.photographs || $0 % 3 == 0 })
        }
        if memberIDs.contains(me) {
            add(me, slots: mySlots, went: { week, _, place in !myMisses.contains(week * mySlots.count + place) }, photo: { $0 % 5 != 1 })
        }
        return out.sorted { ($0.scheduledStart, $0.memberID, $0.id) < ($1.scheduledStart, $1.memberID, $1.id) }
    }
}
