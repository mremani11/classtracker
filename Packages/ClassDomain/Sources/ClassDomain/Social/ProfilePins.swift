import Foundation

/// A photo a member pinned to their profile. Pins never expire; the phone limits how many new
/// pins a member makes per week (3, see the app's `PinPolicy`). The profile shows pinned photos
/// only, with no likes or counts.
///
/// Self-contained (class label, time taken) because a pin can outlive the weekly feed post that
/// shared the photo.
public struct PinnedPhoto: Codable, Sendable, Hashable, Identifiable {
    /// The shared photo id (`SyncService.publishPhoto`'s result).
    public var photoID: String
    public var classLabel: String
    public var takenAt: Date
    public var pinnedAt: Date

    public init(photoID: String, classLabel: String, takenAt: Date, pinnedAt: Date) {
        self.photoID = photoID
        self.classLabel = classLabel
        self.takenAt = takenAt
        self.pinnedAt = pinnedAt
    }

    public var id: String { photoID }
}

/// Profile pin helpers for screens and sync.
public enum ProfilePins {
    /// One Mon–Sun week of pins on a profile.
    public struct Week: Sendable, Hashable, Identifiable {
        /// Monday 00:00 that starts the week.
        public var start: Date
        /// Newest pin first.
        public var pins: [PinnedPhoto]

        public init(start: Date, pins: [PinnedPhoto]) {
            self.start = start
            self.pins = pins
        }

        public var id: Date { start }
    }

    /// One pin per photo (the latest pin wins), newest pin first (ties by photo id).
    public static func normalised(_ pins: [PinnedPhoto]) -> [PinnedPhoto] {
        var latest: [String: PinnedPhoto] = [:]
        for p in pins {
            if let prev = latest[p.photoID], prev.pinnedAt >= p.pinnedAt { continue }
            latest[p.photoID] = p
        }
        return latest.values.sorted { ($0.pinnedAt, $0.photoID) > ($1.pinnedAt, $1.photoID) }
    }

    /// Pins grouped by the Mon–Sun week (local time) they were made in, newest week first.
    /// Pins dated after `now` are not shown.
    public static func weeks(_ pins: [PinnedPhoto], at now: Date, calendar: Calendar) -> [Week] {
        let visible = normalised(pins).filter { $0.pinnedAt <= now }
        let grouped = Dictionary(grouping: visible) {
            Scoring.weekInterval(containing: $0.pinnedAt, calendar: calendar).start
        }
        return grouped.keys.sorted(by: >).map { Week(start: $0, pins: grouped[$0]!) }
    }
}
