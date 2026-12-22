import SwiftUI
import ClassDomain
import ClassSync

/// The comment thread of one feed item. One comment per person per post (10 words max, emoji free,
/// no links); the photographer can reply once to each comment, shown indented under it. Edit or
/// delete your own, report any. After you comment, the composer becomes "You've commented · Edit ·
/// Delete". The counter and the rule error update as you type.
struct CommentsSheet: View {
    let itemID: String
    var focusComposer = false

    /// What the text field is for right now.
    private enum Mode: Equatable {
        case comment
        case reply(to: Comment)
        case edit(Comment)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var draft = CommentDraft()
    @State private var mode: Mode = .comment
    @State private var serverError: String?
    @State private var rowError: String?
    @State private var sending = false
    @FocusState private var focused: Bool

    private var social: SocialModel { SocialModel.shared }
    private var entry: FeedEntry? { social.feed(at: .now).first { $0.id == itemID } }
    private var postAuthorID: String? { social.snapshot?.postAuthor(of: itemID) }
    private var composerState: CommentComposer {
        CommentComposer.state(itemID: itemID, me: social.me?.id, comments: social.snapshot?.comments ?? [])
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let entry {
                        if entry.threads.isEmpty {
                            Text("No comments yet. One each, ten words. Make them count.")
                                .foregroundStyle(Theme.inkMute)
                        }
                        ForEach(entry.threads) { thread in
                            CommentRow(comment: thread.comment,
                                       canReply: CommentComposer.canReply(to: thread, me: social.me?.id,
                                                                          postAuthorID: postAuthorID),
                                       onReply: { startReply(to: thread.comment) })
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) { actions(for: thread.comment) }
                                .contextMenu { actions(for: thread.comment) }
                            if let reply = thread.reply {
                                CommentRow(comment: reply, isReply: true)
                                    .padding(.leading, 40)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) { actions(for: reply) }
                                    .contextMenu { actions(for: reply) }
                            }
                        }
                        if let rowError {
                            InlineError(message: rowError)
                        }
                    } else {
                        Text("That post is gone: the feed clears every Monday.")
                            .foregroundStyle(Theme.inkMute)
                    }
                }
                .listRowBackground(Theme.bar)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bar)
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("comments.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { if focusComposer && composerState == .write { focused = true } }
    }

    @ViewBuilder
    private func actions(for comment: Comment) -> some View {
        if comment.authorID == social.me?.id {
            Button { startEdit(comment) } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(Theme.inkFaint)
            Button(role: .destructive) { delete(comment) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        if let me = social.me?.id, !comment.isReported(by: me) {
            Button { run { await social.reportComment(comment.id) } } label: {
                Label("Report", systemImage: "flag")
            }
            .tint(Theme.inkFaint)
        }
    }

    // MARK: Composer

    @ViewBuilder
    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch (mode, composerState) {
            case (.comment, .commented(let mine)):
                commentedBar(mine)
            case (.comment, .deleted):
                Label("You deleted your comment. One per post, so that's your say on this one.",
                      systemImage: "checkmark.bubble")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.vertical, 6)
            default:
                if let context = modeContext {
                    HStack {
                        Text(context).font(.figtree(.caption, .semibold)).foregroundStyle(Theme.inkMute)
                        Spacer()
                        Button("Cancel") { cancelMode() }.font(.figtree(.caption, .semibold))
                    }
                }
                field
                InlineError(message: serverError ?? draft.inlineMessage)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Theme.bar)
        .onChange(of: draft.text) { _, _ in serverError = nil }
    }

    /// "You've commented · Edit · Delete": one comment per person per post.
    private func commentedBar(_ mine: Comment) -> some View {
        HStack(spacing: 12) {
            Label("You've commented", systemImage: "checkmark.bubble.fill")
                .font(.figtree(.subheadline, .semibold))
            Spacer()
            Button("Edit") { startEdit(mine) }
            Button("Delete", role: .destructive) { delete(mine) }
        }
        .font(.figtree(.subheadline))
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $draft.text, axis: .vertical)
                .accessibilityIdentifier("comments.field")
                .lineLimit(1...4)
                .focused($focused)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(draft.counterText)
                .font(.figtree(.caption, .bold))
                .monospacedDigit()
                .foregroundStyle(counterColor)
                .padding(.bottom, 10)
                .accessibilityLabel("\(draft.wordCount) of \(draft.limit) words")
            Button(action: send) {
                Image(systemName: mode == .comment ? "arrow.up.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 32))
            }
            .disabled(!draft.canSend || sending || entry == nil)
            .accessibilityLabel(sendLabel)
            .accessibilityIdentifier("comments.send")
        }
    }

    private var counterColor: Color {
        switch draft.counterLevel {
        case .normal: return Theme.inkMute
        case .warning, .limit: return Theme.accentLine
        }
    }

    private var placeholder: String {
        switch mode {
        case .comment: return "Your one comment. Ten words. Emoji are free."
        case .reply: return "Your one reply. Ten words."
        case .edit: return "Edit your comment"
        }
    }

    private var sendLabel: String {
        switch mode {
        case .comment: return "Send comment"
        case .reply: return "Send reply"
        case .edit: return "Save edit"
        }
    }

    private var modeContext: String? {
        switch mode {
        case .comment: return nil
        case .reply(let c): return "Replying to \(social.name(c.authorID))"
        case .edit(let c): return c.isReply ? "Editing your reply" : "Editing your comment"
        }
    }

    // MARK: Actions

    private func startReply(to comment: Comment) {
        mode = .reply(to: comment)
        draft.text = ""
        serverError = nil
        focused = true
    }

    private func startEdit(_ comment: Comment) {
        mode = .edit(comment)
        draft.text = comment.text
        serverError = nil
        focused = true
    }

    private func cancelMode() {
        mode = .comment
        draft.text = ""
        serverError = nil
        focused = false
    }

    private func delete(_ comment: Comment) {
        if case .edit(let c) = mode, c.id == comment.id { cancelMode() }
        run { await social.deleteComment(comment.id) }
    }

    private func run(_ action: @escaping () async -> String?) {
        Task {
            let message = await action()
            withAnimation { rowError = message }
            if message == nil { Haptics.tap() } else { Haptics.warning() }
        }
    }

    private func send() {
        let text = draft.text
        let mode = self.mode
        sending = true
        Task {
            let message: String?
            switch mode {
            case .comment: message = await social.comment(text, on: itemID)
            case .reply(let parent): message = await social.reply(text, to: parent.id)
            case .edit(let c): message = await social.editComment(c.id, text: text)
            }
            sending = false
            if let message {
                withAnimation { serverError = message }
                Haptics.warning()
            } else {
                draft.text = ""
                self.mode = .comment
                focused = false
                Haptics.success()
            }
        }
    }
}

