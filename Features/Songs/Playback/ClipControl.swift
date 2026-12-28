import SwiftUI
import Observation
import ClassDomain

/// A song on one screen: what its button shows and does (`ClipTurn`), and the clip that goes with it.
@MainActor
@Observable
final class ClipControl {
    enum Problem: Equatable {
        case ownMusic, cannotPlay

        var words: String {
            switch self {
            case .ownMusic: return "Your own music is on. Pause it to hear this."
            case .cannotPlay: return "This song can’t be played right now"
            }
        }
    }

    enum Hold: Hashable {
        /// Comments or a question is over it: it goes on after.
        case covered
        /// A finger moves the part.
        case sliding
        /// Control Center or a notification is over the app: it goes on after.
        case away
    }

    private(set) var clip: Clip?
    /// The photo it's on, so that coming back to it goes on instead of starting again.
    private(set) var owner: String?
    private(set) var turn: ClipTurn?
    /// Only after a tap: what starts by itself and can't says nothing.
    @ObservationIgnored var onProblem: @MainActor (Problem) -> Void = { Feedback.shared.problem($0.words) }

    private var playing: UUID?
    @ObservationIgnored private var wasOpened = false
    /// Goes up when a song goes: what was still on its way for it no longer counts.
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var holds: Set<Hold> = []
    @ObservationIgnored private var wasTapped = false
    @ObservationIgnored private var goesOnAt: TimeInterval?
    @ObservationIgnored private let player: SongPlayer
    @ObservationIgnored private let sound: SongSound

    init(player: SongPlayer? = nil, sound: SongSound? = nil) {
        self.player = player ?? .shared
        self.sound = sound ?? .shared
    }

    /// For the ring and the line. Ask for it again and again: nothing tells when it changes.
    var position: TimeInterval? { player.position(of: playing) }

    /// How long the preview is, once it's open.
    var length: TimeInterval? { clip.flatMap { player.knownLength(of: $0) } }
    var isOn: Bool { turn?.wantsSound == true }

    /// Also for a photo that isn't up yet, so that its button doesn't change when it is.
    func button(for clip: Clip, _ place: ClipTurn.Place, on owner: String? = nil) -> ClipTurn.Button? {
        if self.clip == clip, self.owner == owner, let turn { return turn.button }
        return ClipTurn(place, hasClip: clip.preview != nil, surroundings: player.surroundings, isSoundOn: sound.isOn).button
    }

    /// This song's turn. Nothing plays yet: `keepUp` or a tap starts it.
    func show(_ clip: Clip, _ place: ClipTurn.Place, on owner: String? = nil) {
        end()
        self.clip = clip
        self.owner = owner
        wasTapped = false
        turn = ClipTurn(place, hasClip: clip.preview != nil, surroundings: player.surroundings, isSoundOn: sound.isOn)
    }

    /// A photo came up: its song starts a moment later, once `isAtRest`, so that passing by makes no sound.
    func begin(_ clip: Clip, _ place: ClipTurn.Place, on owner: String, after wait: Duration = .milliseconds(400),
               isAtRest: () -> Bool = { true }) async {
        if self.owner != owner { end() }
        let start = visit
        await player.lookAround()
        guard !Task.isCancelled, visit == start else { return }
        if self.owner != owner { show(clip, place, on: owner) }
        let shown = visit
        repeat {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, visit == shown else { return }
        } while !isAtRest()
        await keepUp(visit: shown)
    }

    /// Stories or the song sheet were opened: what was halted may start. Only the first time; what is halted while
    /// they are open stays so until a tap.
    func opened() {
        guard !wasOpened else { return }
        wasOpened = true
        player.forgetHalt()
    }

