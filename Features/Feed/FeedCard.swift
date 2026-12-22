import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// One feed item: who and when, the content for its kind, the reaction bar and a comment preview.
struct FeedCard: View {
    var entry: FeedEntry
    var now: Date
    /// Opens the comment thread (true = focus the composer).
    var openComments: (Bool) -> Void

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch entry.item.kind {
            case .photo(let photoID, let sessionID, let caption):
                photo(photoID: photoID, sessionID: sessionID)
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.figtree(.body, .medium))
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .accessibilityLabel("Caption: \(caption)")
                        .accessibilityIdentifier("feed.caption")
                }
            default:
                header.padding([.horizontal, .top], 14)
                content.padding(14)
            }
            VStack(alignment: .leading, spacing: 10) {
                ReactionBar(entry: entry)
                CommentPreview(entry: entry, open: openComments)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
            .padding(.top, isPhoto ? 12 : 0)
        }
        .cardBackground()
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var isPhoto: Bool {
        if case .photo = entry.item.kind { return true }
        return false
    }

    private var name: String {
        let n = social.name(entry.item.memberID)
        return entry.item.memberID == social.me?.id ? "\(n) (you)" : n
    }

    private var header: some View {
        NavigationLink(value: SocialRoute.profile(entry.item.memberID)) {
            HStack(spacing: 10) {
                MemberAvatar(memberID: entry.item.memberID, name: social.name(entry.item.memberID))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.figtree(.subheadline, .semibold)).foregroundStyle(Theme.ink)
                    Text(relativeTime(entry.item.createdAt, now: now)).font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                }
                Spacer()
                KindTag(kind: entry.item.kind)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Photo (big, BeReal-ish)

    private func photo(photoID: String, sessionID: String?) -> some View {
        let caption = social.photoCaption(memberID: entry.item.memberID, photoID: photoID, sessionID: sessionID)
        let sealed = social.snapshot?.hasVerifiedSeal(entry.item) ?? false
        return Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay { SharedPhotoView(photoID: photoID, label: caption) }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if sealed { VerifiedSeal().padding(12) }
            }
            .overlay(alignment: .top) {
                NavigationLink(value: SocialRoute.profile(entry.item.memberID)) {
                    HStack(spacing: 10) {
                        MemberAvatar(memberID: entry.item.memberID, name: social.name(entry.item.memberID), size: 34)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).font(.figtree(.subheadline, .bold))
                            Text("\(caption) · \(entry.item.createdAt.formatted(date: .omitted, time: .shortened))")
                                .font(.figtree(.caption, .medium))
                                .opacity(0.9)
                        }
                        Spacer()
                        Text(relativeTime(entry.item.createdAt, now: now)).font(.figtree(.caption, .semibold)).opacity(0.9)
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
                }
                .buttonStyle(.plain)
            }
    }

    // MARK: Other kinds

    @ViewBuilder
    private var content: some View {
        switch entry.item.kind {
        case .cancellation(let id):
            if let c = social.snapshot?.cancellation(id) {
                CancellationCardContent(cancellation: c, now: now)
            } else {
                Text("That cancellation is gone.").foregroundStyle(Theme.inkMute)
            }
        case .agreementChanged(let id):
            if let p = social.snapshot?.proposal(id), let text = Self.agreementText(p) {
                VStack(alignment: .leading, spacing: 10) {
                    EventBlock(symbol: "📜", tint: Theme.raised, title: "New bet, everyone signed",
                               subtitle: effective(p))
                    QuoteBlock(text: text, tint: Theme.accentLine)
                }
            }
        case .seasonChanged(let id):
            if let p = social.snapshot?.proposal(id), let season = Self.season(p) {
                EventBlock(symbol: "🗓️", tint: Theme.raised,
                           title: season.map { "New season: \($0.name)" } ?? "Season dropped",
                           subtitle: AgreementCopy.seasonText(season) + " · " + effective(p))
            }
        case .photo, .unknown:
            EmptyView()
        }
    }

    private static func agreementText(_ p: SettingProposal) -> String? {
        if case .agreement(let text) = p.change { return text }
        return nil
    }

    /// `.some(nil)` = the change drops the season; nil = not a season change.
    private static func season(_ p: SettingProposal) -> Season?? {
        if case .season(let season) = p.change { return .some(season) }
        return nil
    }

    private func effective(_ p: SettingProposal) -> String {
        guard let from = p.effectiveFrom else { return "Takes effect next Monday" }
        return from <= now ? "In force since \(AgreementCopy.day(from))" : "Takes effect \(AgreementCopy.day(from))"
    }
}

/// Emoji tile, bold title, cheeky subtitle. `tint` fills the emoji tile.
struct EventBlock: View {
    var symbol: String
    var tint: Color
    var title: String
    var subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(symbol)
                .font(.system(size: 30))
                .frame(width: 56, height: 56)
                .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.figtree(.headline)).fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Quoted text on `raised` with a thin bar in `tint` down its left side.
struct QuoteBlock: View {
    var text: String
    var tint: Color

    var body: some View {
        Text(text)
            .font(.figtree(.callout))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4).padding(.vertical, 8)
            }
    }
}

private struct KindTag: View {
    var kind: FeedItem.Kind

