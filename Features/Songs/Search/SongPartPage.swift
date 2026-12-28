import SwiftUI
import ClassDomain

/// "Choose the part": the strip is the whole preview, a tick per second; the frame on it is the part that plays.
struct SongPartPage: View {
    let song: Song
    var clip: ClipControl
    var back: () -> Void
    var close: () -> Void
    var use: (ChosenSong) -> Void

    @State private var part: PartChoice
    /// Said here and not in a pill: the button it's about stays on screen.
    @State private var ownMusic = false
    /// Where the part was when the finger came down.
    @State private var slideFrom: Int?
    @GestureState private var isSliding = false
    @Environment(\.dynamicTypeSize) private var textSize

    init(chosen: ChosenSong, clip: ClipControl, back: @escaping () -> Void, close: @escaping () -> Void, use: @escaping (ChosenSong) -> Void) {
        song = chosen.song
        self.clip = clip
        self.back = back
        self.close = close
        self.use = use
        _part = State(initialValue: chosen.part)
    }

    private var isLarge: Bool { textSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { geo in
            let isLow = geo.size.height < 650   // iPhone SE
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    SongSheetButton(icon: .chevronLeft, label: "Back to the search", action: { leave(back) })
                        .accessibilityIdentifier("song.back")
                    Text("Choose the part")
                        .titleFont(size: 22, relativeTo: .title3)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    SongSheetButton(icon: .close, label: "Close", action: { leave(close) })
                        .accessibilityIdentifier("song.close")
                }
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .padding(.top, 16)
                ScrollView {
                    content(isLow: isLow)
                        .padding(.horizontal, 20)
                        .padding(.top, isLarge ? 14 : isLow ? 12 : 34)
                        .padding(.bottom, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                VStack(spacing: 14) {
                    if ownMusic {
                        Text(ClipControl.Problem.ownMusic.words).font(.figtree(.footnote, .semibold)).foregroundStyle(Theme.ink)
                    } else if !isLarge {
                        courtesy
                    }
                    Button("Use this part") { leave { use(ChosenSong(song: song, part: part)) } }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("song.use")
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, geo.safeAreaInsets.bottom > 0 ? 4 : 20)
            }
        }
        .ignoresSafeArea(.keyboard)   // still on its way out when this comes in
        .onAppear {
            clip.onProblem = { problem in
                guard problem == .ownMusic else { return Feedback.shared.problem(problem.words) }
                ownMusic = true
                AccessibilityNotification.Announcement(problem.words).post()
            }
        }
        .task { await clip.begin(Clip(song, from: part.start), .choosing, on: "part \(song.id)", after: .milliseconds(300)) }
        .task {
            // Apple doesn't say how long a preview is.
            guard let length = await SongPlayer.shared.length(of: Clip(song, from: part.start)), length != part.length else { return }
            let start = part.start
            part.measured(length)
            if part.start != start { clip.move(to: Clip(song, from: part.start)) }
        }
        .onChange(of: clip.isOn) { _, isOn in if isOn { ownMusic = false } }
        .onChange(of: isSliding) { _, isSliding in
            // Also when something else takes the finger.
            clip.hold(.sliding, isSliding)
            if !isSliding { slideFrom = nil }
        }
        .stopsSong(clip)
    }

    /// Silent at the tap, not once this has moved away. A swipe down ends it in `SongSheet`.
    private func leave(_ action: () -> Void) {
        clip.end()
        action()
    }

    private var courtesy: some View {
        Text(SongSheet.courtesy).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
    }

    private func move(to second: Int) {
        let was = part.start
        part.move(to: second)
        guard part.start != was else { return }
        Haptics.tap()
        clip.move(to: Clip(song, from: part.start))
    }

    // MARK: The page

