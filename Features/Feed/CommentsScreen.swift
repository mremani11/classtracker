import SwiftUI
import ClassDomain
import ClassSync

/// The comments of one photo (`docs/design/screens/02-comments*.jpg`): the photo on top, who reacted, then
/// one comment per person (10 words, emoji free, no links). The photographer can answer each comment
/// once. After you comment, the field becomes "You've commented · Edit".
///
/// A photo can be in several Crews, and each has its own conversation. The screen always names the Crew it
/// shows; with more than one, their names switch between them, and what I write or tap goes to the one
/// that's named.
struct CommentsScreen: View {
    /// As it was opened: the picture on top, and the Crew it starts with.
    private let opened: StoryPhoto
    /// Told when I go to another Crew's conversation.
    private let picked: (String) -> Void

    /// What the text field is for right now.
    private enum Mode: Equatable {
        case comment
        case reply(to: Comment)
        case edit(Comment)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = CommentDraft()
    @State private var mode: Mode = .comment
    /// Under the field: the server refused what I sent.
    @State private var fieldError: String?
    @State private var sending = false
    @State private var choosingEmoji = false
    @FocusState private var focused: Bool
    @State private var crewID: String
    @State private var conversations = ConversationHolder()

    /// - Parameters:
    ///   - crewID: whose conversation comes first; nil: that of the photo's own copy.
    ///   - draft: as if I had typed that already (tests).
    init(photo: StoryPhoto, in crewID: String? = nil, pick: @escaping (String) -> Void = { _ in }, draft: String = "") {
        opened = photo
        picked = pick
        _crewID = State(initialValue: crewID ?? photo.crewID)
        _draft = State(initialValue: CommentDraft(text: draft))
    }

    /// The photo as the Crew that's named has it; nil when it doesn't (any more).
    private var copy: StoryPhoto? { CrewScreens.current(opened, in: crewID) }
    /// For what is the same in every Crew: who took it, when, and the caption. Its conversation is `copy`'s.
    private var photo: StoryPhoto { copy ?? opened }

    private var social: SocialModel { SocialModel.shared }
    private var entry: FeedEntry? { copy.flatMap { CrewScreens.entry($0) } }
    private var isLoaded: Bool { CrewScreens.conversationsLoaded(crewID) }
    private var composer: CommentComposer {
        CommentComposer.state(itemID: copy?.item.id ?? "", me: CrewScreens.myID, comments: social.crewSnapshots[crewID]?.comments ?? [])
    }
    /// The Crews to switch between; the one that's named stays, also when the photo is gone there.
    private var crews: [CrewMembership] {
        let having = Set(CrewScreens.crewsWith(photo).map(\.groupID))
        return social.crewChoices.filter { having.contains($0.groupID) || $0.groupID == crewID }
    }

    /// Where the name and class on the photo end.
    @State private var headerBottom: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var textSize

    /// Where the sheet starts, from the top of the screen; less while typing, so the comments stay in view.
    private var sheetTop: CGFloat { max(focused ? 124 : Self.sheetTop, headerBottom + 8) }
    private static let sheetTop: CGFloat = 270
    private static let photoHeight: CGFloat = 330

