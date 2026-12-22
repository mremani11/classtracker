import Foundation
import ClassDomain

/// A change in the calendar that the user followed: the class is off on one day, and a class of its own was
/// added for the day it moved to. When the calendar changes again, the import knows which added day to
/// replace or remove (`ImportReview`).
struct FollowedMove: Codable, Hashable {
    /// The class that was moved.
    var classID: String
    /// The day it would have been on, and at what time.
    var from: CalendarDay
    var usualStart: Int
    /// Where the calendar had moved it to.
    var to: CalendarDay
    var startMinute: Int
    var endMinute: Int?
    /// The class that was added for `to`.
    var addedID: String
}

/// The followed moves, only on this phone: JSON in the App Group defaults (a new key), beside the timetable
/// like `TimetableRecurrenceStore`. Never sent anywhere.
enum FollowedMoveStore {
    static let key = "timetable.moves.v1"

    static func all(_ defaults: UserDefaults = AppGroup.defaults) -> [FollowedMove] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([FollowedMove].self, from: $0) } ?? []
    }

    /// After an import. Moves of more than a month ago are history: nothing can change about them.
    static func update(adding new: [FollowedMove], removing old: [FollowedMove], now: Date = .now, calendar: Calendar = .current,
                       defaults: UserDefaults = AppGroup.defaults) {
        let monthAgo = CalendarDay(calendar.date(byAdding: .day, value: -31, to: now) ?? now, calendar: calendar)
        let before = all(defaults)
        let after = before.filter { !old.contains($0) && !new.contains($0) && max($0.from, $0.to) >= monthAgo } + new
        guard after != before, let data = try? JSONEncoder().encode(after) else { return }
        defaults.set(data, forKey: key)
    }
}
