import XCTest
@testable import ClassDomain

/// Copies of a song go behind the others. Most rows are as Apple answered them in December 2026.
final class SongOrderTests: XCTestCase {
    private typealias Row = (title: String, artist: String, album: String, genre: String)

    /// The places the rows had, in their new order.
    private func order(_ rows: [Row], _ typed: String) throws -> [Int] {
        let found = try rows.enumerated().map { n, row in
            SongOrder.Found(song: try XCTUnwrap(Song(id: n + 1, title: row.title, artist: row.artist,
                                                     link: "https://music.apple.com/ca/album/x/1?i=\(n + 1)")),
                            album: row.album, genre: row.genre)
        }
        return SongOrder.copiesLast(found, typed: typed).map { $0.id - 1 }
    }

    private func isCopy(_ row: Row, _ typed: String = "song") throws -> Bool {
        try order([row, ("Song", "Band", "Album", "Pop")], typed) == [1, 0]
    }

    func testCopiesGoLastAndTheRestStaysAsFound() throws {
        let rows: [Row] = [
            ("Espresso", "Sabrina Carpenter", "Short n' Sweet", "Pop"),
            ("Espresso (Piano Version)", "Linneo", "Piano Covers (Vol. 2)", "Classical Crossover"),
            ("Espresso", "KIDZ BOP Kids", "KIDZ BOP 50", "Children’s Music"),
            ("Espresso (Working Late Remix)", "Sabrina Carpenter", "Espresso", "Pop"),
            ("Espresso", "Vitamin String Quartet", "VSQ Performs the Hits Of 2024", "Classical Crossover"),
            ("Taste", "Sabrina Carpenter", "Short n' Sweet", "Pop"),
        ]
        XCTAssertEqual(try order(rows, "espresso sabrina carpenter"), [0, 3, 5, 1, 2, 4])
        XCTAssertEqual(try order(rows, "espresso piano"), [0, 1, 3, 5, 2, 4], "that kind was typed, so it stays")
        XCTAssertEqual(try order(rows, "Espresso KIDZ BOP"), [0, 2, 3, 5, 1, 4])
        XCTAssertEqual(try order(Array(rows[1...2]), "espresso"), [0, 1], "only copies: nothing is hidden")
        XCTAssertEqual(try order([], "espresso"), [])
    }

    func testWhatIsACopy() throws {
        let copies: [Row] = [
            ("Wonderwall (Karaoke Version) [Originally Performed By Oasis]", "Zoom Karaoke", "Hits", "Karaoke"),
            ("Wonderwall (In the Style of Oasis)", "The Backing Band", "Hits", "Pop"),
            ("Wonderwall (Version karaoké)", "Les Voix", "Hits", "Pop"),
            ("(I Can't Get No) Satisfaction (Instrumental Version)", "The Band", "Hits", "Rock"),
            ("Someone Like You - Adele Piano Cover", "Celeste Keller", "Single", "Pop"),
            ("Someone Like You", "Max Arnald", "Piano Covers", "Classical Crossover"),
            ("Shape of You", "Rockabye Baby!", "Lullaby Renditions of Ed Sheeran", "Rock"),
            ("Espresso - Sabrina Carpenter for Babies (Lullapop)", "Thomas", "Vol. 2", "Pop"),
            ("Levitating", "Mini Pop Kids", "Mini Pop Kids 19", "Children’s Music"),
            ("Shape of You (Workout Mix 126 BPM)", "Power Music", "Motivation", "Fitness & Workout"),
            ("Someone Like You", "Bump n Grind", "Single", "Tribute"),
        ]
        for row in copies { XCTAssertTrue(try isCopy(row), row.title) }
    }

    /// The words of a copy in a song's own name, and versions by the artist or someone else, stay where they are.
    func testWhatIsNoCopy() throws {
        let others: [Row] = [
            ("Piano Man", "Billy Joel", "Piano Man", "Rock"),
            ("Lullaby", "Shawn Mullins", "Soul's Core", "Pop"),
            ("Cover Me", "Bruce Springsteen", "Born in the U.S.A.", "Rock"),
            ("Tribute", "Tenacious D", "Tenacious D", "Rock"),
            ("Workout Plan", "Band", "Album", "Hip-Hop/Rap"),
            ("I'll Be There (Tribute to a Friend)", "Band", "Album", "Pop"),
            ("Kids", "MGMT", "Oracular Spectacular", "Alternative"),
            ("Undercover (Discovery Mix)", "Band", "Album", "Dance"),
            ("Twinkle, Twinkle, Little Star", "Raffi", "Album", "Children’s Music"),
            ("Blinding Lights (Remix)", "The Weeknd & ROSALÍA", "Single", "R&B/Soul"),
            ("Blinding Lights", "Teddy Swims", "Single", "Pop"),
            ("Let It Go (Live)", "James Bay", "Album", "Alternative"),
        ]
        for row in others { XCTAssertFalse(try isCopy(row), row.title) }
        XCTAssertFalse(try isCopy(("Wonderwall (Karaoke Version)", "Zoom Karaoke", "Hits", "Karaoke"), "wonderwall KARAOKE"))
    }

