import Foundation

/// What is going on around the phone that a song has to make room for.
struct ClipSurroundings: Equatable {
    /// My own music, a podcast or a call. Never interrupted and never played over.
    var ownMusic = false
    /// Another app makes sound that lets others sound with it. Nothing starts by itself over it; a tap does.
    var otherSound = false
    /// One of my classes is on (the camera's window), or may be: the timetable can't be read.
    var classIsOn = false
    /// It would talk over the reading.
    var voiceOver = false
    /// Headphones were pulled out, a call came in, or the app was in the background: silent until I tap play or open
    /// Stories (or the song sheet) anew.
    var isHalted = false

    var letSongsStart: Bool { !ownMusic && !otherSound && !classIsOn && !voiceOver && !isHalted }
}

/// One song's time on the screen: does it play, and what does its button show. Pure, so every rule in
/// `docs/design/songs.md` ("The sound button") is tested without a phone.
struct ClipTurn: Equatable {
    enum Place: Equatable {
        /// Starts by itself with its photo; its button is the sound of all photos.
        case stories
        /// "Choose the part": starts by itself, with a play button.
        case choosing
        /// Home and the search: silent until tapped.
        case byHand
    }

    enum Button: Equatable {
        /// Stories: the sound of every photo, on or off.
        case soundOn, soundOff
        /// This song only.
        case play, pause
    }

    let place: Place
    /// False: only the label (no preview, or clips are switched off).
    let hasClip: Bool
    /// It should be heard. Whether it is depends on the network too.
    private(set) var wantsSound: Bool
    /// It doesn't start by itself (any more): only a tap does it.
    private(set) var isByHand: Bool

    /// - Parameter isSoundOn: what the button in Stories remembers.
    init(_ place: Place, hasClip: Bool, surroundings: ClipSurroundings, isSoundOn: Bool) {
        self.place = place
        self.hasClip = hasClip
        isByHand = place == .byHand || !surroundings.letSongsStart
        wantsSound = hasClip && !isByHand && (place == .choosing || isSoundOn)
    }

    /// Nil: there is nothing to play.
    var button: Button? {
        guard hasClip else { return nil }
        if place == .stories, !isByHand { return wantsSound ? .soundOn : .soundOff }
        return wantsSound ? .pause : .play
    }

    /// Something around it changed. That only ever stops a song: what has made room waits for a tap, or music I
    /// pause would be followed by a song I didn't ask for.
    mutating func changed(_ now: ClipSurroundings) {
        guard !now.letSongsStart else { return }
        // Started with a tap it goes on in class, with VoiceOver and over sound that mixes: I asked for it.
        if now.ownMusic || now.isHalted || !isByHand { stop() }
    }

    /// The button. Returns the new sound setting when it's the one that is remembered.
    mutating func tap() -> Bool? {
        switch button {
        case .soundOn: wantsSound = false
        case .soundOff: wantsSound = true
        case .play:
            wantsSound = true
            return nil
        case .pause:
            wantsSound = false
            return nil
        case nil: return nil
        }
        return wantsSound
    }

    /// It ended, couldn't be played, or another song took over: a tap plays it (again).
    mutating func stop() {
        wantsSound = false
        isByHand = true
    }
}

/// Which 15 seconds of a preview play, in whole seconds ("Choose the part").
struct PartChoice: Equatable {
    /// As the player measured it; a full preview until then.
    private(set) var length: TimeInterval
    private(set) var start: Int

    init(start: Int = 0, length: TimeInterval = SongPart.fullPreview) {
        self.length = length
        self.start = 0
        move(to: start)
    }

    /// Previews are a hair longer or shorter than their seconds.
    var seconds: Int { min(Int(SongPart.fullPreview), max(1, Int(length.rounded()))) }
    var lastStart: Int { max(0, seconds - SongPart.seconds) }
    var end: Int { min(seconds, start + SongPart.seconds) }
    /// All of a short preview plays: nothing to choose.
    var canMove: Bool { lastStart > 0 }

    mutating func move(to second: Int) { start = min(lastStart, max(0, second)) }

    /// A second later or earlier, for VoiceOver.
    mutating func step(later: Bool) { move(to: start + (later ? 1 : -1)) }

    mutating func measured(_ length: TimeInterval) {
        guard length.isFinite, length > 0 else { return }
        self.length = length
        move(to: start)
    }

    /// Where a slide over a strip this wide leads, from where it started.
    func slid(from first: Int, by distance: Double, width: Double) -> Int {
        guard width > 0 else { return first }
        return min(lastStart, max(0, first + Int((distance / width * Double(seconds)).rounded())))
    }

    var words: String { "\(Self.clock(start)) to \(Self.clock(end))" }
    var spoken: String { "second \(start) to second \(end) of \(seconds)" }

    static func clock(_ second: Int) -> String { String(format: "%d:%02d", second / 60, second % 60) }
}