    var body: some View {
        ZStack(alignment: .top) {
            Theme.card
            photoTop
            VStack(spacing: 0) {
                Color.clear.frame(height: sheetTop).accessibilityHidden(true)
                sheet
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.card.ignoresSafeArea())
        .calmAnimation(focused, reduceMotion: reduceMotion)
        .onChange(of: crewID, initial: true) { _, id in conversations.hold(id) }
        .onDisappear { conversations.releaseAll() }
        .showsFeedback(.below(headerBottom))   // under the ✕
    }

    // MARK: The photo

    private var photoTop: some View {
        let name = CrewScreens.name(photo.memberID)
        let crews = self.crews
        let place = "\(CrewScreens.label(photo)), \(CrewCopy.time(photo.createdAt))"
        // Deleted while I have it open: the picture goes at once.
        let isGone = opened.kept(in: CrewScreens.postIDs) == nil
        return ZStack {
            if isGone {
                Theme.raised
            } else {
                SharedPhotoView(photoID: opened.photoID, label: CrewScreens.label(photo), crewID: opened.crewID, crop: .comments,
                                badge: SharedPhotoView.Sticker(photo.item, size: 72, top: headerBottom, bottom: Self.photoHeight - Self.sheetTop),
                                sharpUpTo: SharedPhotoView.fullScreen)
            }
        }
            .frame(height: Self.photoHeight)
            .overlay(alignment: .top) {
                HStack(spacing: 10) {
                    MemberAvatar(memberID: photo.memberID, name: name, size: 40)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(.figtree(size: 16, .bold, relativeTo: .callout))
                        // With several Crews the picked name below says which one.
                        Text(crews.count > 1 ? place : "\(place) · \(CrewScreens.crewName(crewID))")
                            .font(.figtree(.footnote))
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    Button { dismiss() } label: {
                        SVGIcon.close.stroked(size: 20, lineWidth: 2.4)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("comments.done")
                }
                .foregroundStyle(.white)
                .padding(.leading, 20)
                .padding(.trailing, 10)
                .padding(.top, 54)
                .padding(.bottom, 4)
                .onHeight { headerBottom = $0 }
                .photoScrim(.top, fade: 64, atEdge: 0.62)
            }
    }

    // MARK: The sheet

    private var sheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let caption = photo.caption {
                    Text(CrewCopy.quoted(caption))
                        .titleFont(size: 23, relativeTo: .title2)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 14)
                }
                crewNames
                if let entry, isLoaded {
                    reactions(entry)
                    comments(entry)
                } else if isLoaded {
                    Text("That photo is gone. Photos clear every Sunday night, and people can delete their own.")
                        .foregroundStyle(Theme.inkMute)
                } else {
                    ProgressView("Loading the comments in \(CrewScreens.crewName(crewID))…")
                        .tint(Theme.inkMute)
                        .foregroundStyle(Theme.inkMute)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .background(Theme.card)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous))
    }

    // MARK: The Crews

