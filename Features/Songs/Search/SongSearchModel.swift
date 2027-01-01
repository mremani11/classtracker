import Foundation
import Observation
import ClassDomain
import ClassSync

/// "Add a song": searches while I type, and what the list shows.
@MainActor
@Observable
final class SongSearchModel {
    enum State: Equatable {
        case empty
        /// Only the first time; after that the earlier results stay.
        case searching
        /// `areOld`: a new search is on its way.
        case results([Song], areOld: Bool)
        case nothing(String)
        case offline
        case unavailable
    }

    private(set) var state = State.empty
    var text = ""

    @ObservationIgnored private var asked = ""
    /// The search is under way, not waiting for a pause in typing.
    @ObservationIgnored private var isSent = false
    /// More songs may be found when the same is searched again.
    @ObservationIgnored private var isCutShort = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let search: @MainActor () -> any SongSearching
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private let patience: Duration
    /// Shows what was found first when the rest takes long.
    @ObservationIgnored private var early: Task<Void, Never>?
    /// That is on screen, so the rest only goes under it: nothing moves under a finger.
    @ObservationIgnored private var shown: [Song] = []
    /// Clips are switched on, so a song without a preview is no use.
    let needsPreview: Bool

    static let fewestLetters = 2
    /// Typing has paused when no letter came for this long.
    nonisolated static let typingPause = Duration.milliseconds(350)
    /// How long the first songs wait for the artist's, which belong above them.
    nonisolated static let earlyPause = Duration.seconds(1)

    init(needsPreview: Bool = SongPlayback.isOn, pause: Duration = SongSearchModel.typingPause,
         patience: Duration = SongSearchModel.earlyPause,
         search: @escaping @MainActor () -> any SongSearching = { SongSearch.current }) {
        self.needsPreview = needsPreview
        self.pause = pause
        self.patience = patience
        self.search = search
    }

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Something was typed: searches once typing pauses.
    func typed() {
        guard words != asked else { return }
        ask(after: pause)
    }

    /// The Search key: at once. For the same words only when the last search failed or was cut short.
    func searchNow() {
        if words == asked {
            if isSent { return }
            switch state {
            case .results(_, areOld: false), .nothing: if !isCutShort { return }
            default: break
            }
        }
        ask(after: nil)
    }

    func tryAgain() { ask(after: nil) }

    private func ask(after pause: Duration?) {
        work?.cancel()
        early?.cancel()
        shown = []
        isSent = false
        isCutShort = false
        let words = self.words, isSame = words == asked
        asked = words
        guard words.count >= Self.fewestLetters else {
            state = .empty
            return
        }
        if case .results(let songs, let areOld) = state {
            // The same words again: the list stays as it is, more only goes under it.
            if isSame, !areOld { shown = songs } else { state = .results(songs, areOld: true) }
        } else {
            state = .searching
        }
        work = Task {
            if let pause { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            isSent = true
            let next = await answer(to: words)
            // Typing went on: another search has taken over.
            guard !Task.isCancelled else { return }
            isSent = false
            early?.cancel()
            guard let next else { return }
            isCutShort = next.isCutShort
            state = next.state
        }
    }

    private func usable(_ songs: [Song]) -> [Song] { songs.filter { !needsPreview || $0.previewLink != nil } }

    /// The first songs are there; better ones may follow.
    private func hold(_ songs: [Song]) {
        let songs = usable(songs)
        guard !Task.isCancelled, shown.isEmpty, !songs.isEmpty else { return }
        early = Task {
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled else { return }
            shown = songs
            state = .results(songs, areOld: false)
        }
    }

    private struct Ended {
        var state: State
        var isCutShort: Bool
    }

    /// Nil: typing went on.
    private func answer(to words: String) async -> Ended? {
        do {
            let all = try await search().search(words, early: { [weak self] in await self?.hold($0) })
            let found = usable(all.songs)
            let there = Set(shown.map(\.id)), songs = shown + found.filter { !there.contains($0.id) }
            if songs.isEmpty { return Ended(state: all.isCutShort ? .unavailable : .nothing(words), isCutShort: all.isCutShort) }
            return Ended(state: .results(songs, areOld: false), isCutShort: all.isCutShort)
        } catch is CancellationError {
            return nil
        } catch where !shown.isEmpty {
            return Ended(state: .results(shown, areOld: false), isCutShort: true)
        } catch SongSearchError.offline {
            return Ended(state: .offline, isCutShort: true)
        } catch {
            return Ended(state: .unavailable, isCutShort: true)
        }
    }
}

extension SongSearchModel.State {
    /// In place of a list. Nil: there is one, or it's still searching.
    func words(clipsAreOn: Bool) -> (title: String, sub: String?)? {
        let without = "You can post the photo without one."
        switch self {
        case .searching, .results: return nil
        case .empty: return (clipsAreOn ? "The part you choose plays on your photo." : "The song’s name shows on your photo.", nil)
        case .nothing(let text): return ("No songs found for “\(text)”.", "Check the spelling, or try the artist.")
        case .offline: return ("You’re offline, so songs can’t be searched.", without)
        case .unavailable: return ("Songs can’t be searched right now.", without)
        }
    }

    /// The same songs with more under them: nothing to stop or say again.
    func onlyAdds(to earlier: Self) -> Bool {
        guard case .results(let songs, areOld: false) = self, case .results(let before, areOld: false) = earlier else { return false }
        return songs.starts(with: before)
    }

    var canTryAgain: Bool { self == .offline || self == .unavailable }

    /// What VoiceOver says when a search has ended.
    var announcement: String? {
        switch self {
        case .empty, .searching, .results(_, areOld: true): return nil
        case .results(let songs, _): return songs.count == 1 ? "1 song found" : "\(songs.count) songs found"
        case .nothing, .offline, .unavailable:
            return words(clipsAreOn: true).map { [$0.title, $0.sub].compactMap { $0 }.joined(separator: " ") }
        }
    }
}

/// The song picked for a photo that isn't posted yet.
struct ChosenSong: Equatable {
    var song: Song
    var part = PartChoice()

    var post: PostSong { PostSong(song, start: TimeInterval(part.start), previewLength: part.length) }
}