    var body: some View {
        if let label {
            Text(label.text)
                .font(.figtree(.caption2, .bold))
                .textCase(.uppercase)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Theme.raised, in: Capsule())
                .foregroundStyle(Theme.inkSoft)
        }
    }

    private var label: (text: String, color: Color)? {
        switch kind {
        case .cancellation: return ("cancelled?", Theme.inkSoft)
        case .agreementChanged: return ("agreement", Theme.inkSoft)
        case .seasonChanged: return ("season", Theme.inkSoft)
        case .photo, .unknown: return nil
        }
    }
}

// MARK: - Reactions

/// Emoji reactions: chips with counts (mine highlighted), tap toggles; the smiley opens the quick row.
struct ReactionBar: View {
    var entry: FeedEntry

    @State private var showPalette = false
    @State private var error: String?

    var body: some View {
        let social = SocialModel.shared
        let chips = ReactionBarModel.chips(entry.reactions, me: social.me?.id)
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips) { chip in
                        Button { toggle(chip.emoji) } label: {
                            HStack(spacing: 4) {
                                Text(chip.emoji).font(.figtree(.body))
                                Text("\(chip.count)").font(.figtree(.subheadline, .semibold)).monospacedDigit()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.raised, in: Capsule())
                            .overlay(Capsule().strokeBorder(chip.isMine ? Theme.accentLine : Color.clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let count = entry.reactions.first(where: { $0.emoji == chip.emoji }) {
                                Text("\(chip.emoji) \(ReactionBarModel.who(count, names: social.names))")
                            }
                        }
                        .accessibilityLabel("\(chip.emoji), \(chip.count)\(chip.isMine ? ", including you" : "")")
                        .accessibilityIdentifier("feed.reactionChip")
                    }
                    Button {
                        withAnimation(.snappy) { showPalette.toggle() }
                    } label: {
                        Image(systemName: showPalette ? "xmark" : "face.smiling")
                            .font(.figtree(.body, .semibold))
                            .frame(width: 36, height: 32)
                            .background(Theme.raised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.inkMute)
                    .accessibilityLabel(showPalette ? "Close reactions" : "Add a reaction")
                    .accessibilityIdentifier("feed.addReaction")
                }
            }
            if showPalette {
                HStack(spacing: 0) {
                    ForEach(ReactionBarModel.quick, id: \.self) { emoji in
                        Button {
                            toggle(emoji)
                            withAnimation(.snappy) { showPalette = false }
                        } label: {
                            Text(emoji).font(.figtree(.title2)).frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("feed.react.\(emoji)")
                    }
                }
                .padding(.vertical, 2)
                .background(Theme.raised, in: Capsule())
                .transition(.scale(scale: 0.9, anchor: .leading).combined(with: .opacity))
            }
            InlineError(message: error)
        }
    }

    private func toggle(_ emoji: String) {
        Haptics.tap()
        Task {
            let message = await SocialModel.shared.toggleReaction(emoji, on: entry)
            withAnimation { error = message }
            if message != nil { Haptics.warning() }
        }
    }
}

// MARK: - Comment preview

private struct CommentPreview: View {
    var entry: FeedEntry
    var open: (Bool) -> Void

    var body: some View {
        let social = SocialModel.shared
        let composer = CommentComposer.state(itemID: entry.id, me: social.me?.id, comments: social.snapshot?.comments ?? [])
        VStack(alignment: .leading, spacing: 4) {
            ForEach(entry.threads.suffix(2)) { thread in
                (Text(social.name(thread.comment.authorID)).font(.figtree(.subheadline, .semibold)) + Text(" ") + Text(thread.comment.text))
                    .font(.figtree(.subheadline))
                    .lineLimit(2)
                    .accessibilityIdentifier("feed.commentPreview")
                if let reply = thread.reply {
                    (Text("↳ ") + Text(social.name(reply.authorID)).font(.figtree(.subheadline, .semibold)) + Text(" ") + Text(reply.text))
                        .font(.figtree(.subheadline))
                        .foregroundStyle(Theme.inkMute)
                        .lineLimit(2)
                        .padding(.leading, 16)
                }
            }
            Button { open(composer == .write) } label: {
                Text(FeedCopy.commentPill(count: entry.comments.count, composer: composer))
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("feed.comments")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Photos

/// A shared photo, filled into its frame. Seeded fake photos (and photos the service can't
/// download) get generated placeholder art with the class name.
struct SharedPhotoView: View {
    let photoID: String
    var label: String

    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PhotoPlaceholderArt(key: photoID, label: label, loading: !loaded)
            }
        }
        .task(id: photoID) {
            image = SocialModel.shared.cachedImage(photoID)
            if image == nil { image = await SocialModel.shared.image(photoID) }
            loaded = true
        }
    }
}

struct PhotoPlaceholderArt: View {
    var key: String
    var label: String
    var loading = false

    private static let symbols = ["studentdesk", "books.vertical.fill", "pencil.and.ruler.fill",
                                  "graduationcap.fill", "laptopcomputer", "cup.and.saucer.fill"]

    var body: some View {
        let a = CirclePalette.color(for: key)
        let b = CirclePalette.color(for: key + "·")
        LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                VStack(spacing: 10) {
                    if loading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: StableHash.pick(Self.symbols, for: key))
                            .font(.system(size: 64, weight: .bold))
                        Text(label).font(.figtree(.headline))
                    }
                }
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.2), radius: 4)
            }
    }
}
