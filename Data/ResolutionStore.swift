import Foundation
import ClassDomain

/// How the user resolved a session the app couldn't verify (or attached a photo to any session).
struct SessionResolution: Codable, Hashable {
    /// Free-text explanation ("phone died, I was there").
    var note: String?
    /// "I missed it": nothing more is asked. It scores like no answer, and a note takes it back.
    var missed: Bool? = nil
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
    static let savedKey = "resolutions.v1"

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = AppGroup.defaults, key: String = ResolutionStore.savedKey) {
        self.defaults = defaults
        self.key = key
    }

    func all() -> [String: SessionResolution] {
        SavedJSON.read([String: SessionResolution].self, key: key, from: defaults) ?? [:]
    }

    func get(_ occurrenceID: String) -> SessionResolution? { all()[occurrenceID] }

    /// Resolves with a note (keeps any photo). A resolved Unverified session counts as attended. False: it's
    /// more than 24 hours after `classEnd`, so nothing was saved.
    func resolve(_ occurrenceID: String, note: String, classEnd: Date, at now: Date = .now) -> Bool {
        answer(occurrenceID, classEnd: classEnd, at: now) {
            $0.note = note
            $0.missed = nil
        }
    }

    /// "I missed it". False as above.
    func resolveMissed(_ occurrenceID: String, classEnd: Date, at now: Date = .now) -> Bool {
        answer(occurrenceID, classEnd: classEnd, at: now) { $0.missed = true }
    }

    private func answer(_ occurrenceID: String, classEnd: Date, at now: Date, _ change: (inout SessionResolution) -> Void) -> Bool {
        guard Attendance.canAnswer(scheduledEnd: classEnd, at: now) else { return false }
        var r = get(occurrenceID) ?? SessionResolution(updatedAt: now)
        change(&r)
        r.claimedMinutes = nil
        r.updatedAt = now
        put(occurrenceID, r)
        return true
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
