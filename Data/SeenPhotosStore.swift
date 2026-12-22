import Foundation
import Observation

/// Which photos and pieces of news I've already seen, kept on this phone only (nobody is told).
/// Photos are remembered by `StoryPhoto.id` (who and when), so a photo seen in one Crew is seen in all.
@MainActor
@Observable
final class SeenPhotosStore {
    static let shared = SeenPhotosStore()

    /// Entries older than this are dropped: stories only show the current week.
    nonisolated static let keptFor: TimeInterval = 21 * 86_400

    private(set) var seen: Set<String>
    @ObservationIgnored private var seenAt: [String: Date]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    init(defaults: UserDefaults = .standard, key: String = "stories.seen.v1", now: Date = .now) {
        self.defaults = defaults
        self.key = key
        let stored = (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:]
        let kept = Self.pruned(stored.mapValues(Date.init(timeIntervalSince1970:)), at: now)
        seenAt = kept
        seen = Set(kept.keys)
    }

    func mark(_ id: String, now: Date = .now) {
        guard !seen.contains(id) else { return }
        seenAt[id] = now
        seenAt = Self.pruned(seenAt, at: now)
        seen = Set(seenAt.keys)
        defaults.set(seenAt.mapValues(\.timeIntervalSince1970), forKey: key)
    }

    /// Debug: everything is new again.
    func forgetAll() {
        seenAt = [:]
        seen = []
        defaults.removeObject(forKey: key)
    }

    nonisolated static func pruned(_ entries: [String: Date], at now: Date) -> [String: Date] {
        entries.filter { now.timeIntervalSince($0.value) < keptFor }
    }
}
