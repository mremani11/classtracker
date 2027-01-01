import Foundation

/// The order of found songs: karaoke, tribute, instrumental, piano, lullaby, kids' and workout copies go behind the
/// others, unless that kind or the song's own artist was typed. Only what is clearly marked as a copy moves; nothing
/// is left out, and within both groups the order found stays. An ordinary artist's own version has no mark, so it isn't moved.
public enum SongOrder {
    /// A found song with what else is known about it, only to order it.
    public struct Found: Sendable, Hashable {
        public var song: Song
        public var album: String
        public var genre: String
        /// Apple's id of the (first) artist.
        public var artistID: Int?

        public init(song: Song, artistID: Int? = nil, album: String? = nil, genre: String? = nil) {
            self.song = song
            self.artistID = artistID
            self.album = album ?? ""
            self.genre = genre ?? ""
        }
    }

    public static func copiesLast(_ found: [Found], typed: String) -> [Song] {
        let typed = words(typed)
        let asked = Set(kinds.indices.filter { has(typed, kinds[$0].asked) })
        var first: [Song] = [], last: [Song] = []
        for one in found {
            let marked = kindsMarked(on: one)
            let stays = marked.isEmpty || !marked.isDisjoint(with: asked) || isArtistTyped(typed, of: one)
            if stays { first.append(one.song) } else { last.append(one.song) }
        }
        return first + last
    }

    /// It has a mark of one of the kinds.
    static func isCopy(_ found: Found) -> Bool { !kindsMarked(on: found).isEmpty }

    // MARK: The artist

    /// An artist whose name has one of these makes copies, so typing a word of that name keeps nothing in its place.
    private static let copyArtists = kinds.flatMap(\.inArtist)
        + ["piano", "cover", "covers", "kids", "hits", "backing", "players"]
    private static let joiningWords: Set<String> = ["the", "and", "by", "with", "feat", "ft"]

    /// The artist's own marked recording: "experience einaudi" means Ludovico Einaudi's "Experience (Solo Piano)".
    /// Words of the song's title don't name an artist, and everything typed must belong to this song: otherwise
    /// another title could look like an artist's name.
    private static func isArtistTyped(_ typed: String, of found: Found) -> Bool {
        let artist = words(found.song.artist), title = words(found.song.title)
        guard !has(artist, copyArtists) else { return false }
        let rest = typed.split(separator: " ").map(String.init)
            .filter { !joiningWords.contains($0) && !has(title, [$0]) }
        return rest.contains { $0.count > 1 } && rest.allSatisfy { has(artist, [$0]) }
    }

    // MARK: The marks

    /// Whole words, small letters, no accents. A word in the song's own name is no mark ("Piano Man", "Lullaby"):
    /// of the title only what is in brackets or after a dash counts, and in the album no word that the name has
    /// ("Karaoke - Single").
    private struct Kind {
        /// Typing one of these keeps this kind where it was found.
        var asked: [String]
        var inTitle: [String] = []
        var inArtist: [String] = []
        var inAlbum: [String] = []
        /// The whole genre.
        var genres: [String] = []
    }

    private static let kinds: [Kind] = [
        Kind(asked: ["karaoke", "backing track", "sing along"],
             inTitle: ["karaoke", "originally performed by", "in the style of", "made famous by", "made popular by",
                       "rendu celebre par", "backing track", "backing version"],
             inArtist: ["karaoke"], inAlbum: ["karaoke"], genres: ["karaoke"]),
        Kind(asked: ["tribute", "cover", "covers"],
             // Not every "tribute": "(Tribute to …)" can be an original for someone.
             inTitle: ["tribute version", "cover"],
             inArtist: ["tribute"], inAlbum: ["cover versions"], genres: ["tribute"]),
        Kind(asked: ["instrumental", "instrumentals", "instrumentale", "string quartet", "strings"],
             inTitle: ["instrumental", "instrumentale"],
             inArtist: ["instrumental", "instrumentals", "vitamin string quartet"]),
        Kind(asked: ["piano"],
             inTitle: ["piano version", "piano cover", "piano arrangement", "piano instrumental", "piano solo",
                       "piano rendition", "piano karaoke", "piano tribute", "piano lullaby", "solo piano", "version piano"],
             inArtist: ["piano tribute", "piano covers", "piano karaoke"],
             inAlbum: ["piano covers", "piano versions", "piano renditions"]),
        Kind(asked: ["lullaby", "lullabies", "babies", "rockabye baby", "lullapop"],
             inTitle: ["lullaby", "for babies"],
             inArtist: ["lullaby", "lullabies", "rockabye baby", "lullapop"],
             inAlbum: ["lullaby renditions", "lullaby versions"], genres: ["lullabies"]),
        // Not the genre "Children’s Music": originals have it too.
        Kind(asked: ["kids", "kidz", "children", "childrens"],
             inTitle: ["kids version", "for kids"],
             inArtist: ["kidz bop", "mini pop kids"], inAlbum: ["kidz bop"]),
        Kind(asked: ["workout", "fitness"],
             inTitle: ["workout"], inArtist: ["workout"], genres: ["fitness workout"]),
    ]

    private static func kindsMarked(on found: Found) -> Set<Int> {
        let added = addition(to: found.song.title), name = words(String(found.song.title.dropLast(added.count)))
        let title = words(added), artist = words(found.song.artist)
        let album = words(found.album), genre = words(found.genre)
        return Set(kinds.indices.filter { i in
            let kind = kinds[i]
            return has(title, kind.inTitle) || has(artist, kind.inArtist)
                || has(album, kind.inAlbum.filter { !has(name, [$0]) })
                || kind.genres.contains { " \($0) " == genre }
        })
    }

    private static func has(_ text: String, _ marks: [String]) -> Bool {
        marks.contains { text.contains(" \($0) ") }
    }

    /// What follows the song's own name: from the first bracket or dash that doesn't start the title.
    static func addition(to title: String) -> String {
        let starts = ["(", "[", " - ", " – ", " — "].compactMap { mark -> String.Index? in
            guard !title.isEmpty else { return nil }
            return title.range(of: mark, range: title.index(after: title.startIndex)..<title.endIndex)?.lowerBound
        }
        return starts.min().map { String(title[$0...]) } ?? ""
    }

    /// " piano version ": a space around every word, so only whole words are found.
    static func words(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0 != "'" && $0 != "’" }
        return " " + plain.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }
}
