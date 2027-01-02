import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// After the shot (docs/design/screens/05-camera-post*.jpg, 20-light-camera-post.jpg): the photo with its
/// selfie, the caption typed on it, who sees it, and "Post photo". The photo is already saved and counts;
/// this only decides whether and where it is posted. Without a Crew there is nothing to choose.
///
/// The same screen posts a photo later, from Me (`PostLater`): then there is no camera to go back to.
struct PhotoPostView: View {
    let record: PhotoRecord
    let photo: UIImage?
    let selfie: UIImage?
    /// Back to the camera for another try. Offered until something was sent. Nil: opened later, from Me.
    var retake: (() -> Void)?
    /// At least one Crew got it.
    var onPosted: () -> Void
    var close: () -> Void
    /// The Crews that had it when this opened.
    private let hadIt: Set<String>

    @State private var caption = CaptionDraft()
    /// The Crews picked here (`PhotoAudience.picked`); nil until changed: the remembered choice.
    @State private var picked: [String]?
    /// Crews that have this photo: from before, or since a post to several where some failed.
    @State private var posted: Set<String>
    @State private var posting = false
    @State private var failure: String?
    @State private var showsList = false
    /// Its song, if I add one. It stays when posting fails.
    @State private var song: ChosenSong?
    @State private var picksSong = false
    @FocusState private var typing: Bool

    init(record: PhotoRecord, photo: UIImage?, selfie: UIImage?, alreadyIn: Set<String> = [], retake: (() -> Void)? = nil,
         onPosted: @escaping () -> Void = {}, close: @escaping () -> Void) {
        self.record = record
        self.photo = photo
        self.selfie = selfie
        self.retake = retake
        self.onPosted = onPosted
        self.close = close
        hadIt = alreadyIn
        _posted = State(initialValue: alreadyIn)
    }

    private var social: SocialModel { SocialModel.shared }
    private var isLater: Bool { retake == nil }
    /// Also while the Crew on screen is still loading, like right after a class reminder: the post waits for it.
    /// A test class's photo has none to go to.
    private var hasCrews: Bool { !social.crewChoices.isEmpty && !social.staysHere(record.occurrenceID) }
    /// Nothing was sent from here yet.
    private var isUnsent: Bool { failure == nil && posted == hadIt }