    /// Plain names, as on Home: whose conversation this is, and the others. Nothing for one Crew (the
    /// line on the photo names it).
    @ViewBuilder
    private var crewNames: some View {
        if crews.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(crews) { crew in
                        let on = crew.groupID == crewID
                        Button { show(crew.groupID) } label: {
                            Text(crew.groupName)
                                .font(.figtree(size: 16, on ? .bold : .medium, relativeTo: .callout))
                                .lineLimit(1)
                                .foregroundStyle(on ? Theme.ink : Theme.inkMute)
                                .padding(.horizontal, 10)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                                .pickSpot(crew.groupID)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Comments in \(crew.groupName)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("comments.crew.\(crew.groupName)")
                    }
                }
                .pickedLine(Picked(id: crewID), color: Theme.ink, bottom: 4)
            }
            .padding(.horizontal, -10)
            .padding(.top, -6)
            .padding(.bottom, 12)
            .disabled(sending)   // it's going to the Crew that's named
        }
    }

    /// What I typed comes along; an answer or a correction belongs to the Crew it was started in.
    private func show(_ id: String) {
        guard id != crewID else { return }
        Haptics.tap()
        if mode != .comment { stopEditing() }
        fieldError = nil
        choosingEmoji = false
        crewID = id
        picked(id)
    }

    // MARK: Reactions

    private func reactions(_ entry: FeedEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(entry.reactions) { count in chip(count, entry: entry) }
                    Button { choosingEmoji.toggle() } label: {
                        SVGIcon.plus.stroked(size: 20, lineWidth: 2.2)
                            .rotationEffect(.degrees(choosingEmoji ? 45 : 0))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 44, height: 40)
                            .background(Theme.raised, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(choosingEmoji ? "Close reactions" : "Add a reaction")
                    .accessibilityIdentifier("feed.addReaction")
                }
            }
            if choosingEmoji {
                HStack(spacing: 0) {
                    ForEach(ReactionBarModel.quick, id: \.self) { emoji in
                        Button {
                            react(emoji, entry: entry)
                            choosingEmoji = false
                        } label: {
                            Text(emoji).font(.system(size: 24)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityIdentifier("feed.react.\(emoji)")
                    }
                }
                .padding(.horizontal, 6)
                .background(Theme.raised, in: Capsule())
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: choosingEmoji)
    }

    /// The emoji and the faces of who picked it. Tap to add or take back mine.
    private func chip(_ count: ReactionCount, entry: FeedEntry) -> some View {
        let isMine = CrewScreens.myID.map { count.includes($0) } ?? false
        let names = count.memberIDs.map { CrewScreens.name($0) }.joined(separator: ", ")
        return Button { react(count.emoji, entry: entry) } label: {
            HStack(spacing: 8) {
                Text(count.emoji).font(.system(size: 19))
                HStack(spacing: -6) {
                    ForEach(count.memberIDs.prefix(4), id: \.self) { id in
                        MemberAvatar(memberID: id, name: "", size: 20)
                            .padding(2)
                            .background(Theme.raised, in: Circle())
                    }
                }
                if count.count > 4 {
                    Text("+\(count.count - 4)").font(.figtree(.caption, .semibold)).foregroundStyle(Theme.ink)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(height: 40)
            .background(Theme.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(isMine ? Theme.accentLine : .clear, lineWidth: 1.5))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu { Text("\(count.emoji) \(names)") }
        .accessibilityLabel("\(count.emoji), \(names)")
        .accessibilityIdentifier("feed.reactionChip")
        .accessibilityHint(isMine ? "Takes yours back" : "Adds yours")
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }

    private func react(_ emoji: String, entry: FeedEntry) {
        Haptics.tap()
        let crewID = self.crewID
        run { await social.toggleReaction(emoji, on: entry, in: crewID) }
    }

    // MARK: Comments

    private func comments(_ entry: FeedEntry) -> some View {
        VStack(alignment: .leading, spacing: 17) {
            if entry.threads.isEmpty {
                Text(crews.count > 1 ? "No comments in \(CrewScreens.crewName(crewID)) yet. One each, ten words."
                     : "No comments yet. One each, ten words.")
                    .font(.figtree(.body))
                    .foregroundStyle(Theme.inkMute)
            }
            ForEach(entry.threads) { thread in
                let canReply = CommentComposer.canReply(to: thread, me: CrewScreens.myID, postAuthorID: photo.memberID)
                row(thread.comment, isReply: false, reply: canReply ? { startReply(to: thread.comment) } : nil)
                if let reply = thread.reply {
                    row(reply, isReply: true, reply: nil).padding(.leading, 50)
                }
            }
        }
        .padding(.top, 24)
    }

    private func row(_ comment: Comment, isReply: Bool, reply: (() -> Void)?) -> some View {
        let isMine = comment.authorID == CrewScreens.myID
        let name = CrewScreens.name(comment.authorID)
        let reported = CrewScreens.myID.map { comment.isReported(by: $0) } ?? false
        return HStack(alignment: .top, spacing: 12) {
            MemberAvatar(memberID: comment.authorID, name: name, size: isReply ? 30 : 38)
            VStack(alignment: .leading, spacing: 2) {
                (Text(name).font(.figtree(.footnote, .bold)).foregroundStyle(Theme.ink)
                    + Text(" \(CrewCopy.ago(comment.createdAt, now: .now, style: .short))\(comment.isEdited ? ", edited" : "")")
                        .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute))
                Text(comment.text)
                    .accessibilityIdentifier("comments.text")
                    .font(.figtree(.body))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if reported {
                    Text("You reported this").font(.figtree(.caption)).foregroundStyle(Theme.accentLine)
                }
                if let reply {
                    Button(action: reply) {
                        Text("Reply")
                            .font(.figtree(.footnote, .bold))
                            .foregroundStyle(Theme.accentLine)
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Reply to \(name)")
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .contextMenu {
            if isMine {
                Button { startEdit(comment) } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { delete(comment) } label: { Label("Delete", systemImage: "trash") }
            } else if !reported {
                Button { report(comment) } label: { Label("Report", systemImage: "flag") }
            }
        }
        .accessibilityElement(children: reply == nil ? .combine : .contain)
        .accessibilityActions {
            if isMine {
                Button("Edit") { startEdit(comment) }
                Button("Delete") { delete(comment) }
            } else if !reported {
                Button("Report") { report(comment) }
            }
        }
    }

    // MARK: The field

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch (mode, composer) {
            case (.comment, .commented(let mine)):
                HStack {
                    Text("You’ve commented").font(.figtree(.subheadline)).foregroundStyle(Theme.inkMute)
                    Spacer()
                    textButton("Edit") { startEdit(mine) }
                }
                .frame(minHeight: 56)
                .padding(.horizontal, 4)
            case (.comment, .deleted):
                Text("You deleted your comment. It’s one per photo.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .frame(minHeight: 56)
                    .padding(.horizontal, 4)
            default:
                modeLine
                field
                InlineError(message: fieldError ?? draft.inlineMessage)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Theme.card)
        .onChange(of: draft.text) { _, _ in fieldError = nil }
    }

    /// While replying or editing: what this is, and the way out.
    @ViewBuilder
    private var modeLine: some View {
        switch mode {
        case .comment:
            EmptyView()
        case .reply(let comment):
            HStack {
                Text("Replying to \(CrewScreens.name(comment.authorID))").font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                Spacer()
                textButton("Cancel", action: stopEditing)
            }
        case .edit(let comment):
            HStack {
                textButton("Delete") { delete(comment) }
                Spacer()
                textButton("Cancel", action: stopEditing)
            }
        }
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.figtree(size: 16, .bold, relativeTo: .callout))
                .foregroundStyle(Theme.accentLine)
                .padding(.horizontal, 6)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("", text: $draft.text, prompt: Text(prompt).foregroundStyle(Theme.inkMute), axis: .vertical)
                .font(.figtree(size: 16, relativeTo: .callout))
                .foregroundStyle(Theme.ink)
                .tint(Theme.accentLine)
                .lineLimit(1...3)
                .focused($focused)
                .submitLabel(.send)
                .onChange(of: draft.text) { _, text in
                    // Return sends: a comment is one line.
                    guard text.contains("\n") else { return }
                    draft.text = text.replacingOccurrences(of: "\n", with: "")
                    if draft.canSend { send() }
                }
                .accessibilityLabel(prompt)
                .accessibilityIdentifier("comments.field")
                .accessibilityHint("At most \(draft.limit) words")
            if draft.text.isEmpty {
                // With the largest text it would leave no room to type; the counter comes with the first word.
                if !textSize.isAccessibilitySize {
                    Text("\(draft.limit) words max")
                        .font(.figtree(.footnote))
                        .foregroundStyle(Theme.inkMute)
                        .padding(.trailing, 14)
                        .accessibilityHidden(true)
                }
            } else {
                Text(draft.counterText)
                    .font(.figtree(.footnote, draft.isOverLimit ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(draft.isOverLimit ? Theme.accentLine : Theme.inkMute)
                    .accessibilityLabel("\(draft.wordCount) of \(draft.limit) words")
                let isOff = !draft.canSend && !sending
                Button(action: send) {
                    ZStack {
                        if sending { ProgressView().tint(Theme.onAccent) } else { SVGIcon.arrowUp.stroked(size: 22, lineWidth: 2.2) }
                    }
                        .foregroundStyle(isOff ? OffButton.text : Theme.onAccent)
                        .frame(width: 44, height: 44)
                        // The field is as light as `OffButton.fill`: an outline instead.
                        .background(isOff ? .clear : Theme.accent, in: Circle())
                        .overlay { if isOff { Circle().strokeBorder(Theme.line, lineWidth: 2) } }
                }
                .buttonStyle(.pressable)
                .disabled(!draft.canSend || sending)
                .accessibilityLabel(sending ? "Sending" : (mode == .comment ? "Send" : "Save"))
                .accessibilityIdentifier("comments.send")
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 6)
        .frame(minHeight: 56)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .disabled(entry == nil || !isLoaded)
    }

    private var prompt: String {
        switch mode {
        case .comment: return "Add a comment"
        case .reply: return "Your one reply"
        case .edit: return "Edit your comment"
        }
    }

    // MARK: Actions

    private func startReply(to comment: Comment) {
        mode = .reply(to: comment)
        draft.text = ""
        focused = true
    }

    private func startEdit(_ comment: Comment) {
        mode = .edit(comment)
        draft.text = comment.text
        focused = true
    }

    private func stopEditing() {
        mode = .comment
        draft.text = ""
        focused = false
    }

    private func delete(_ comment: Comment) {
        if case .edit(let c) = mode, c.id == comment.id { stopEditing() }
        let crewID = self.crewID
        run(done: "Comment deleted") { await social.deleteComment(comment.id, in: crewID) }
    }

    private func report(_ comment: Comment) {
        let crewID = self.crewID
        run(done: "Reported") { await social.reportComment(comment.id, in: crewID) }
    }

    /// `done`: what to say when it worked; nil when the screen shows it itself.
    private func run(done: String? = nil, _ action: @escaping () async -> String?) {
        Task {
            let problem = await action()
            if let problem { Feedback.shared.problem(problem) } else if let done { Feedback.shared.done(done) }
        }
    }

    private func send() {
        guard draft.canSend, !sending, let itemID = copy?.item.id else { return }
        let text = draft.text, mode = self.mode, crewID = self.crewID
        sending = true
        Task {
            let message: String?
            switch mode {
            case .comment: message = await social.comment(text, on: itemID, in: crewID)
            case .reply(let parent): message = await social.reply(text, to: parent.id, in: crewID)
            case .edit(let c): message = await social.editComment(c.id, text: text, in: crewID)
            }
            sending = false
            if let message {
                withAnimation(.easeInOut(duration: 0.2)) { fieldError = message }
                Haptics.warning()
            } else {
                stopEditing()
                switch mode {
                case .comment: Feedback.shared.done("Comment posted")
                case .reply: Feedback.shared.done("Reply posted")
                case .edit: Feedback.shared.done("Comment changed")
                }
            }
        }
    }
}
