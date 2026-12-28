import SwiftUI
import UIKit
import ClassSync

/// A song's cover. A note on plain ground until it's there, and when there is none.
struct SongCover: View {
    let artwork: URL?
    let size: CGFloat
    let radius: CGFloat

    @State private var loaded: (artwork: URL, image: UIImage)?

    private var image: UIImage? {
        guard let artwork else { return nil }
        return loaded?.artwork == artwork ? loaded?.image : SongCovers.kept(artwork)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.raised
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: artwork) {
            guard let artwork, image == nil, let new = await SongCovers.load(artwork) else { return }
            loaded = (artwork, new)
        }
    }
}

/// Covers seen since the app was opened; none is saved on the phone.
@MainActor
enum SongCovers {
    private static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    static func kept(_ artwork: URL) -> UIImage? { images.object(forKey: artwork as NSURL) }

    static func load(_ artwork: URL) async -> UIImage? {
        if let image = kept(artwork) { return image }
        guard let data = try? await SongSearch.current.coverData(for: artwork),
              let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        images.setObject(image, forKey: artwork as NSURL)
        return image
    }
}

/// The small "E" after an explicit song's title. The row it's in says "explicit".
struct ExplicitMark: View {
    @ScaledMetric(relativeTo: .callout) private var side: CGFloat = 16

    var body: some View {
        Text("E")
            .font(.system(size: side * 0.62, weight: .bold))
            .frame(width: side, height: side)
            .overlay(RoundedRectangle(cornerRadius: side / 4, style: .continuous).strokeBorder(lineWidth: 1.5))
            .opacity(0.85)
            .accessibilityHidden(true)
    }
}