    /// Also when the album repeats the name.
    func testASongsOwnNameIsNoMark() throws {
        let songs: [(typed: String, row: Row)] = [
            ("kes nailah blackman", ("Workout (feat. Nailah Blackman)", "Kes", "Workout (feat. Nailah Blackman) - Single", "Reggae")),
            ("boomdabash alessandra amoroso", ("Karaoke", "Boomdabash & Alessandra Amoroso", "Karaoke - Single", "Pop")),
            ("coleman hell", ("Karaoke", "Coleman Hell", "Karaoke - Single", "Pop")),
            ("crash adams", ("Karaoke", "Crash Adams", "Karaoke - Single", "Pop")),
        ]
        for song in songs {
            XCTAssertFalse(try isCopy(song.row, song.typed), song.typed)
            XCTAssertFalse(try isCopy(song.row, "song"), "\(song.typed), without the artist")
        }
        XCTAssertTrue(try isCopy(("Karaoke (Karaoke Version)", "The Band", "Karaoke - Single", "Pop")))
        XCTAssertTrue(try isCopy(("Hello", "The Band", "Karaoke - Single", "Pop")))
        XCTAssertFalse(try isCopy(("All of Me (Tiësto's Birthday Treatment Remix)", "John Legend",
                                   "Men's Health UK: Ultimate Workout", "Pop")), "an original on a collection")
    }

    func testAnArtistsOwnRecordingStaysWhenTheArtistWasTyped() throws {
        let path: Row = ("The Path of the Wind (Instrumental)", "Joe Hisaishi", "My Neighbor Totoro", "Original Score")
        let loved: Row = ("Someone You Loved (Lewis Capaldi Cover)", "Passenger", "Patchwork", "Pop")
        let experience: Row = ("Experience (Solo Piano)", "Ludovico Einaudi", "Undiscovered, Vol. 2", "Classical")
        for (typed, row) in [("path of the wind hisaishi", path), ("passenger someone you loved", loved),
                             ("experience einaudi", experience), ("Experience by Ludovico Einaudi", experience)] {
            XCTAssertFalse(try isCopy(row, typed), typed)
        }
        for (typed, row) in [("path of the wind", path), ("someone you loved", loved), ("experience", experience),
                             ("someone you loved lewis capaldi", loved)] {
            XCTAssertTrue(try isCopy(row, typed), typed)
        }
    }

    /// A title that shares a word with a copy's artist, and names only copies have.
    func testATitleDoesNotNameAnArtist() throws {
        let copies: [(typed: String, row: Row)] = [
            ("path of the wind", ("Path of the Wind (Piano Version)", "The Wind Players", "Single", "Classical")),
            ("path of the wind", ("Path of the Wind (Instrumental)", "Wind & Sea", "Single", "Classical")),
            ("someone like you", ("Hello (Instrumental)", "You & Me", "Single", "Pop")),
            ("the hello", ("Hello (Instrumental)", "The Band", "Single", "Pop")),
            ("hello adele", ("Hello (Instrumental)", "Adele Karaoke", "Single", "Pop")),
            ("hello players", ("Hello", "Flying Fingers & Piano Tribute Players", "Single", "Pop")),
            ("hello hits", ("Hello", "Karaoke Hits", "Single", "Pop")),
            ("wonderwall oasis", ("Wonderwall (In the Style of Oasis)", "The Band", "Single", "Pop")),
        ]
        for copy in copies { XCTAssertTrue(try isCopy(copy.row, copy.typed), "\(copy.typed): \(copy.row.artist)") }
    }

    func testWhatFollowsTheName() {
        XCTAssertEqual(SongOrder.addition(to: "Piano Man"), "")
        XCTAssertEqual(SongOrder.addition(to: ""), "")
        XCTAssertEqual(SongOrder.addition(to: "Song - Piano (Live)"), " - Piano (Live)")
        XCTAssertEqual(SongOrder.addition(to: "(One) Two [Cover]"), "[Cover]")
        XCTAssertEqual(SongOrder.addition(to: "Anti-Hero"), "")
        XCTAssertEqual(SongOrder.words("Ça va, Children’s  [Mix]"), " ca va childrens mix ")
    }
}
