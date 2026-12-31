import Foundation
import ClassDomain

/// Made-up songs with a made-up tone: no real music or covers, no network. The app never finds
/// these in a search: they are on the example people's photos, in previews and in tests.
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
        make(5, "Library Whispers", "Quiet Floor", hasPreview: false, hasCover: false),
        make(6, "Song for Everyone Who Forgot Their Laptop Charger and Sat Next to the Only Broken Socket",
             "Extension Cord Orchestra"),
        make(7, "Group Project", "One Person Band"),
    ]

    /// Its preview is only 12 seconds.
    static let shortID = 4

    /// Its page leads nowhere, so it must not be opened.
    public static func isMadeUp(_ song: PostSong) -> Bool { catalogue.contains { $0.link == song.link } }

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

    /// Two colours and a dot, the same for every size.
    public func coverData(for artwork: URL) async throws -> Data {
        MadeUpCover.bmp(Self.catalogue.first { $0.artwork == artwork || $0.largeArtwork == artwork }?.id ?? 0)
    }

    static func length(_ id: Int) -> TimeInterval { id == shortID ? 12 : SongClip.maxPreviewLength }

    /// The links have Apple's hosts, or they wouldn't be taken, but lead nowhere.
    private static func make(_ id: Int, _ title: String, _ artist: String, hasPreview: Bool = true, hasCover: Bool = true,
                             isExplicit: Bool = false, isClean: Bool = false) -> Song {
        Song(id: id, title: title, artist: artist, link: "https://music.apple.com/us/album/made-up/\(id)",
             preview: hasPreview ? "https://audio-ssl.itunes.apple.com/made-up/\(id).m4a" : nil,
             artwork: hasCover ? "https://is1-ssl.mzstatic.com/made-up/\(id)/100x100bb.jpg" : nil,
             isExplicit: isExplicit, isClean: isClean)!
    }
}

/// A small square picture (BMP, 24 bit).
enum MadeUpCover {
    static let side = 150

    static func bmp(_ n: Int) -> Data {
        // Blue, green, red.
        let colors: [[UInt8]] = [[92, 60, 214], [150, 110, 30], [70, 140, 60], [40, 120, 230], [140, 50, 120], [60, 170, 200], [90, 90, 90]]
        let back = colors[abs(n) % colors.count], front = colors[(abs(n) + 3) % colors.count]
        let padding = (4 - side * 3 % 4) % 4, size = (side * 3 + padding) * side
        var out = Data("BM".utf8)
        for value in [54 + size, 0, 54, 40, side, side] { out.append(littleEndian: UInt32(value)) }
        for value in [1, 24] { out.append(littleEndian: UInt16(value)) }
        for value in [0, size, 2835, 2835, 0, 0] { out.append(littleEndian: UInt32(value)) }
        let middle = Double(side) / 2
        for y in 0..<side {
            for x in 0..<side {
                let dx = Double(x) - middle, dy = Double(y) - middle
                let isDot = (dx * dx + dy * dy).squareRoot() < middle * 0.4
                out.append(contentsOf: isDot ? [235, 245, 250] : x > y ? front : back)
            }
            out.append(contentsOf: [UInt8](repeating: 0, count: padding))
        }
        return out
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
                samples.append(littleEndian: UInt16(bitPattern: Int16(sin(2 * Double.pi * frequency * t) * volume * 32_767)))
            }
        }
        var out = Data("RIFF".utf8)
        out.append(littleEndian: UInt32(36 + samples.count))
        out.append(Data("WAVEfmt ".utf8))
        out.append(littleEndian: UInt32(16))
        out.append(littleEndian: UInt16(1))   // plain samples
        out.append(littleEndian: UInt16(1))   // mono
        out.append(littleEndian: UInt32(rate))
        out.append(littleEndian: UInt32(rate * 2))
        out.append(littleEndian: UInt16(2))
        out.append(littleEndian: UInt16(16))
        out.append(Data("data".utf8))
        out.append(littleEndian: UInt32(samples.count))
        out.append(samples)
        return out
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
