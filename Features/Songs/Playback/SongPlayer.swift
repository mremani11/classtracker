import Foundation
import Observation
import UIKit
import ClassDomain
import ClassSync

/// Plays song clips, one at a time in the whole app. A screen has a `ClipControl` for its song and never talks to
/// this itself.
@MainActor
@Observable
final class SongPlayer {
    static let shared = SongPlayer(audio: SystemClipAudio())

    enum Ending: Equatable {
        case finished
        case cannotPlay
        /// My own music was on, so it never started.
        case ownMusic
        /// Headphones out, a call, or I put on my own music.
        case halted
        /// Another clip started.
        case replaced
    }

    /// As it was the last time anyone looked (`lookAround`).
    private(set) var surroundings = ClipSurroundings()

    private struct Playing {
        let id = UUID()
        let onEnd: (Ending) -> Void
        var work: [Task<Void, Never>] = []
        var isHeard = false
    }

    @ObservationIgnored private var playing: Playing?
    /// The last preview opened, so that moving the part doesn't load it again.
    @ObservationIgnored private var kept: (preview: URL, file: ClipFile)?
    /// On its way. Playing and measuring the same preview load it once.
    @ObservationIgnored private var opening: (preview: URL, task: Task<ClipFile, Error>)?
    /// Links in old posts stop working. Each song is looked up again once while the app runs.
    @ObservationIgnored private var newLinks: [Int: URL] = [:]
    @ObservationIgnored private var lookedUp: Set<Int> = []
    /// The last time anyone looked. Nil: not since `forgetHalt`.
    @ObservationIgnored private var hadHeadphones: Bool?

    @ObservationIgnored private let audio: any ClipAudio
    @ObservationIgnored private let search: @MainActor () -> any SongSearching
    @ObservationIgnored private let classIsOn: @MainActor () -> Bool
    @ObservationIgnored private let isVoiceOverOn: @MainActor () -> Bool
    @ObservationIgnored private let patience: Duration

