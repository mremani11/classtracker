import Foundation

/// How the user resolved a session the app couldn't verify (or attached a photo to any session).
struct SessionResolution: Codable, Hashable {
    /// Free-text explanation ("phone died, I was there").
    var note: String?
    /// Legacy: "how long were you there" from the first resolve screen. Kept only so older saved
    /// resolutions still decode; never written and never used for scoring (a resolved Unverified
    /// session counts as attended, its minutes stay what the tracker measured).
    var claimedMinutes: Int? = nil
    /// An in-app camera photo id (set by the camera flow).
    var photoID: String?
    var updatedAt: Date
}

/// Local store of resolutions, keyed by occurrence id (`SessionSummary.id`). Applied to summaries
/// by `SessionAdapter`, so a resolution shows up in stats, streaks and the session screen.
///
/// Camera hook: call `attachPhoto(_:to:)` after saving a check-in photo, then
/// `AppDataModel.shared.reload()`.
final class ResolutionStore {
    static let shared = ResolutionStore()

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = AppGroup.defaults, key: String = "resolutions.v1") {
        self.defaults = defaults
        self.key = key
    }

    func all() -> [String: SessionResolution] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: SessionResolution].self, from: data) else { return [:] }
        return decoded
    }

    func get(_ occurrenceID: String) -> SessionResolution? { all()[occurrenceID] }

    /// Resolves with a note (keeps any photo). A resolved Unverified session counts as attended.
    func resolve(_ occurrenceID: String, note: String, at now: Date = .now) {
        var r = get(occurrenceID) ?? SessionResolution(updatedAt: now)
        r.note = note
        r.claimedMinutes = nil
        r.updatedAt = now
        put(occurrenceID, r)
    }

    /// Attaches an in-app camera photo to a session (keeps any note).
    func attachPhoto(_ photoID: String, to occurrenceID: String, at now: Date = .now) {
        var r = get(occurrenceID) ?? SessionResolution(updatedAt: now)
        r.photoID = photoID
        r.updatedAt = now
        put(occurrenceID, r)
    }

    func remove(_ occurrenceID: String) {
        var all = all()
        all[occurrenceID] = nil
        save(all)
    }

    func removeAll() { defaults.removeObject(forKey: key) }

    private func put(_ id: String, _ r: SessionResolution) {
        var all = all()
        all[id] = r
        save(all)
    }

    private func save(_ all: [String: SessionResolution]) {
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: key) }
    }
}
