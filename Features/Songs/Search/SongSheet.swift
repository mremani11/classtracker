import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// "Add a song" while posting (docs/design/songs.md, sections 2 and 3): the search, and over it "Choose the part".
/// Closing it changes nothing.
struct SongSheet: View {
    var choose: (ChosenSong) -> Void

    @State private var model: SongSearchModel
    /// "Choose the part" is up for this one.
    @State private var picked: ChosenSong?
    /// Of "Choose the part". Kept here, so that what is halted stays so when that opens again.
    @State private var partClip = ClipControl()
    /// Of the search.
    @State private var previewClip: ClipControl
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let courtesy = "Previews provided courtesy of iTunes"

    /// - Parameter chosen: the song the photo has now; it opens with its part.
    init(chosen: ChosenSong? = nil, model: SongSearchModel? = nil, previewClip: ClipControl? = nil,
         choose: @escaping (ChosenSong) -> Void) {
        self.choose = choose
        let model = model ?? SongSearchModel()
        _model = State(initialValue: model)
        _previewClip = State(initialValue: previewClip ?? ClipControl())
        _picked = State(initialValue: model.needsPreview ? chosen : nil)
    }

    var body: some View {
        ZStack {
            SongSearchPage(model: model, clip: previewClip, isUp: picked == nil, pick: pick, close: { dismiss() })
                .accessibilityHidden(picked != nil)
            if let picked {
                SongPartPage(chosen: picked, clip: partClip, back: { turn(to: nil) }, close: { dismiss() }, use: finish)
                    .id(picked.song.id)
                    .background(Theme.bar.ignoresSafeArea())
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .foregroundStyle(Theme.ink)
        .onAppear { partClip.opened() }
        .onDisappear { partClip.end() }
        .showsFeedback(.above(130))
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(34)
        .presentationBackground(Theme.bar)
    }

    private func pick(_ song: Song) {
        let chosen = ChosenSong(song: song)
        if model.needsPreview { turn(to: chosen) } else { finish(chosen) }
    }

    private func turn(to next: ChosenSong?) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3)) { picked = next }
        AccessibilityNotification.ScreenChanged().post()
    }

    private func finish(_ chosen: ChosenSong) {
        choose(chosen)
        dismiss()
    }
}

struct SongSheetButton: View {
    var icon: SVGIcon
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            icon.stroked(size: 20, lineWidth: 2.2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }
}

/// Draws again while a clip plays: smoothly, or once a second with Reduce Motion.
struct WhilePlaying<Content: View>: View {
    var isPlaying: Bool
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A UI test waits until nothing moves.
    private var isUITest: Bool {
        #if DEBUG
        return UITestHooks.isActive
        #else
        return false
        #endif
    }

    var body: some View {
        if reduceMotion || isUITest {
            TimelineView(.periodic(from: .now, by: isPlaying ? 1 : 3600)) { _ in content() }
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !isPlaying)) { _ in content() }
        }
    }
}

// MARK: - The search

