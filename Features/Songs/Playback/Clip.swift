import Foundation
import ClassDomain

enum SongPart {
    static let seconds = Int(SongClip.maxLength)
    static let fullPreview = SongClip.maxPreviewLength
}

/// What to play of a song.
struct Clip: Hashable {
    /// Apple's id.
    var songID: Int
    /// Nil: nothing to play (no preview, or clips are switched off).
    var preview: URL?
    var start: TimeInterval
    /// The whole preview, once (the search). Else the chosen part, over and over.
    var isWhole = false

    /// A photo's song.
    init(_ song: PostSong) {
        songID = song.id
        preview = song.previewToPlay
        start = song.start
    }

    /// The part from this second on.
    init(_ song: Song, from start: Int) {
        songID = song.id
        preview = song.previewToPlay
        self.start = TimeInterval(start)
    }

    init(wholePreviewOf song: Song) {
        self.init(song, from: 0)
        isWhole = true
    }

    func range(previewLength: TimeInterval) -> ClosedRange<TimeInterval> {
        isWhole ? 0...max(0, min(previewLength, SongPart.fullPreview)) : SongClip.range(start: start, previewLength: previewLength)
    }
}
