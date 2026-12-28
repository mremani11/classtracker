import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// The song on a posted photo (docs/design/songs.md, section 4): its name, which opens Apple Music, and the sound
/// button. White on the photo's dark film, in Stories and on Home.
struct SongRow: View {
    let song: PostSong
    /// Nil: only the name.
    var button: ClipTurn.Button?
    var tapSound: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        HStack(alignment: isLarge ? .top : .center, spacing: 4) {
            Button { PhotoTap.act { Self.open(song) } } label: {
                if isLarge { largePill } else { pill }
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Song: \(song.spoken)")
            .accessibilityHint("Opens Apple Music")
            .accessibilityAddTraits(.isLink)
            .accessibilityRemoveTraits(.isButton)
            .accessibilityIdentifier("song.link")
            if let button {
                Button { PhotoTap.act(tapSound) } label: {
                    Image(systemName: button.symbol)
                        .font(.system(size: button.isSpeaker ? 19 : 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(button.label)
                .accessibilityValue(button.value)
                .accessibilityIdentifier("song.sound")
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    static func open(_ song: PostSong) {
        if let page = page(of: song, search: SongSearch.current) { UIApplication.shared.open(page) }
    }

    /// Nil: a made-up song, whose page leads nowhere.
    static func page(of song: PostSong, search: any SongSearching) -> URL? { search is FakeSongSearch ? nil : song.link }

    private var link: some View {
        HStack(spacing: 3) {
            Text("Apple Music")
            Image(systemName: "arrow.up.right").imageScale(.small)
        }
        .font(.figtree(.footnote, .bold))
        .lineLimit(1)
        .fixedSize()
    }

    private var pill: some View {
        HStack(spacing: 9) {
            SongCover(artwork: song.artwork, size: 32, radius: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(song.title).font(.figtree(.footnote, .bold))
                Text(song.artist).font(.figtree(.caption, .medium)).foregroundStyle(PhotoText.soft)
            }
            .lineLimit(1)
            link
                .padding(.leading, 9)
                .overlay(alignment: .leading) { Color.white.opacity(0.35).frame(width: 1) }
                .layoutPriority(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 13)
        .frame(minHeight: 44)
        .background(.white.opacity(0.18), in: Capsule())
        .contentShape(Capsule())
    }

    /// Accessibility text sizes: under each other.
    private var largePill: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return HStack(alignment: .top, spacing: 12) {
            SongCover(artwork: song.artwork, size: 44, radius: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(song.title).font(.figtree(.footnote, .bold)).lineLimit(2)
                Text(song.artist).font(.figtree(.caption, .medium)).foregroundStyle(PhotoText.soft).lineLimit(1)
                link.padding(.top, 4)
            }
            .multilineTextAlignment(.leading)
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .padding(.vertical, 10)
        .background(.white.opacity(0.18), in: shape)
        .contentShape(shape)
    }
}

extension PostSong {
    /// "Paper Lanterns, explicit, by The Night Porters"
    var spoken: String { "\(title)\(isExplicit ? ", explicit," : "") by \(artist)" }
}

extension ClipTurn.Button {
    var isSpeaker: Bool { self == .soundOn || self == .soundOff }

    var symbol: String {
        switch self {
        case .soundOn: return "speaker.wave.2.fill"
        case .soundOff: return "speaker.slash.fill"
        case .play: return "play.fill"
        case .pause: return "pause.fill"
        }
    }

    var label: String {
        switch self {
        case .soundOn, .soundOff: return "Song sound"
        case .play: return "Play song"
        case .pause: return "Stop song"
        }
    }

    var value: String {
        switch self {
        case .soundOn: return "on"
        case .soundOff: return "off"
        case .play, .pause: return ""
        }
    }
}

/// A tap on a button that lies on a photo. A swipe that starts on it changes the page, and must not count as one.
@MainActor
enum PhotoTap {
    static func act(_ action: @escaping () -> Void) {
        let swiping = Swiping.shared, lastDrag = swiping.dragEndedAt
        guard Date.now.timeIntervalSince(lastDrag) > 0.15, !swiping.isMovingTabs, !swiping.areStoriesOver else { return }
        Task {
            // The button can hear of the finger before the swipe does.
            try? await Task.sleep(for: .milliseconds(100))
            guard swiping.dragEndedAt == lastDrag, !swiping.isMovingTabs, !swiping.areStoriesOver else { return }
            action()
        }
    }
}
