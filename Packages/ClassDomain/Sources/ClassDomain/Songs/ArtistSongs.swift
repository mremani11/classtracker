import Foundation

/// Finding the songs of an artist whose name was typed, alone or with a title. Apple's song search answers with
/// about 25 songs and often misses an artist's own, or finds nothing for an artist with a title. These rules say
/// when to look further, which artist was meant, and where that artist's songs go in the list.
public enum ArtistSongs {
    public struct Artist: Sendable, Hashable {
        public var id: Int
        public var name: String

        public init(id: Int, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// An artist found in what was typed.
    public struct Match: Sendable, Hashable {
        public var artist: Artist
        /// The other words: a title, or part of one. Empty when only the artist was typed.
        public var rest: [String]
        /// The whole name was typed, not only its beginning or nearly.
        public var isExact: Bool
        /// Letters of the name that were typed.
        var length: Int
    }

    /// What the song search alone was good for.
    public enum Need: Sendable, Hashable {
        /// It answers what was typed.
        case nothing
        /// The songs with this title come first; an artist of exactly that name can still follow them.
        case onlyBelow
        case artist
    }

    // MARK: When

    public static func need(_ found: [SongOrder.Found], typed: String) -> Need {
        if isArtist(found, typed: typed) { return .artist }
        let all = words(typed), originals = found.filter { !SongOrder.isCopy($0) }
        guard !all.isEmpty, !originals.contains(where: { hasTitleAndArtist($0, all) }) else { return .nothing }
        let titled = originals.filter { starts($0, with: all) }.count
        // The more words, the less it is a coincidence.
        switch all.count {
        case 1: return titled >= 5 ? .onlyBelow : .artist
        case 2: return titled >= 3 ? .onlyBelow : .artist
        default: return titled >= 1 ? .nothing : .artist
        }
    }

    /// Exactly this artist made several of them: other songs with that name for a title don't hide the artist.
    private static func isArtist(_ found: [SongOrder.Found], typed: String) -> Bool {
        artist(in: found, typed: typed).map { $0.isExact && $0.rest.isEmpty } ?? false
    }

    /// "savior complex phoebe bridgers": every word is in this song, some of them only in the artist's name.
    private static func hasTitleAndArtist(_ one: SongOrder.Found, _ typed: [String]) -> Bool {
        let title = words(one.song.title), artist = words(one.song.artist)
        let typed = typed.filter { !joiningWords.contains($0) }
        let rest = typed.filter { !title.contains($0) }
        return !rest.isEmpty && rest.count < typed.count && has(artist, rest) && !has(artist, typed)
    }

    // MARK: Who

    /// The artist typed, when the song search found several of their songs.
    public static func artist(in found: [SongOrder.Found], typed: String) -> Match? {
        var counts: [Artist: Int] = [:], order: [Artist] = []
        for one in found {
            guard let id = one.artistID else { continue }
            let artist = Artist(id: id, name: one.song.artist)
            if counts[artist] == nil { order.append(artist) }
            counts[artist, default: 0] += 1
        }
        let often = order.enumerated().filter { counts[$0.element, default: 0] >= 3 }
            .sorted { (counts[$1.element, default: 0], $0.offset) < (counts[$0.element, default: 0], $1.offset) }
        return artist(in: often.map(\.element), typed: typed)
    }

    /// The one whose name is at the start or the end of what was typed: a whole name before a part of one, a longer
    /// one before a shorter one, and of the same name the first, which is Apple's best known.
    public static func artist(in artists: [Artist], typed: String) -> Match? {
        let typed = words(typed)
        var best: Match?
        for artist in artists {
            guard let next = match(artist, typed) else { continue }
            guard let old = best else {
                best = next
                continue
            }
            let isBetter = next.isExact == old.isExact ? next.length > old.length : next.isExact
            if isBetter { best = next }
        }
        return best
    }

    /// What to ask Apple's artist search, one after the other until a song is found. It knows most artists when a
    /// title is typed with them, but not all ("che og ginobili"); then the first and the last word may be the artist.
    public static func names(in typed: String) -> [String] {
        let all = words(typed)
        guard let first = all.first, let last = all.last, all.count > 1 else { return [typed] }
        return [typed, first] + (first == last ? [] : [last])
    }

    private static func match(_ artist: Artist, _ typed: [String]) -> Match? {
        let name = words(artist.name)
        guard !name.isEmpty else { return nil }
        // Together, so that "fake mink" is fakemink and "mkgee" is Mk.gee.
        var names = [name.joined()]
        if name.count > 1, name[0] == "the" { names.append(name.dropFirst().joined()) }
        var partial: Match?
        for count in stride(from: typed.count, to: 0, by: -1) {
            for (part, rest) in [(typed.prefix(count), typed.dropFirst(count)), (typed.suffix(count), typed.dropLast(count))] {
                let part = part.joined()
                let isExact = names.contains(part)
                guard isExact || partial == nil && part.count >= fewestLetters
                    && names.contains(where: { $0.hasPrefix(part) || isNearly($0, part) }) else { continue }
                var title = Array(rest)
                while let word = title.first, joiningWords.contains(word) { title.removeFirst() }
                while let word = title.last, joiningWords.contains(word) { title.removeLast() }
                let match = Match(artist: artist, rest: title, isExact: isExact, length: part.count)
                if isExact { return match }
                partial = match
            }
        }
        return partial
    }

    // MARK: Which songs

    /// The artist's songs with the title that was typed; the ones that start with it first.
    public static func titled(_ rest: [String], in songs: [SongOrder.Found], by artist: Artist) -> [SongOrder.Found] {
        let together = rest.joined()
        let hits = songs.filter { one in
            let title = words(one.song.title)
            return has(title + words(one.song.artist), rest) || together.count >= 4 && title.joined().contains(together)
        }
        let tidy = tidied(hits, by: artist)
        return tidy.filter { starts($0, with: rest) } + tidy.filter { !starts($0, with: rest) }
    }

    /// The artist's songs: their own, then the ones they are only a guest on, then clean versions of songs that are
    /// already there. The same recording on a single and an album is there once.
    public static func tidied(_ songs: [SongOrder.Found], by artist: Artist) -> [SongOrder.Found] {
        struct Key: Hashable { var title: [String], artist: [String] }
        func key(_ one: SongOrder.Found) -> Key { Key(title: words(one.song.title), artist: words(one.song.artist)) }
        let full = Set(songs.filter { !$0.song.isClean }.map(key)), name = words(artist.name).joined(separator: " ")
        var seen: Set<Key> = [], seenClean: Set<Key> = []
        var own: [SongOrder.Found] = [], guest: [SongOrder.Found] = [], clean: [SongOrder.Found] = []
        for one in songs {
            let itsKey = key(one)
            guard one.song.isClean ? seenClean.insert(itsKey).inserted : seen.insert(itsKey).inserted else { continue }
            if one.song.isClean, full.contains(itsKey) {
                clean.append(one)
            } else if " \(itsKey.artist.joined(separator: " ")) ".contains(" \(name) ") {
                own.append(one)
            } else {
                guest.append(one)
            }
        }
        return own + guest + clean
    }

    /// Only the artist was typed: their songs that Apple's search put first, the rest of theirs, then what else it found.
    /// When it found several songs of exactly that name ("Hello"), those stay first and the artist's follow.
    public static func list(_ songs: [SongOrder.Found], by artist: Artist, with found: [SongOrder.Found], typed: String) -> [SongOrder.Found] {
        let songs = tidied(songs, by: artist)
        if isTitle(found, typed: typed) { return joined([found, songs]) }
        let name = words(artist.name)
        let known = found.filter { words($0.song.artist) == name && !$0.song.isClean && !SongOrder.isCopy($0) }
        return joined([known, songs, found])
    }

    /// An artist and a title were typed, and the artist has it. A song that is itself called what was typed ("Train
    /// Song") stays above: the artist's name can be a part of its title.
    public static func list(titled: [SongOrder.Found], with found: [SongOrder.Found], typed: String, need: Need) -> [SongOrder.Found] {
        if need == .onlyBelow { return joined([found, titled]) }
        let all = words(typed)
        return joined([found.filter { !SongOrder.isCopy($0) && name(of: $0) == all }, titled, found])
    }

    /// Several songs are called exactly this: "Hello", "Closer".
    private static func isTitle(_ found: [SongOrder.Found], typed: String) -> Bool {
        if isArtist(found, typed: typed) { return false }
        let all = words(typed)
        return found.filter { !SongOrder.isCopy($0) && name(of: $0) == all }.count >= (all.count == 1 ? 5 : 3)
    }

    /// One after the other, each song once.
    public static func joined(_ lists: [[SongOrder.Found]]) -> [SongOrder.Found] {
        var seen: Set<Int> = []
        return lists.flatMap { $0 }.filter { seen.insert($0.song.id).inserted }
    }

    // MARK: Words

    private static let joiningWords: Set<String> = ["by", "from", "feat", "ft"]
    /// Of a name that isn't typed whole.
    private static let fewestLetters = 5

    /// Small letters, no accents or signs. The $ of A$AP Rocky and $uicideboy$ is an s.
    static func words(_ text: String) -> [String] {
        SongOrder.words(text.replacingOccurrences(of: "$", with: "s")).split(separator: " ").map(String.init)
    }

    private static func name(of one: SongOrder.Found) -> [String] {
        let title = one.song.title
        return words(String(title.dropLast(SongOrder.addition(to: title).count)))
    }

    /// The song's name starts with these; the last may be typed in part.
    private static func starts(_ one: SongOrder.Found, with typed: [String]) -> Bool {
        let title = name(of: one)
        guard let last = typed.last, title.count >= typed.count else { return false }
        return title.prefix(typed.count - 1) == typed.dropLast() && title[typed.count - 1].hasPrefix(last)
    }

    /// Every word is there; the last may be typed in part, and a long one with a mistake.
    private static func has(_ words: [String], _ typed: [String]) -> Bool {
        typed.enumerated().allSatisfy { n, word in
            words.contains { $0 == word || n == typed.count - 1 && $0.hasPrefix(word) || isNearly($0, word) }
        }
    }

    /// One letter wrong, missing or too many, or two next to each other swapped; from five letters.
    static func isNearly(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        let a = Array(one), b = Array(other)
        guard min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1 else { return false }
        let same = zip(a, b).prefix(while: { $0 == $1 }).count
        let restA = a.dropFirst(same), restB = b.dropFirst(same)
        if a.count > b.count { return restA.dropFirst() == restB }
        if a.count < b.count { return restA == restB.dropFirst() }
        return restA.dropFirst() == restB.dropFirst()
            || Array(restA.prefix(2)) == Array(restB.prefix(2).reversed()) && restA.dropFirst(2) == restB.dropFirst(2)
    }
}
