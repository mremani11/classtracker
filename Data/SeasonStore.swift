import Foundation
import ClassDomain

/// The user's scoring season ("Second semester", 6 Jan – 30 Apr), stored locally as JSON.
/// Default: no season.
///
/// Used only when there is no circle. In a circle the season is a circle setting
/// (`SyncService.proposeSeason`, `GroupSnapshot.settings(at:).season`): Home and the season
/// editor switch to it (see `HomeSocialOverlay.season` and `SeasonEditorView`).
final class SeasonStore {
    static let shared = SeasonStore()

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = AppGroup.defaults, key: String = "season.v1") {
        self.defaults = defaults
        self.key = key
    }

    /// The saved season, or nil when none is set (or the saved one is unreadable or invalid).
    func get() -> Season? {
        guard let data = defaults.data(forKey: key),
              let season = try? JSONDecoder().decode(Season.self, from: data),
              season.isValid else { return nil }
        return season
    }

    /// Saves a valid season; an invalid one (end not after start) is refused.
    @discardableResult
    func set(_ season: Season) -> Bool {
        guard season.isValid, let data = try? JSONEncoder().encode(season) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    func clear() { defaults.removeObject(forKey: key) }

    /// A season from the editor's day pickers: from 00:00 on `firstDay` up to (not including)
    /// 00:00 on the day after `lastDay`. Nil when the last day is not after the first day.
    static func season(id: String = UUID().uuidString, name: String, firstDay: Date, lastDay: Date,
                       calendar: Calendar) -> Season? {
        let start = calendar.startOfDay(for: firstDay)
        let last = calendar.startOfDay(for: lastDay)
        guard last > start, let end = calendar.date(byAdding: .day, value: 1, to: last) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Season(id: id, name: trimmed.isEmpty ? "Season" : trimmed, start: start, end: end)
    }

    /// The last day shown in the editor (the exclusive end minus one day).
    static func lastDay(of season: Season, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: -1, to: season.end) ?? season.end
    }
}
