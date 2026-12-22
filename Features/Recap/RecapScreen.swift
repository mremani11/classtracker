import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// A weekly, monthly or season recap, full screen, as swipeable cards:
///
/// - week: crown (confetti, stake) → top posts → highlights → the board;
/// - month and season: crown → weekly crowns → highlights → the board.
///
/// Engagement ranking (top posts) exists only here, never in the feed. Under Reduce Motion the
/// confetti is replaced by a fade. A share button renders the crown card as an image.
struct RecapScreen: View {
    let recap: Recap
    var onClose: () -> Void
    /// "See the board": close and show the weekly board on Home.
    var onSeeBoard: () -> Void

    @State private var page = 0
    @State private var shareImage: Image?

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        let names = social.names
        ZStack {
            RecapBackground()
            TabView(selection: $page) {
                CrownCard(recap: recap, names: names).tag(0)
                if recap.period == .week {
                    TopPostsCard(recap: recap, names: names).tag(1)
                } else {
                    WeeksWonCard(recap: recap, names: names).tag(1)
                }
                HighlightsCard(recap: recap, names: names).tag(2)
                BoardCard(recap: recap, names: names, me: social.me?.id).tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            if page == 0 {
                ConfettiLayer().allowsHitTesting(false).ignoresSafeArea()
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.figtree(.headline))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.15), in: Circle())
            }
            .accessibilityLabel("Close recap")
            .accessibilityIdentifier("recap.close")
            .padding(.trailing, 16)
            .padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                if let shareImage {
                    ShareLink(item: shareImage,
                              preview: SharePreview(RecapCopy.title(recap), image: shareImage)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
                Button(action: onSeeBoard) {
                    Text("See the board")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .font(.figtree(.headline))
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task { shareImage = renderShareImage(names: names) }
    }

    @MainActor
    private func renderShareImage(names: [String: String]) -> Image? {
        let card = RecapShareCard(recap: recap, names: names, crewName: social.circleName)
            .frame(width: 360, height: 640)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        guard let image = renderer.uiImage else { return nil }
        return Image(uiImage: image)
    }
}

// MARK: - Cards

/// The recap is always dark: the dark `raised` fading to the dark `background`. Fixed hexes so
/// the shared image (rendered off screen) gets the same colours.
private enum RecapColors {
    static let top = Color(uiColor: UIColor(hex: ThemeToken.raised.hex.dark))
    static let bottom = Color(uiColor: UIColor(hex: ThemeToken.background.hex.dark))
}

private struct RecapBackground: View {
    var body: some View {
        LinearGradient(colors: [RecapColors.top, RecapColors.bottom], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

/// A card's frame: a kicker, a big title, then content.
private struct CardFrame<Content: View>: View {
    var kicker: String
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(kicker)
                    .font(.figtree(.caption, .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.7))
                Text(title)
                    .font(.bricolage(.largeTitle))
                    .tracking(AppFont.titleTracking(.largeTitle))
                    .fixedSize(horizontal: false, vertical: true)
                content
            }
            .padding(.horizontal, 24)
            .padding(.top, 64)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct CrownCard: View {
    let recap: Recap
    let names: [String: String]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        CardFrame(kicker: RecapCopy.title(recap), title: RecapCopy.crownLine(recap, names: names)) {
            VStack(spacing: 14) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(Theme.gold)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.4)
                    .rotationEffect(.degrees(shown || reduceMotion ? -8 : -40))
                HStack(spacing: -10) {
                    ForEach(recap.winners, id: \.self) { id in
                        MemberAvatar(memberID: id, name: names[id] ?? "?", size: 84)
                            .overlay(Circle().strokeBorder(Theme.gold, lineWidth: 3))
                    }
                }
                if let top = recap.leaderboard.first, !recap.winners.isEmpty {
                    Text(RecapCopy.percent(top.score.attendancePercent))
                        .font(.bricolage(size: 56, relativeTo: .largeTitle))
                        .tracking(AppFont.titleTracking(56))
                    Text("\(top.score.attendedCount) of \(top.score.countedCount) classes · \(String(format: "%.1f", top.score.hours)) h")
                        .font(.figtree(.subheadline))
                        .foregroundStyle(.white.opacity(0.7))
                }
                Text(RecapCopy.quip(recap))
                    .font(.bricolage(.title3)).tracking(AppFont.titleTracking(.title3))
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                if !recap.isFinal {
                    Text("Not over yet: this is the story so far.")
                        .font(.figtree(.footnote))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(maxWidth: .infinity)
            .opacity(shown ? 1 : 0)

            if let stake = recap.stake {
                StakeBand(stake: stake, names: names)
            }
        }
        .onAppear {
            if reduceMotion {
                withAnimation(.easeIn(duration: 0.6)) { shown = true }
            } else {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.55)) { shown = true }
            }
        }
    }
}

/// The stake, in a neutral band: "☕ Lowest % buys coffee · Sam is on the hook".
private struct StakeBand: View {
    let stake: Recap.Stake
    let names: [String: String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("The stake", systemImage: "signature")
                .font(.figtree(.caption, .bold))
                .textCase(.uppercase)
                .foregroundStyle(.white.opacity(0.7))
            Text(stake.text).font(.figtree(.callout, .medium)).lineLimit(4)
            if let hook = RecapCopy.hookLine(stake, names: names) {
                Text("☕ \(hook)").font(.figtree(.headline))
            }
            Text("In the bet: \(RecapCopy.names(stake.inTheBet, names))")
                .font(.figtree(.caption))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct TopPostsCard: View {
    let recap: Recap
    let names: [String: String]

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        CardFrame(kicker: "Top posts", title: "The Crew's favourites") {
            if recap.topPosts.isEmpty {
                Text("No photos got love this week. Snap one in class next week.")
                    .font(.figtree(.headline))
                    .foregroundStyle(.white.opacity(0.8))
            }
            ForEach(Array(recap.topPosts.enumerated()), id: \.element.id) { index, post in
                HStack(spacing: 14) {
                    if case .photo(let photoID, let sessionID, _) = post.item.kind {
                        Color.clear
                            .frame(width: 96, height: 128)
                            .overlay {
                                SharedPhotoView(photoID: photoID,
                                                label: social.photoCaption(memberID: post.item.memberID,
                                                                           photoID: photoID, sessionID: sessionID))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("#\(index + 1)")
                            .font(.bricolage(.title))
                            .tracking(AppFont.titleTracking(.title))
                            .foregroundStyle(.white)
                        Text(names[post.item.memberID] ?? "Someone").font(.figtree(.headline))
                        Text(post.item.createdAt.formatted(.dateTime.weekday(.wide).hour().minute()))
                            .font(.figtree(.caption))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(emojis(for: post.item.id)).font(.figtree(.title3))
                    }
                    Spacer(minLength: 0)
                }
            }
            Text("Picked by the Crew's reactions and comments.")
                .font(.figtree(.caption))
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    /// The emoji people used on it (no counts).
    private func emojis(for itemID: String) -> String {
        Reactions.counts(for: itemID, in: social.snapshot?.reactions ?? []).prefix(5).map(\.emoji).joined(separator: " ")
    }
}

private struct WeeksWonCard: View {
    let recap: Recap
    let names: [String: String]

    var body: some View {
        CardFrame(kicker: "Weekly crowns", title: recap.weeksWon.isEmpty ? "No crowns yet" : "Who won the weeks") {
            ForEach(recap.weeksWon, id: \.memberID) { won in
                HStack(spacing: 12) {
                    MemberAvatar(memberID: won.memberID, name: names[won.memberID] ?? "?", size: 44)
                    Text(names[won.memberID] ?? "Someone").font(.figtree(.headline))
                    Spacer()
                    Text(String(repeating: "👑", count: min(won.count, 6)))
                    Text("\(won.count)").font(.bricolage(.title2)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(names[won.memberID] ?? "Someone"): \(won.count) weekly crowns")
            }
        }
    }
}

private struct HighlightsCard: View {
    let recap: Recap
    let names: [String: String]

    var body: some View {
        CardFrame(kicker: "Highlights", title: hasAny ? "The moments" : "A quiet one") {
            if let c = recap.biggestComeback {
                HighlightRow(symbol: "arrow.uturn.up", tint: BadgeTone.comeback.fill, title: "Biggest comeback",
                             who: c.memberID, names: names,
                             detail: "Back after a miss \(c.count == 1 ? "once" : "\(c.count) times") · \(c.classLabels.joined(separator: ", "))")
            }
            if let s = recap.longestStreak {
                HighlightRow(symbol: "flame.fill", tint: Theme.accent, title: "Longest streak", who: s.memberID, names: names,
                             detail: "\(s.length) in a row in \(s.classLabel)")
            }
            if let m = recap.mostImproved {
                HighlightRow(symbol: "chart.line.uptrend.xyaxis", tint: BadgeTone.gettingBetter.fill, title: "Most improved",
                             who: m.memberID, names: names,
                             detail: "\(RecapCopy.percent(m.fromPercent)) → \(RecapCopy.percent(m.toPercent))")
            }
            if !recap.newBadges.isEmpty {
                Text("New badges").font(.figtree(.headline)).padding(.top, 6)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                    ForEach(recap.newBadges) { b in
                        BadgeSticker(badge: b.badge, owner: names[b.memberID])
                            .foregroundStyle(Theme.ink)
                    }
                }
            }
            if !hasAny {
                Text("No comebacks, streaks or badges this time. Next one's yours.")
                    .font(.figtree(.headline))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
    }

    private var hasAny: Bool {
        recap.biggestComeback != nil || recap.longestStreak != nil || recap.mostImproved != nil || !recap.newBadges.isEmpty
    }
}

private struct HighlightRow: View {
    var symbol: String
    var tint: Color
    var title: String
    var who: String
    var names: [String: String]
    var detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.figtree(.title2))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.figtree(.caption, .bold)).textCase(.uppercase).foregroundStyle(.white.opacity(0.7))
                Text(names[who] ?? "Someone").font(.figtree(.headline))
                Text(detail).font(.figtree(.subheadline)).foregroundStyle(.white.opacity(0.8))
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BoardCard: View {
    let recap: Recap
    let names: [String: String]
    let me: String?

    var body: some View {
        CardFrame(kicker: "The board", title: RecapCopy.title(recap)) {
            ForEach(recap.leaderboard, id: \.memberID) { e in
                HStack(spacing: 12) {
                    Text("\(e.rank)").font(.figtree(.headline).monospacedDigit()).frame(width: 24, alignment: .leading)
                    MemberAvatar(memberID: e.memberID, name: names[e.memberID] ?? "?", size: 32)
                    Text(names[e.memberID] ?? "Someone")
                        .font(.figtree(.headline, e.memberID == me ? FigtreeWeight.bold : .semibold))
                    if recap.winners.contains(e.memberID) {
                        Image(systemName: "crown.fill").foregroundStyle(Theme.gold).accessibilityLabel("Winner")
                    }
                    if recap.stake?.inTheBet.contains(e.memberID) == true {
                        Image(systemName: "signature").font(.figtree(.caption)).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("In the bet")
                    }
                    Spacer()
                    Text(RecapCopy.percent(e.score.attendancePercent)).font(.figtree(.headline).monospacedDigit())
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(e.memberID == me ? Color.white.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

// MARK: - Confetti

/// Falling confetti for a few seconds. Under Reduce Motion it draws nothing (the crown fades in instead).
struct ConfettiLayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    private static let colors: [Color] = [Theme.accent, Theme.gold, BadgeTone.earlyBird.fill,
                                          BadgeTone.gettingBetter.fill, .white]
    private static let count = 90
    private static let duration: TimeInterval = 4.5

    var body: some View {
        if !reduceMotion {
            TimelineView(.animation(paused: Date().timeIntervalSince(start) > Self.duration + 1)) { context in
                Canvas { gc, size in
                    let t = context.date.timeIntervalSince(start)
                    guard t < Self.duration + 1 else { return }
                    for i in 0..<Self.count {
                        let delay = Self.random(i, 1) * 1.2
                        let local = t - delay
                        guard local > 0 else { continue }
                        let speed = 160 + Self.random(i, 2) * 220
                        let y = -20 + local * speed
                        guard y < size.height + 20 else { continue }
                        let x = Self.random(i, 3) * size.width + sin(local * 2.5 + Double(i)) * 18
                        let angle = local * (2 + Self.random(i, 4) * 4)
                        let rect = CGRect(x: -4, y: -6, width: 8, height: 12)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                            .applying(CGAffineTransform(rotationAngle: angle))
                            .applying(CGAffineTransform(translationX: x, y: y))
                        let fade = max(0, min(1, (Self.duration + 1 - t)))
                        gc.fill(path, with: .color(Self.colors[i % Self.colors.count].opacity(fade)))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    /// Deterministic pseudo-random in [0, 1).
    private static func random(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i * 7919 + k * 104_729)) * 43_758.5453
        return v - v.rounded(.down)
    }
}

// MARK: - Share card

/// The shareable recap image (Instagram story or iMessage): rendered once with `ImageRenderer`.
/// Static on purpose: no async photos, no animation.
struct RecapShareCard: View {
    let recap: Recap
    let names: [String: String]
    let crewName: String?

    var body: some View {
        ZStack {
            LinearGradient(colors: [RecapColors.top, RecapColors.bottom], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 14) {
                Wordmark(height: 18, color: Theme.accent)
                if let crewName {
                    Text(crewName).font(.figtree(.headline)).foregroundStyle(.white.opacity(0.8))
                }
                Text(RecapCopy.title(recap))
                    .font(.figtree(.subheadline, .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 0)
                Image(systemName: "crown.fill").font(.system(size: 64)).foregroundStyle(Theme.gold)
                HStack(spacing: -10) {
                    ForEach(recap.winners, id: \.self) { id in
                        MemberAvatar(memberID: id, name: names[id] ?? "?", size: 76)
                            .overlay(Circle().strokeBorder(Theme.gold, lineWidth: 3))
                    }
                }
                Text(RecapCopy.crownLine(recap, names: names))
                    .font(.bricolage(.title))
                    .tracking(AppFont.titleTracking(.title))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                if let top = recap.leaderboard.first, !recap.winners.isEmpty {
                    Text(RecapCopy.percent(top.score.attendancePercent))
                        .font(.bricolage(size: 48, relativeTo: .largeTitle))
                        .foregroundStyle(.white)
                }
                VStack(spacing: 6) {
                    if let s = recap.longestStreak {
                        Text("🔥 \(names[s.memberID] ?? "Someone"): \(s.length) in a row")
                    }
                    if let c = recap.biggestComeback {
                        Text("↩️ Comeback: \(names[c.memberID] ?? "Someone")")
                    }
                    if let stake = recap.stake, let hook = RecapCopy.hookLine(stake, names: names) {
                        Text("☕ \(hook)")
                    }
                }
                .font(.figtree(.callout, .semibold))
                .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 0)
                Text(RecapCopy.quip(recap))
                    .font(.figtree(.footnote))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(28)
        }
        .environment(\.colorScheme, .dark)
    }
}
