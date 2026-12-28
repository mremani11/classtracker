import Foundation
import Observation

/// Photos that reached a Crew without their song, because its server refuses songs (the new Firestore rules aren't
/// pasted yet). The server answers after the post screen is closed, maybe after a relaunch, so it's kept here until
/// a screen has said it: show `message`, then `clear()`.
@MainActor
@Observable
final class SongNotices {
    static let shared = SongNotices()
    static let key = "songs.leftOut.v1"

    struct Notice: Codable, Equatable {
        var photoID: String
        var crewID: String
        /// The song's title.
        var title: String
    }

    private(set) var waiting: [Notice]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        waiting = Self.saved(in: defaults)
    }

    func add(_ notice: Notice) {
        // Read again: the app can start before the phone is first unlocked, when nothing saved can be read.
        let saved = Self.saved(in: defaults)
        waiting = saved + waiting.filter { !saved.contains($0) }
        guard !waiting.contains(where: { $0.photoID == notice.photoID }) else { return }
        waiting.append(notice)
        if let data = try? JSONEncoder().encode(waiting) { defaults.set(data, forKey: Self.key) }
    }

    func clear() {
        waiting = []
        defaults.removeObject(forKey: Self.key)
    }

    /// Nil: nothing to say. A photo in several Crews is said once.
    var message: String? { Self.message(for: waiting) }

    static func message(for notices: [Notice]) -> String? {
        let titles = Set(notices.map(\.title))
        guard let title = titles.first else { return nil }
        return titles.count == 1 ? "Your photo is posted, but “\(title)” couldn’t go with it."
            : "Your photos are posted, but their songs couldn’t go with them."
    }

    private static func saved(in defaults: UserDefaults) -> [Notice] {
        SavedJSON.read([Notice].self, key: key, from: defaults) ?? []
    }
}