    /// What is on screen in Stories. `isUp`: they have come to rest; `song` nil: the photo has none.
    func inStories(isUp: Bool, photo: String?, song: PostSong?, after wait: Duration = .milliseconds(400),
                   isAtRest: () -> Bool = { true }) async {
        if isUp { opened() }
        guard isUp, let photo, let song else { return end() }
        await begin(Clip(song), .stories, on: photo, after: wait, isAtRest: isAtRest)
    }

    /// Starts what starts by itself, and stops it when something comes along that it makes room for. Until the task
    /// it's called in is cancelled.
    /// - Parameter visit: only for this song.
    func keepUp(visit: Int? = nil) async {
        func isOver() -> Bool { Task.isCancelled || (visit != nil && visit != self.visit) }
        while !isOver() {
            await player.lookAround()
            guard !isOver() else { return }
            // One I tapped finds out for itself, and says so.
            if !(wasTapped && player.isStarting(playing)) { change { $0.changed(player.surroundings) } }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func tap() {
        guard let button = turn?.button else { return }
        let starts = button == .play || button == .soundOff
        if starts { player.forgetHalt() }
        wasTapped = starts
        goesOnAt = nil
        change { if let isOn = $0.tap() { sound.isOn = isOn } }
    }

    /// Another part of the same song: from its beginning, if it was playing. A finger can still be on the strip of the
    /// song before.
    func move(to clip: Clip) {
        guard turn != nil, self.clip?.songID == clip.songID else { return }
        self.clip = clip
        goesOnAt = nil
        silence()
        follow()
    }

    func hold(_ hold: Hold, _ isOn: Bool) {
        guard isOn != holds.contains(hold) else { return }
        if isOn {
            if hold != .sliding { goesOnAt = position ?? goesOnAt }
            holds.insert(hold)
            follow()
        } else {
            holds.remove(hold)
            Task {
                await player.lookAround()   // music can have been put on meanwhile
                change { $0.changed(player.surroundings) }
            }
        }
    }

    /// The app went to the background: nothing goes on by itself, also not on the next photo.
    func leftApp() {
        player.halt()
        change { $0.changed(player.surroundings) }
    }

    /// The photo is gone.
    func end() {
        visit += 1
        silence()
        clip = nil
        owner = nil
        turn = nil
        goesOnAt = nil
        holds.remove(.sliding)   // the strip goes with it, maybe with the finger still on it
    }

    private func change(_ edit: (inout ClipTurn) -> Void) {
        guard var next = turn else { return }
        edit(&next)
        if next != turn { turn = next }
        follow()
    }

    /// The sound does what the turn says.
    private func follow() {
        guard turn?.wantsSound == true, holds.isEmpty, let clip else { return silence() }
        guard playing == nil else { return }
        var id: UUID?
        id = player.play(clip, at: goesOnAt, byItself: !wasTapped) { [weak self] ending in self?.ended(id, ending) }
        playing = id
        goesOnAt = nil
    }

    private func silence() {
        guard let id = playing else { return }
        playing = nil
        player.stop(id)
    }

    private func ended(_ id: UUID?, _ ending: SongPlayer.Ending) {
        guard id == playing else { return }
        playing = nil
        change { $0.stop() }
        guard wasTapped else { return }
        switch ending {
        case .ownMusic: onProblem(.ownMusic)
        case .cannotPlay: onProblem(.cannotPlay)
        case .finished, .halted, .replaced: break
        }
    }
}

/// Whether songs sound in Stories: the speaker button, remembered on this phone.
@MainActor
final class SongSound {
    static let shared = SongSound()
    static let key = "songs.soundIsOn"

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isOn: Bool {
        get { defaults.object(forKey: Self.key) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.key) }
    }
}

extension View {
    /// The song pauses while something is over the app, and stops when the app is left.
    func stopsSong(_ control: ClipControl) -> some View { modifier(StopsWithTheApp(control: control)) }
}

private struct StopsWithTheApp: ViewModifier {
    var control: ClipControl
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            control.hold(.away, phase != .active)
            if phase == .background { control.leftApp() }
        }
    }
}