    /// - Parameter patience: how long a clip may take until it's heard.
    init(audio: any ClipAudio, search: @escaping @MainActor () -> any SongSearching = { SongSearch.current },
         classIsOn: @escaping @MainActor () -> Bool = SongPlayer.isInClass,
         isVoiceOverOn: @escaping @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning },
         patience: Duration = .seconds(15)) {
        self.audio = audio
        self.search = search
        self.classIsOn = classIsOn
        self.isVoiceOverOn = isVoiceOverOn
        self.patience = patience
        audio.onEvent = { [weak self] in self?.heard($0) }
    }

    static func isInClass() -> Bool {
        let store = TimetableStore.shared
        let isUnread = TrackingEngine.shared.isSavedDataUnread || store.container == nil || store.cannotReadDayTimes
        return mayBeInClass(schedule: isUnread ? nil : savedSchedule(in: AppGroup.defaults), now: .now, calendar: .current)
    }

    /// Missing is a phone without classes; there but unreadable (nil) isn't.
    static func savedSchedule(in saved: UserDefaults) -> Schedule? {
        saved.object(forKey: "schedule.v1") == nil ? Schedule() : SavedJSON.read(Schedule.self, key: "schedule.v1", from: saved)
    }

    /// The camera's window: 5 minutes before one of my classes to 5 minutes after it. `schedule` nil: it can't be read,
    /// so a class may be on.
    static func mayBeInClass(schedule: Schedule?, now: Date, calendar: Calendar) -> Bool {
        guard let schedule else { return true }
        return !CheckInGate.currentOccurrences(schedule: schedule, now: now, calendar: calendar).isEmpty
    }

    // MARK: Around it

    func lookAround() async {
        note(await audio.look())
        var now = surroundings
        now.classIsOn = classIsOn()
        now.voiceOver = isVoiceOverOn()
        if now != surroundings { surroundings = now }
    }

    private func note(_ sound: AudioLook) {
        var now = surroundings
        now.ownMusic = sound.hasOtherAudio
        now.otherSound = sound.hasMixedAudio == true
        // While only another app was playing, nobody tells this one that the headphones went.
        if hadHeadphones == true, !sound.hasHeadphones { now.isHalted = true }
        hadHeadphones = sound.hasHeadphones
        if now != surroundings { surroundings = now }
    }

    /// I tapped play, or opened Stories again: what was halted may start.
    func forgetHalt() {
        hadHeadphones = nil   // taken off long ago, maybe
        if surroundings.isHalted { surroundings.isHalted = false }
        // Are they in now? Then it's noticed when they go, also before anything has played.
        Task { note(await audio.look()) }
    }

    /// The app went to the background.
    func halt() { if !surroundings.isHalted { surroundings.isHalted = true } }

    private func heard(_ event: ClipEvent) {
        switch event {
        case .finished: end(.finished)
        case .failed: end(.cannotPlay)
        case .ownMusicStarted:
            surroundings.ownMusic = true
            end(.halted, atOnce: true)
        case .interrupted, .headphonesGone:
            surroundings.isHalted = true
            if event == .headphonesGone { hadHeadphones = nil }
            end(.halted, atOnce: true)
        }
    }

    // MARK: Playing

    /// Stops whatever plays and starts this. `onEnd` is called once, unless `stop` ends it.
    /// - Parameter byItself: nobody tapped, so it makes room for any other app's sound.
    func play(_ clip: Clip, at position: TimeInterval? = nil, byItself: Bool = false, onEnd: @escaping (Ending) -> Void) -> UUID {
        end(.replaced)
        let new = Playing(onEnd: onEnd), id = new.id
        playing = new
        playing?.work = [
            Task { await run(clip, at: position, byItself: byItself, id: id) },
            Task {
                try? await Task.sleep(for: patience)
                if !Task.isCancelled, playing?.id == id, playing?.isHeard == false { end(.cannotPlay) }
            },
        ]
        return id
    }

    func stop(_ id: UUID) {
        guard playing?.id == id else { return }
        finish()
    }

    /// Still loading, or asking whether anything else plays.
    func isStarting(_ id: UUID?) -> Bool { id != nil && playing?.id == id && playing?.isHeard == false }

    /// Seconds into the preview; nil: it isn't heard (yet).
    func position(of id: UUID?) -> TimeInterval? { id != nil && playing?.id == id ? audio.position : nil }

    /// How long the preview is; nil: it can't be opened now.
    func length(of clip: Clip) async -> TimeInterval? { try? await file(for: clip).length }

    /// The same, when it's open already.
    func knownLength(of clip: Clip) -> TimeInterval? { kept.flatMap { $0.preview == clip.preview ? $0.file.length : nil } }

    private func run(_ clip: Clip, at position: TimeInterval?, byItself: Bool, id: UUID) async {
        guard await isQuiet(id, byItself: byItself) else { return }
        do {
            let file = try await file(for: clip)
            // It can have taken a while.
            guard await isQuiet(id, byItself: byItself) else { return }
            // Asked once more just before it's heard. By then its own clip is there, so sound that mixes can't be told.
            let isHeard = await audio.play(file, clip.range(previewLength: file.length), at: position, repeats: !clip.isWhole,
                                           isAllowed: { await self.isQuiet(id, byItself: false) })
            guard playing?.id == id else { return }
            playing?.isHeard = isHeard
            if !isHeard { end(.cannotPlay) }
        } catch {
            if playing?.id == id { end(.cannotPlay) }
        }
    }

    /// Still wanted, nothing of mine plays, and the headphones are where they were.
    private func isQuiet(_ id: UUID, byItself: Bool) async -> Bool {
        var sound = await audio.look()
        note(sound)
        // The clip before it fades out first. If that never ends, it stays silent.
        for _ in 0..<20 {
            guard byItself, sound.hasMixedAudio == nil, playing?.id == id else { break }
            try? await Task.sleep(for: .milliseconds(50))
            sound = await audio.look()
            note(sound)
        }
        guard playing?.id == id else { return false }
        if sound.hasOtherAudio || (byItself && sound.hasMixedAudio != false) {
            end(.ownMusic)
            return false
        }
        if surroundings.isHalted {
            end(.halted)
            return false
        }
        return true
    }

    private func end(_ ending: Ending, atOnce: Bool = false) {
        guard let onEnd = playing?.onEnd else { return }
        if ending == .cannotPlay {
            kept = nil
            opening?.task.cancel()
            opening = nil
        }
        finish(atOnce: atOnce)
        onEnd(ending)
    }

    private func finish(atOnce: Bool = false) {
        playing?.work.forEach { $0.cancel() }
        playing = nil
        audio.stop(atOnce: atOnce)
    }

    // MARK: The preview

    private func file(for clip: Clip) async throws -> ClipFile {
        guard let preview = clip.preview else { throw SongSearchError.unavailable }
        if let kept, kept.preview == preview { return kept.file }
        let task: Task<ClipFile, Error>
        if let opening, opening.preview == preview {
            task = opening.task
        } else {
            opening?.task.cancel()
            task = Task { try await open(preview, songID: clip.songID) }
            opening = (preview, task)
        }
        defer { if opening?.preview == preview { opening = nil } }
        let file = try await task.value
        kept = (preview, file)
        return file
    }

    private func open(_ preview: URL, songID: Int) async throws -> ClipFile {
        let search = self.search()
        do {
            return try await audio.load(try await search.audioURL(for: newLinks[songID] ?? preview))
        } catch {
            try Task.checkCancellation()
            guard !lookedUp.contains(songID) else { throw error }
            let song = try await search.song(id: songID)   // offline it throws, and may try again later
            lookedUp.insert(songID)
            guard let fresh = song?.previewToPlay else { throw error }
            newLinks[songID] = fresh
            return try await audio.load(try await search.audioURL(for: fresh))
        }
    }
}