private struct CommentRow: View {
    var comment: Comment
    var isReply = false
    var canReply = false
    var onReply: () -> Void = {}

    var body: some View {
        let social = SocialModel.shared
        let me = social.me?.id
        HStack(alignment: .top, spacing: 10) {
            if isReply {
                Image(systemName: "arrow.turn.down.right")
                    .font(.figtree(.caption))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
            }
            MemberAvatar(memberID: comment.authorID, name: social.name(comment.authorID), size: isReply ? 24 : 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(comment.authorID == me ? "\(social.name(comment.authorID)) (you)" : social.name(comment.authorID))
                        .font(.figtree(.subheadline, .semibold))
                    Text(relativeTime(comment.createdAt)).font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    if comment.isEdited {
                        Text("edited").font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    }
                    if comment.isReported {
                        Image(systemName: "flag.fill").font(.figtree(.caption2)).foregroundStyle(Theme.accentLine)
                            .accessibilityLabel("Reported")
                    }
                }
                Text(comment.text).font(.figtree(isReply ? .callout : .body))
                    .accessibilityIdentifier("comments.text")
                if let me, comment.isReported(by: me) {
                    Text("You reported this.").font(.figtree(.caption)).foregroundStyle(Theme.accentLine)
                }
                if canReply {
                    Button("Reply", action: onReply)
                        .font(.figtree(.caption, .semibold))
                        .buttonStyle(.borderless)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