    var body: some View {
        GeometryReader { safe in
            GeometryReader { full in
                // Scrolls only when very large text doesn't fit.
                ScrollView {
                    VStack(spacing: 0) {
                        frame(topInset: max(48, safe.safeAreaInsets.top))
                        // While typing the keyboard is there instead; its Done key brings this back.
                        if !typing { controls }
                    }
                    .frame(maxWidth: .infinity, minHeight: full.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
            .ignoresSafeArea(.container)
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $showsList) {
            CrewChoiceList(audience: audience) { id in change { $0.toggle(id) } }
        }
        .sheet(isPresented: $picksSong) {
            SongSheet(chosen: song) { song = $0 }
        }
    }

    // MARK: The photo and its caption

    private func frame(topInset: CGFloat) -> some View {
        CameraFrame(className: record.className, note: .counts, topInset: topInset, leading: leading) {
            ZStack {
                if let photo { Image(uiImage: photo).resizable().scaledToFill() }
            }
            .accessibilityElement()
            .accessibilityLabel(selfie == nil ? "Your photo" : "Your photo, with a selfie in the corner")
            .accessibilityAddTraits(.isImage)
        } selfie: {
            if let selfie { SelfieInset(selfie).accessibilityHidden(true) }
        } bottom: {
            if hasCrews {
                VStack(alignment: .leading, spacing: 8) {
                    // While typing there is only room for the words.
                    if !typing {
                        PostSongPill(song: song, open: { picksSong = true }, remove: { song = nil })
                            .disabled(posting)
                            .padding(.horizontal, 20)
                    }
                    captionField
                }
            }
        }
        .frame(minHeight: 340, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { typing = false }
    }

    /// Back to the camera; once something was sent (or failed), out of it.
    private var leading: CameraLeadingButton {
        if let retake, isUnsent { return .retake { if !posting { retake() } } }
        return .close(isLater ? "Close" : "Close camera") { if !posting { close() } }
    }

    /// One line, ≤ 10 words (emoji free), no links: the same rules as comments.
    private var captionField: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if caption.inlineMessage != nil {
                    Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                }
                Text(caption.inlineMessage ?? "Caption, \(caption.limit) words max")
            }
            .font(.figtree(.footnote, caption.inlineMessage == nil ? .regular : .semibold))
            .foregroundStyle(caption.inlineMessage == nil ? Color.white.opacity(0.88) : Theme.accent)
            TextField("Caption", text: $caption.text, prompt: Text("Add a caption").foregroundStyle(.white.opacity(0.7)))
                .titleFont(size: 24, relativeTo: .title2)
                .foregroundStyle(.white)
                .tint(.white)
                .textInputAutocapitalization(.sentences)
                .submitLabel(.done)
                .focused($typing)
                .disabled(posting)
                .frame(minHeight: 44)
                .overlay(alignment: .bottom) { Color.white.opacity(0.7).frame(height: 2) }
                .accessibilityLabel("Caption, \(caption.limit) words max")
                .accessibilityIdentifier("camera.caption")
                .onChange(of: caption.text) { _, new in
                    // One line: a pasted newline becomes a space.
                    if new.contains(where: \.isNewline) {
                        caption.text = String(new.map { $0.isNewline ? " " : $0 })
                    }
                    failure = nil
                }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 32)
    }

    // MARK: Who sees it

    @ViewBuilder
    private var controls: some View {
        VStack(spacing: 0) {
            if hasCrews {
                crewButtons
                    .disabled(posting)
                    .padding(.horizontal, 16)
                line.padding(.top, 10)
            } else {
                Text("Saved. Only you can see it.")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.inkMute)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            Button(action: finish) {
                if posting { ProgressView().accessibilityLabel("Posting") } else { Text(buttonTitle) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("camera.post")
            .disabled(posting || (willPost ? !caption.isValid : isLater && isUnsent))
            .padding(.horizontal, 20)
            .padding(.top, 24)
        }
        .padding(.top, 26)
        .padding(.bottom, 34)
    }

    private var crewButtons: some View {
        // Side by side as drawn; under each other when long names or large text don't fit.
        Group {
            if !audience.usesList, audience.crews.contains(where: { $0.name.count > 14 }) {
                VStack(spacing: 6) { crewButtonList }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { crewButtonList }
                    VStack(spacing: 6) { crewButtonList }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Who sees this photo")
    }

    private var crewButtonList: some View {
        ForEach(audience.buttons) { button in
            CrewButton(button: button) {
                Haptics.tap()
                if button.opensList { showsList = true } else { change { $0.press(button) } }
            }
        }
    }

    /// Who will see it, or what went wrong.
    @ViewBuilder
    private var line: some View {
        Group {
            if let failure {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                    Text(failure)
                }
                .foregroundStyle(Theme.accentLine)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("camera.postError")
            } else {
                Text(audience.hint).foregroundStyle(Theme.inkMute)
            }
        }
        .font(.figtree(.footnote))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private var audience: PhotoAudience {
        let crews = social.crewChoices.map { PhotoAudience.Crew(id: $0.groupID, name: $0.groupName) }
        if let picked { return PhotoAudience(crews: crews, picked: picked, posted: posted) }
        if !hadIt.isEmpty { return PhotoAudience(crews: crews, alreadyIn: posted) }
        let last = social.photoCrewChoice()
        return PhotoAudience(crews: crews, picked: last.isAll ? [] : last.chosen)
    }

    private func change(_ edit: (inout PhotoAudience) -> Void) {
        var next = audience
        edit(&next)
        picked = next.picked
        failure = nil
    }

    /// Post (rather than just close) on the button.
    private var willPost: Bool { hasCrews && !audience.chosen.isEmpty }

    private var buttonTitle: String {
        if isUnsent, isLater || willPost { return "Post photo" }
        return willPost ? "Try again" : "Done"
    }

    // MARK: Posting

    /// Posts to the chosen Crews, then closes. When some fail the screen stays, says which, and leaves
    /// those ticked: the button tries them again, or closes once they are unticked.
    ///
    /// Never twice to one Crew: what has it is looked up again here, whatever the buttons say.
    private func finish() {
        guard !posting else { return }
        guard willPost else {
            close()
            return
        }
        let audience = self.audience
        let having = PostLater.crewsHaving(record)
        let crewIDs = audience.chosen.filter { !having.contains($0) }
        if isLater, let problem = PostLater.problem(record, to: crewIDs) {
            fail(problem)
            return
        }
        if posted.isEmpty {
            social.rememberPhotoCrewChoice(PhotoCrewChoice(crewIDs: audience.crews.map(\.id),
                                                           remembered: audience.isEveryone ? nil : audience.picked))
        }
        posting = true
        failure = nil
        PostLater.sending.insert(record.id)
        Task {
            var result = SocialModel.PhotoPostResult()
            if !crewIDs.isEmpty { result = await social.publishPhoto(record, caption: caption.caption, song: song?.post, to: crewIDs) }
            PostLater.sending.remove(record.id)
            posting = false
            var next = audience
            next.markPosted(result.posted + audience.chosen.filter(having.contains))
            picked = next.picked
            posted = next.posted
            if !result.posted.isEmpty {
                onPosted()
                Task { await AlertsQuestion.shared.photoSent() }   // comes up once this is closed
                if !social.isFake { ClassPhotoChoice.posted(record) }
            }
            if let message = result.failure {
                fail(message)
            } else {
                Feedback.shared.done(PhotoPosting.done(audience.crews.filter { audience.chosen.contains($0.id) }.map(\.name)))
                close()
            }
        }
    }

    private func fail(_ message: String) {
        failure = message
        Haptics.warning()
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}

/// A retake leaves the first try in my private archive (nothing I took is ever deleted), and a class's
/// photo is its first one. When only a later one was posted, that one becomes the class's photo, so my
/// Crews' calendars show it. Never for a class that is over and that no photo counts: posting changes no score.
@MainActor
enum ClassPhotoChoice {
    static func posted(_ record: PhotoRecord) {
        let all = PhotoStore.shared.photos(forOccurrence: record.occurrenceID)
        guard needsChoosing(record.id, among: all) else { return }
        if let session = AppDataModel.shared.session(id: record.occurrenceID), session.photoID == nil { return }
        ResolutionStore.shared.attachPhoto(record.id, to: record.occurrenceID)
        AppDataModel.shared.reload()
    }

    /// `photos`: the class's, oldest first. No choice when it's the first anyway, or when an earlier one
    /// was posted: a Crew may only have that one.
    static func needsChoosing(_ id: String, among photos: [PhotoRecord]) -> Bool {
        guard let index = photos.firstIndex(where: { $0.id == id }), index > 0 else { return false }
        return !photos[..<index].contains { $0.sharedPhotoID != nil }
    }
}

/// "All crews", a Crew, or "Choose crews": a 44 pt pill, filled with ink when selected. A Crew that has the
/// photo is only a label: nothing to tap, but still readable (a disabled button fades too much).
private struct CrewButton: View {
    var button: PhotoAudience.Button
    var action: () -> Void

    private var isPosted: Bool { button.isPosted }

    var body: some View {
        if isPosted {
            pill
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(button.title), posted")
                .accessibilityIdentifier("camera.crew.\(button.title)")
        } else {
            Button(action: action) { pill }
                .buttonStyle(.pressable)
                .accessibilityLabel(button.title)
                .accessibilityAddTraits(button.isSelected ? .isSelected : [])
                .accessibilityHint(button.opensList ? "Opens the list of your crews" : "")
                .accessibilityIdentifier("camera.crew.\(button.title)")
        }
    }

    private var pill: some View {
        HStack(spacing: 6) {
            if button.isSelected || isPosted {
                Image(systemName: "checkmark").font(.figtree(.footnote, .bold)).fontWeight(.bold)
            }
            Text(button.title)
                .font(.figtree(.subheadline, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if button.opensList {
                Image(systemName: "chevron.down").font(.figtree(.caption, .bold)).fontWeight(.bold)
            }
        }
        .foregroundStyle(button.isSelected ? Theme.background : isPosted ? Theme.inkMute : Theme.inkSoft)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(button.isSelected ? Theme.ink : Color.clear, in: Capsule())
        .overlay {
            // No outline: not a button.
            if !isPosted { Capsule().strokeBorder(button.isSelected ? Theme.ink : Theme.line, lineWidth: 1.5) }
        }
        .contentShape(Capsule())
    }
}
