import Foundation
import ClassDomain

/// The days on which a class has another time or room (`TimetableEntry.dayTimes`), beside the SwiftData model
/// like `TimetableRecurrenceStore`: JSON in the App Group defaults, on this phone only, a key of its own. A
/// class with one time for all its days has no entry, so a timetable from before this reads as it always did.
///
/// This and the SwiftData row can't be saved in one go, so a crash can come between the two. That's why each
/// entry says which row it belongs to: the new one is added first, the row is saved, and only then the old
/// one goes (`keepOnly`). Whichever row is on disk finds the times that were saved with it.
enum TimetableDayTimesStore {
    static let key = "timetable.dayTimes.v1"

    /// The part of the timetable's row that has to do with times.
    struct Row: Codable, Hashable {
        var revision: Int
        var weekdays: [Int]
        var startMinute: Int
        var endMinute: Int

        init(revision: Int, weekdays: [Int], startMinute: Int, endMinute: Int) {
            self.revision = revision
            self.weekdays = weekdays.sorted()
            self.startMinute = startMinute
            self.endMinute = endMinute
        }

        init(_ e: TimetableEntry) {
            self.init(revision: e.revision, weekdays: e.weekdays, startMinute: e.startMinute, endMinute: e.endMinute)
        }
    }

    struct Version: Codable, Hashable {
        var row: Row
        /// By weekday, 1 = Sunday.
        var days: [Int: DayTime]
    }

    /// By class. Nil = it's there but can't be read, which is not the same as empty.
    static func all(_ defaults: UserDefaults = AppGroup.defaults) -> [String: [Version]]? {
        guard defaults.object(forKey: key) != nil else { return [:] }
        return SavedJSON.read([String: [Version]].self, key: key, from: defaults)
    }

    static func isUnreadable(_ defaults: UserDefaults = AppGroup.defaults) -> Bool { all(defaults) == nil }

    static func days(for classID: String, row: Row, defaults: UserDefaults = AppGroup.defaults) -> [Int: DayTime] {
        all(defaults)?[classID]?.first { $0.row == row }?.days ?? [:]
    }

    /// Before the row is saved. The times of the row that's on disk now stay too.
    static func set(_ days: [Int: DayTime], for classID: String, row: Row, defaults: UserDefaults = AppGroup.defaults) {
        guard var map = all(defaults) else { return }
        let before = map[classID] ?? []
        guard (before.first { $0.row == row }?.days ?? [:]) != days else { return }
        let versions = before.filter { $0.row != row } + (days.isEmpty ? [] : [Version(row: row, days: days)])
        map[classID] = versions.isEmpty ? nil : versions
        write(map, defaults)
    }

    /// After the rows are saved: earlier times and those of classes that are gone go.
    static func keepOnly(_ rows: [String: Row], defaults: UserDefaults = AppGroup.defaults) {
        guard let map = all(defaults) else { return }
        var kept: [String: [Version]] = [:]
        for (classID, versions) in map {
            let current = versions.filter { $0.row == rows[classID] }
            if !current.isEmpty { kept[classID] = current }
        }
        if kept != map { write(kept, defaults) }
    }

    /// In place of what can't be read, in one write. Only when the user says so; `SavedJSON` has kept a copy.
    static func replaceUnreadable(with map: [String: [Version]], defaults: UserDefaults = AppGroup.defaults) {
        if isUnreadable(defaults) { write(map, defaults) }
    }

    private static func write(_ map: [String: [Version]], _ defaults: UserDefaults) {
        if map.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: key)
        }
    }
}