private struct SongSearchPage: View {
    @Bindable var model: SongSearchModel
    var clip: ClipControl
    /// "Choose the part" isn't over it.
    var isUp: Bool
    var pick: (Song) -> Void
    var close: () -> Void

    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Add a song")
                    .titleFont(size: 22, relativeTo: .title3)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                SongSheetButton(icon: .close, label: "Close") {
                    clip.end()   // now, not once the sheet is down
                    close()
                }
                    .accessibilityIdentifier("song.close")
            }
            .padding(.leading, 22)
            .padding(.trailing, 10)
            .padding(.top, 16)
            field
                .padding(.horizontal, 16)
                .padding(.top, 8)
            ScrollView { list }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
                .overlay(alignment: .bottom) { if showsCourtesy { courtesy } }
        }
        .task {
            guard isUp, model.text.isEmpty else { return }
            typing = true
            // Asked for while the sheet still comes up, it can be forgotten.
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled, isUp, model.text.isEmpty { typing = true }
        }
        .onChange(of: isUp) { _, isUp in
            if isUp { typing = model.text.isEmpty } else { leave() }
        }
        .onChange(of: model.text) { _, _ in model.typed() }
        .onChange(of: model.state) { _, state in
            if let words = state.announcement { AccessibilityNotification.Announcement(words).post() }
            clip.end()   // its button may not be in the new list
        }
        .task(id: clip.isOn) { if clip.isOn { await clip.keepUp() } }
        .stopsSong(clip)
        .onDisappear { clip.end() }
    }

    private func leave() {
        typing = false
        clip.end()
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.inkMute)
                .accessibilityHidden(true)
            TextField("Title or artist", text: $model.text, prompt: Text("Title or artist").foregroundStyle(Theme.inkMute))
                .font(.figtree(size: 16, relativeTo: .callout))
                .tint(Theme.accentLine)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
                .onSubmit { model.searchNow() }
                .frame(minHeight: 48)
                .accessibilityIdentifier("song.field")
            if !model.text.isEmpty {
                Button {
                    model.text = ""
                    typing = true
                } label: {
                    SVGIcon.close.stroked(size: 16, lineWidth: 2.6)
                        .foregroundStyle(Theme.inkMute)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var showsCourtesy: Bool {
        if case .results = model.state { return model.needsPreview }
        return false
    }

    private var courtesy: some View {
        Text(SongSheet.courtesy)
            .font(.figtree(.caption))
            .foregroundStyle(Theme.inkMute)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(stops: [.init(color: Theme.bar.opacity(0), location: 0), .init(color: Theme.bar, location: 0.4)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var list: some View {
        if case .results(let songs, let areOld) = model.state {
            LazyVStack(spacing: 0) {
                ForEach(songs) { song in
                    ResultRow(song: song, hasButton: model.needsPreview, clip: clip,
                              pick: {
                                  Haptics.tap()
                                  leave()
                                  pick(song)
                              }, play: { play(song) })
                }
            }
            .opacity(areOld ? 0.5 : 1)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 60)
        } else if let words = model.state.words(clipsAreOn: model.needsPreview) {
            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    Text(words.title).font(.figtree(size: 16, relativeTo: .callout)).foregroundStyle(Theme.inkSoft)
                    if let sub = words.sub { Text(sub).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute) }
                }
                .accessibilityElement(children: .combine)
                if model.state.canTryAgain {
                    Button { model.tryAgain() } label: {
                        Text("Try again")
                            .font(.figtree(size: 15, .semibold, relativeTo: .subheadline))
                            .padding(.horizontal, 22)
                            .frame(minHeight: 44)
                            .background(Theme.raised, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .padding(.top, 20)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 30)
            .padding(.top, 56)
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Searching…").font(.figtree(size: 16, relativeTo: .callout)).foregroundStyle(Theme.inkSoft)
            }
            .accessibilityElement(children: .combine)
            .padding(.top, 56)
            .frame(maxWidth: .infinity)
        }
    }

    private func play(_ song: Song) {
        let preview = Clip(wholePreviewOf: song)
        if clip.clip != preview { clip.show(preview, .byHand) }
        clip.tap()
    }
}

/// Tapping the row chooses the song; the round button only plays it.
private struct ResultRow: View {
    var song: Song
    var hasButton: Bool
    var clip: ClipControl
    var pick: () -> Void
    var play: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        HStack(spacing: 12) {
            Button(action: pick) {
                HStack(spacing: 12) {
                    SongCover(artwork: song.artwork, size: 48, radius: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(song.title).font(.figtree(size: 16, .semibold, relativeTo: .callout))
                            if song.isExplicit, !isLarge { ExplicitMark() }
                        }
                        HStack(spacing: 6) {
                            if song.isExplicit, isLarge { ExplicitMark() }
                            Text(song.artist).font(.figtree(.footnote))
                        }
                        .foregroundStyle(Theme.inkMute)
                    }
                    .lineLimit(isLarge ? nil : 1)
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, isLarge ? 10 : 4)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("\(song.title), \(song.artist)\(song.isExplicit ? ", explicit" : "")")
            .accessibilityHint("Chooses this song")
            .accessibilityIdentifier("song.row.\(song.title)")
            if hasButton { round }
        }
    }

    private var round: some View {
        let isPlaying = clip.button(for: Clip(wholePreviewOf: song), .byHand) == .pause
        return Button(action: play) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Theme.raised, in: Circle())
                .overlay { if isPlaying { ring } }
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(isPlaying ? "Stop preview" : "Play preview of \(song.title)")
        .accessibilityIdentifier("song.play.\(song.title)")
    }

    private var ring: some View {
        WhilePlaying(isPlaying: true) {
            Circle()
                .trim(from: 0, to: min(1, (clip.position ?? 0) / max(1, clip.length ?? SongPart.fullPreview)))
                .stroke(Theme.accentLine, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(1.25)
        }
    }
}
