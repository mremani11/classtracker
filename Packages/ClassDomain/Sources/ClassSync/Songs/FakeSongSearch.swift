import Foundation
import ClassDomain

/// Made-up songs with a made-up tone: no real music, no cover art, no network. For fake data, previews and tests.
public struct FakeSongSearch: SongSearching {
    /// Thrown by every search and look-up, to see how a screen says it.
    public var failure: SongSearchError?

    public init(failure: SongSearchError? = nil) { self.failure = failure }

    /// Everything there is. Search "song" to get them all.
    public static let catalogue: [Song] = [
        make(1, "Front Row", "The Early Birds"),
        make(2, "Eight A.M. (Snooze Mix)", "Paper Umbrella", isExplicit: true),
        make(3, "Eight A.M.", "Paper Umbrella", isClean: true),
        make(shortID, "Short Break", "Vending Machine Trio"),
        make(5, "Library Whispers", "Quiet Floor", hasPreview: false),
        make(6, "Song for Everyone Who Forgot Their Laptop Charger and Sat Next to the Only Broken Socket",
             "Extension Cord Orchestra"),
        make(7, "Group Project", "One Person Band"),
    ]

    /// Its preview is only 12 seconds.
    static let shortID = 4

    /// The song on a seeded photo, by number.
    static func seeded(_ n: Int) -> PostSong {
        let song = catalogue[n % catalogue.count]
        return PostSong(song, start: Double(n % 4) * 5, previewLength: length(song.id))
    }

    public func search(_ text: String) async throws -> [Song] {
        if let failure { throw failure }
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        return Self.catalogue.filter { song in
            let all = "\(song.title) \(song.artist) song".lowercased()
            return words.allSatisfy { all.contains($0) }
        }
    }

    public func song(id: Int) async throws -> Song? {
        if let failure { throw failure }
        return Self.catalogue.first { $0.id == id }
    }

    /// A tone that goes up a step each second, so the chosen part can be heard. Written once per song.
    public func audioURL(for preview: URL) async throws -> URL {
        let id = Self.catalogue.first { $0.previewLink == preview }?.id ?? 1
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("made-up-song-\(id).wav")
        if !FileManager.default.fileExists(atPath: file.path) {
            try MadeUpTone.wav(seconds: Int(Self.length(id)), pitch: 180 + 20 * Double(id)).write(to: file, options: .atomic)
        }
        return file
    }

    static func length(_ id: Int) -> TimeInterval { id == shortID ? 12 : SongClip.maxPreviewLength }

    /// The links have Apple's hosts, or they wouldn't be taken, but lead nowhere.
    private static func make(_ id: Int, _ title: String, _ artist: String, hasPreview: Bool = true,
                             isExplicit: Bool = false, isClean: Bool = false) -> Song {
        Song(id: id, title: title, artist: artist, link: "https://music.apple.com/us/album/made-up/\(id)",
             preview: hasPreview ? "https://audio-ssl.itunes.apple.com/made-up/\(id).m4a" : nil,
             isExplicit: isExplicit, isClean: isClean)!
    }
}

/// A sound file made of sine waves (WAV, mono, 16 bit).
enum MadeUpTone {
    static let rate = 8000

    static func wav(seconds: Int, pitch: Double) -> Data {
        let steps = [0.0, 2, 4, 7, 9, 12, 9, 7, 4, 2]   // semitones
        var samples = Data(capacity: seconds * rate * 2)
        for second in 0..<max(0, seconds) {
            let frequency = pitch * pow(2, steps[second % steps.count] / 12)
            for i in 0..<rate {
                let t = Double(i) / Double(rate)
                let volume = 0.25 * min(1, t * 20, (1 - t) * 20)   // no clicks between the notes
                append(UInt16(bitPattern: Int16(sin(2 * Double.pi * frequency * t) * volume * 32_767)), to: &samples)
            }
        }
        var out = Data("RIFF".utf8)
        append(UInt32(36 + samples.count), to: &out)
        out.append(Data("WAVEfmt ".utf8))
        append(UInt32(16), to: &out)
        append(UInt16(1), to: &out)   // plain samples
        append(UInt16(1), to: &out)   // mono
        append(UInt32(rate), to: &out)
        append(UInt32(rate * 2), to: &out)
        append(UInt16(2), to: &out)
        append(UInt16(16), to: &out)
        out.append(Data("data".utf8))
        append(UInt32(samples.count), to: &out)
        out.append(samples)
        return out
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