    private func content(isLow: Bool) -> some View {
        VStack(spacing: 0) {
            if !isLarge {
                SongCover(artwork: song.largeArtwork ?? song.artwork, size: isLow ? 72 : 150, radius: isLow ? 16 : 28)
                    .padding(.bottom, isLow ? 12 : 20)
            }
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text(song.title).titleFont(size: 24, relativeTo: .title2).lineLimit(isLarge ? nil : 2)
                    if song.isExplicit { ExplicitMark() }
                }
                Text(song.artist)
                    .font(.figtree(size: 16, relativeTo: .callout))
                    .foregroundStyle(Theme.inkMute)
                    .lineLimit(isLarge ? nil : 2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(song.title), \(song.artist)\(song.isExplicit ? ", explicit" : "")")
            if part.canMove {
                strip.padding(.top, isLarge || isLow ? 20 : 36)
                VStack(spacing: 4) {
                    Text(part.words)
                        .font(.figtree(size: 15, .semibold, relativeTo: .subheadline))
                        .monospacedDigit()
                        .accessibilityHidden(true)   // the strip says it
                    Text("Slide to the 15 seconds you want.").font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                }
                .padding(.top, 12)
            }
            buttons.padding(.top, isLarge ? 16 : isLow ? 12 : 22)
            if isLarge { courtesy.padding(.top, 20) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var buttons: some View {
        if !part.canMove {
            play
        } else if isLarge {
            VStack(spacing: 14) {
                play
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { earlier; later }
                    VStack(spacing: 10) { earlier; later }
                }
            }
        } else {
            HStack(spacing: 14) { earlier; play; later }
        }
    }

    private var play: some View {
        let isPlaying = clip.isOn
        return Button { clip.tap() } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 24, weight: .semibold))
                .frame(width: 60, height: 60)
                .background(Theme.raised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(isPlaying ? "Stop song" : "Play song")
        .accessibilityIdentifier("song.part.play")
    }

    private var earlier: some View { side("Earlier", by: -1, isOff: part.start == 0) }
    private var later: some View { side("Later", by: 1, isOff: part.start >= part.lastStart) }

    private func side(_ title: String, by step: Int, isOff: Bool) -> some View {
        Button { move(to: part.start + step) } label: {
            Text(title)
                .font(.figtree(size: 15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Theme.inkSoft)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(isOff)
        .opacity(isOff ? 0.4 : 1)
    }

    // MARK: The strip

    private var strip: some View {
        GeometryReader { geo in
            let second = geo.size.width / CGFloat(part.seconds)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.raised)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.ink, lineWidth: 3))
                    .frame(width: second * CGFloat(part.end - part.start) + 6)
                    .offset(x: second * CGFloat(part.start) - 3)
                HStack(spacing: 0) {
                    ForEach(0..<part.seconds, id: \.self) { i in
                        let isIn = part.start <= i && i < part.end
                        Capsule()
                            .fill(isIn ? Theme.ink : Theme.inkFaint)
                            .opacity(isIn ? 1 : 0.55)
                            .frame(width: 4, height: 22)
                            .frame(maxWidth: .infinity)
                    }
                }
                WhilePlaying(isPlaying: clip.isOn) {
                    if let position = clip.position {
                        Capsule()
                            .fill(Theme.accentLine)
                            .frame(width: 3)
                            .padding(2)
                            .background(Theme.raised, in: Capsule())
                            .padding(.vertical, 8)
                            .offset(x: second * position - 3.5)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3)
                .updating($isSliding) { _, isSliding, _ in isSliding = true }
                .onChanged { drag in
                    let from = slideFrom ?? part.start
                    slideFrom = from
                    move(to: part.slid(from: from, by: drag.translation.width, width: geo.size.width))
                })
        }
        .frame(height: 72)
        .accessibilityElement()
        .accessibilityLabel("Part of the song")
        .accessibilityValue(part.spoken)
        .accessibilityAdjustableAction { move(to: part.start + ($0 == .increment ? 1 : -1)) }
        .accessibilityIdentifier("song.part")
    }
}
