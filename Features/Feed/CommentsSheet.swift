import SwiftUI
import ClassDomain
import ClassSync

/// The comment thread of one feed item: 10 words max (emoji free, no links), delete your own,
/// report any. The counter and the rule error update as you type.
struct CommentsSheet: View {
    let itemID: String
    var focusComposer = false

    @Environment(\.dismiss) private var dismiss
    @State private var draft = CommentDraft()
    @State private var serverError: String?
    @State private var rowError: String?
    @State private var sending = false
    @FocusState private var focused: Bool

    private var social: SocialModel { SocialModel.shared }
    private var entry: FeedEntry? { social.feed(at: .now).first { $0.id == itemID } }

    var body: some View {
        NavigationStack {
            List {
                if let entry {
                    if entry.comments.isEmpty {
                        Text("No comments yet. Ten words. Make them count.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(entry.comments) { comment in
                        CommentRow(comment: comment)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) { actions(for: comment) }
                            .contextMenu { actions(for: comment) }
                    }
                    if let rowError {
                        InlineError(message: rowError)
                    }
                } else {
                    Text("That post is gone: the feed clears every Monday.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { if focusComposer { focused = true } }
    }

    @ViewBuilder
    private func actions(for comment: Comment) -> some View {
        if comment.authorID == social.me?.id {
            Button(role: .destructive) { run { await social.deleteComment(comment.id) } } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        if let me = social.me?.id, !comment.isReported(by: me) {
            Button { run { await social.reportComment(comment.id) } } label: {
                Label("Report", systemImage: "flag")
            }
            .tint(.orange)
        }
    }

    private func run(_ action: @escaping () async -> String?) {
        Task {
            let message = await action()
            withAnimation { rowError = message }
            if message == nil { Haptics.tap() } else { Haptics.warning() }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ten words max. Emoji are free.", text: $draft.text, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text(draft.counterText)
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(draft.isOverLimit ? Color.red : Color.secondary)
                    .padding(.bottom, 10)
                    .accessibilityLabel("\(draft.wordCount) of \(draft.limit) words")
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .disabled(!draft.canSend || sending || entry == nil)
                .accessibilityLabel("Send comment")
            }
            InlineError(message: serverError ?? draft.inlineMessage)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
        .onChange(of: draft.text) { _, _ in serverError = nil }
    }

    private func send() {
        let text = draft.text
        sending = true
        Task {
            let message = await social.comment(text, on: itemID)
            sending = false
            if let message {
                withAnimation { serverError = message }
                Haptics.warning()
            } else {
                draft.text = ""
                Haptics.success()
            }
        }
    }
}

private struct CommentRow: View {
    var comment: Comment

    var body: some View {
        let social = SocialModel.shared
        let me = social.me?.id
        HStack(alignment: .top, spacing: 10) {
            MemberAvatar(memberID: comment.authorID, name: social.name(comment.authorID), size: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(comment.authorID == me ? "\(social.name(comment.authorID)) (you)" : social.name(comment.authorID))
                        .font(.subheadline.weight(.semibold))
                    Text(relativeTime(comment.createdAt)).font(.caption).foregroundStyle(.secondary)
                    if comment.isReported {
                        Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.orange)
                            .accessibilityLabel("Reported")
                    }
                }
                Text(comment.text).font(.body)
                if let me, comment.isReported(by: me) {
                    Text("You reported this.").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
