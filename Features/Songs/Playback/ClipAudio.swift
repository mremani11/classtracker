import AVFoundation

/// A preview that's ready to play. It is streamed: nothing of it is ever written to the phone.
struct ClipFile: @unchecked Sendable {
    var length: TimeInterval
    var asset: AVURLAsset?
    var track: AVAssetTrack?
}

/// What the phone's sound is doing.
struct AudioLook: Equatable {
    /// Another app plays music or a podcast.
    var hasOtherAudio = false
    /// Any other app makes sound, also one that lets others sound with it. Nil: can't be told now, because a clip of
    /// this app is still there.
    var hasMixedAudio: Bool? = false
    var hasHeadphones = false
}

enum ClipEvent: Equatable {
    /// To its end; never for a part, which repeats.
    case finished
    case failed
    case ownMusicStarted
    /// A call, an alarm, Siri.
    case interrupted
    case headphonesGone
}

/// The phone's sound. A protocol, so that `SongPlayer` is tested without any.
@MainActor
protocol ClipAudio: AnyObject {
    var onEvent: ((ClipEvent) -> Void)? { get set }
    /// Where it is in the preview; nil: nothing plays.
    var position: TimeInterval? { get }

    func look() async -> AudioLook
    /// Reads what is needed to start, away from the main thread.
    func load(_ url: URL) async throws -> ClipFile
    /// True once it's heard; false: it can't be, or something else took its place.
    /// - Parameter isAllowed: asked at the last moment, when it plays but still without a sound.
    func play(_ file: ClipFile, _ range: ClosedRange<TimeInterval>, at position: TimeInterval?, repeats: Bool,
              isAllowed: @MainActor () async -> Bool) async -> Bool
    /// `atOnce`: without fading out.
    func stop(atOnce: Bool)
}

/// `ClipAudio` with `AVPlayer`.
///
/// The session is `.ambient`: silent with the silent switch, mixed with other apps' sound (so mine is never paused or
/// made softer), and off in the background. Talking to it can take a while, so that never happens on the main thread.
@MainActor
final class SystemClipAudio: ClipAudio {
    var onEvent: ((ClipEvent) -> Void)?

    private static let queue = DispatchQueue(label: "songs.session", qos: .userInitiated)
    private static let fade: TimeInterval = 0.2

    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var fading: Task<Void, Never>?
    private var itemObservers: [NSObjectProtocol] = []

    init() { listen() }

    var position: TimeInterval? {
        guard item != nil, let player, player.timeControlStatus == .playing else { return nil }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : nil
    }

    // MARK: The session

    func look() async -> AudioLook {
        // Only while no clip of this app is there, also not one fading out: it must never pass for another app's sound.
        let wasIdle = isIdle
        var look = await Self.readSession()
        if !wasIdle || !isIdle { look.hasMixedAudio = nil }
        return look
    }

    private var isIdle: Bool { item == nil && player?.currentItem == nil }

