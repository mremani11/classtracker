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

    /// The Search key: at once. For the same words it searches again: looking for an artist's songs can have been
    /// cut short, and what was answered is kept, so it costs nothing otherwise.
    func searchNow() {
        if words == asked, isSent { return }
        ask(after: nil)
    }

    func tryAgain() { ask(after: nil) }

    private func ask(after pause: Duration?) {
        work?.cancel()
        early?.cancel()
        shown = []
        isSent = false
        let words = self.words
        asked = words
        guard words.count >= Self.fewestLetters else {
            state = .empty
            return
        }
        if case .results(let songs, _) = state { state = .results(songs, areOld: true) } else { state = .searching }
        work = Task {
            if let pause { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            isSent = true
            let next = await answer(to: words)
            // Typing went on: another search has taken over.
            guard !Task.isCancelled else { return }
            isSent = false
            early?.cancel()
            if let next { state = next }
        }
    }

    private func usable(_ songs: [Song]) -> [Song] { songs.filter { !needsPreview || $0.previewLink != nil } }

    /// The first songs are there; better ones may follow.
    private func hold(_ songs: [Song]) {
        let songs = usable(songs)
        guard !Task.isCancelled, !songs.isEmpty else { return }
        early = Task {
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled else { return }
            shown = songs
            state = .results(songs, areOld: false)
        }
    }

    /// Nil: typing went on.
    private func answer(to words: String) async -> State? {
        do {
            let found = usable(try await search().search(words, early: { [weak self] in await self?.hold($0) }))
            let there = Set(shown.map(\.id)), songs = shown + found.filter { !there.contains($0.id) }
            return songs.isEmpty ? .nothing(words) : .results(songs, areOld: false)
        } catch SongSearchError.offline {
            return .offline
        } catch is CancellationError {
            return nil
        } catch {
            return .unavailable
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
