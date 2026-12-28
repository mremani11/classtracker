import SwiftUI

/// On the photo while posting: "Add a song", or the chosen one with a ✕ (docs/design/songs.md, section 1).
struct PostSongPill: View {
    var song: ChosenSong?
    /// The search, or the part of the chosen song.
    var open: () -> Void
    var remove: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                label
                    .padding(.vertical, textSize.isAccessibilitySize ? 6 : 0)
                    .frame(minHeight: 36)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(song.map { "Song: \($0.song.title)\($0.song.isExplicit ? ", explicit," : "") by \($0.song.artist)" } ?? "Add a song")
            .accessibilityHint(song == nil ? "" : "Changes the part or the song")
            .accessibilityIdentifier("song.add")
            if song != nil {
                SongSheetButton(icon: .close, label: "Remove song") {
                    Haptics.tap()
                    remove()
                }
                .accessibilityIdentifier("song.remove")
            }
        }
        .foregroundStyle(.white)
        .opacity(isEnabled ? 1 : 0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var label: some View {
        if let song = song?.song {
            HStack(spacing: 8) {
                SongCover(artwork: song.artwork, size: 24, radius: 7)
                if textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(song.title).font(.figtree(.footnote, .bold)).lineLimit(1)
                        Text(song.artist).font(.figtree(.footnote, .medium)).lineLimit(1)
                    }
                } else {
                    (Text(song.title).font(.figtree(.footnote, .bold)) + Text(" · \(song.artist)").font(.figtree(.footnote, .medium)))
                        .lineLimit(1)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 13)
        } else {
            HStack(spacing: 7) {
                Image(systemName: "music.note").font(.system(size: 15, weight: .semibold))
                Text("Add a song").font(.figtree(.footnote, .semibold))
            }
            .padding(.leading, 12)
            .padding(.trailing, 13)
        }
    }
}