    private static func readSession() async -> AudioLook {
        await withCheckedContinuation { done in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                let headphones: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio]
                // Apple advises the hint; `isOtherAudioPlaying` counts any other sound.
                done.resume(returning: AudioLook(
                    hasOtherAudio: session.secondaryAudioShouldBeSilencedHint, hasMixedAudio: session.isOtherAudioPlaying,
                    hasHeadphones: session.currentRoute.outputs.contains { headphones.contains($0.portType) }))
            }
        }
    }

    private static func openSession() async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                do {
                    // Before it becomes active: the category iOS starts with would stop my music.
                    if session.category != .ambient { try session.setCategory(.ambient, mode: .default) }
                    try session.setActive(true)
                    done.resume(returning: true)
                } catch {
                    done.resume(returning: false)
                }
            }
        }
    }

    private func listen() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ event: @escaping @Sendable (Notification) -> ClipEvent?) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let happened = event(note) else { return }
                MainActor.assumeIsolated { self?.onEvent?(happened) }
            }
        }
        on(AVAudioSession.interruptionNotification) { note in
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            else { return nil }
            // 1: told on coming back that the app had been asleep. No call, nothing to make room for.
            return note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt == 1 ? nil : .interrupted
        }
        on(AVAudioSession.routeChangeNotification) { note in
            note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                ? .headphonesGone : nil
        }
        on(AVAudioSession.silenceSecondaryAudioHintNotification) { note in
            note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt
                == AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue ? .ownMusicStarted : nil
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stop(atOnce: true)
                self.player = nil   // the old one never plays again
                self.onEvent?(.failed)
            }
        }
    }

    // MARK: Playing

    func load(_ url: URL) async throws -> ClipFile {
        let asset = AVURLAsset(url: url)
        let (duration, isPlayable) = try await asset.load(.duration, .isPlayable)
        guard isPlayable else { throw CocoaError(.fileReadCorruptFile) }
        let track = try await asset.loadTracks(withMediaType: .audio).first
        return ClipFile(length: duration.isNumeric ? duration.seconds : SongPart.fullPreview, asset: asset, track: track)
    }

    func play(_ file: ClipFile, _ range: ClosedRange<TimeInterval>, at position: TimeInterval?, repeats: Bool,
              isAllowed: @MainActor () async -> Bool) async -> Bool {
        guard let asset = file.asset, await Self.openSession(), !Task.isCancelled else { return false }
        clear()
        let item = AVPlayerItem(asset: asset)
        item.forwardPlaybackEndTime = Self.time(range.upperBound)
        item.audioMix = file.track.map { Self.softEnds($0, range) }
        let player = self.player ?? AVPlayer()
        player.allowsExternalPlayback = false
        player.volume = 0
        self.player = player
        self.item = item
        watch(item, range: range, repeats: repeats)
        player.replaceCurrentItem(with: item)
        // Seeking before it's ready is an error.
        guard await wait(for: item, until: { item.status == .readyToPlay }) else { return false }
        let from = position.flatMap { range.contains($0) ? $0 : nil } ?? range.lowerBound
        if from > 0 { _ = await player.seek(to: Self.time(from), toleranceBefore: .zero, toleranceAfter: .zero) }
        guard self.item === item, !Task.isCancelled else { return false }
        player.play()
        guard await wait(for: item, until: { player.timeControlStatus == .playing }) else { return false }
        guard await isAllowed(), self.item === item, !Task.isCancelled else { return false }
        fading = Task { await Self.turn(player, to: 1) }
        return true
    }

    func stop(atOnce: Bool) {
        guard item != nil, let player else { return }
        forget()
        guard !atOnce else { return clear() }
        fading = Task {
            await Self.turn(player, to: 0)
            guard !Task.isCancelled else { return }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    /// Silent, now.
    private func clear() {
        forget()
        guard let player, player.currentItem != nil else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func forget() {
        fading?.cancel()
        fading = nil
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemObservers = []
        item = nil
    }

    /// `SongPlayer` decides when it has taken too long, and stops it.
    private func wait(for item: AVPlayerItem, until isDone: () -> Bool) async -> Bool {
        while !Task.isCancelled, self.item === item, item.status != .failed {
            if isDone() { return true }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return false
    }

    private func watch(_ item: AVPlayerItem, range: ClosedRange<TimeInterval>, repeats: Bool) {
        let center = NotificationCenter.default
        itemObservers = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reachedEnd(of: item, range: range, repeats: repeats) }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.item === item { self?.onEvent?(.failed) } }
            },
        ]
    }

    private func reachedEnd(of item: AVPlayerItem, range: ClosedRange<TimeInterval>, repeats: Bool) {
        guard self.item === item, let player else { return }
        guard repeats else {
            onEvent?(.finished)
            return
        }
        Task {
            _ = await player.seek(to: Self.time(range.lowerBound), toleranceBefore: .zero, toleranceAfter: .zero)
            if self.item === item { player.play() }
        }
    }

    private static func time(_ seconds: TimeInterval) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    /// Each time round it comes up from silence and goes back to it, or the repeat would click.
    private static func softEnds(_ track: AVAssetTrack, _ range: ClosedRange<TimeInterval>) -> AVAudioMix {
        let fade = min(Self.fade, (range.upperBound - range.lowerBound) / 2)
        let level = AVMutableAudioMixInputParameters(track: track)
        level.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1,
                            timeRange: CMTimeRange(start: time(range.lowerBound), end: time(range.lowerBound + fade)))
        level.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0,
                            timeRange: CMTimeRange(start: time(range.upperBound - fade), end: time(range.upperBound)))
        let mix = AVMutableAudioMix()
        mix.inputParameters = [level]
        return mix
    }

    private static func turn(_ player: AVPlayer, to end: Float) async {
        let start = player.volume, steps = 8
        for step in 1...steps {
            guard !Task.isCancelled else { return }
            player.volume = start + (end - start) * Float(step) / Float(steps)
            try? await Task.sleep(for: .seconds(fade / Double(steps)))
        }
    }
}
