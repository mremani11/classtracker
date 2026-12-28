import Foundation

/// The one switch for playing song clips. Off: nobody's phone plays or loads a preview, and a photo still shows
/// its song's title and the link to Apple Music. Change it here and build; saved posts don't change.
///
/// Everything that plays asks `PostSong.previewToPlay` or `Song.previewToPlay`, which are nil when it's off.
public enum SongPlayback {
    public static let isOn = true

    static func toPlay(_ link: URL?, isOn: Bool = SongPlayback.isOn) -> URL? { isOn ? link : nil }
}

/// Which part of a song's preview plays on a photo: at most 15 seconds, always inside the preview.
///
/// Only the start is stored. Apple doesn't say how long a preview is (30 seconds as a rule, sometimes less), so
/// pass the length the player measured.
public enum SongClip {
    public static let maxLength: TimeInterval = 15
    /// How long a preview is as a rule, and the most that is used of one.
    public static let maxPreviewLength: TimeInterval = 30
    /// The latest start a post can have: that of a full preview.
    public static let latestStart = maxPreviewLength - maxLength

    /// The latest start in a preview this long; 0 when all of it plays.
    public static func latestStart(previewLength: TimeInterval) -> TimeInterval {
        max(0, usable(previewLength) - maxLength)
    }

    /// `start` moved into the preview, in tenths of a second. What a slider's value becomes.
    public static func start(_ start: TimeInterval, previewLength: TimeInterval) -> TimeInterval {
        guard start.isFinite else { return 0 }
        let latest = latestStart(previewLength: previewLength)
        return (min(latest, max(0, start)) * 10).rounded(.down) / 10
    }

    /// What plays: from `start`, 15 seconds or all of a shorter preview.
    public static func range(start: TimeInterval, previewLength: TimeInterval) -> ClosedRange<TimeInterval> {
        let from = Self.start(start, previewLength: previewLength)
        return from...min(from + maxLength, usable(previewLength))
    }

    /// A length that isn't known (not loaded yet) counts as a full preview.
    private static func usable(_ length: TimeInterval) -> TimeInterval {
        length.isFinite ? min(maxPreviewLength, max(0, length)) : maxPreviewLength
    }
}
