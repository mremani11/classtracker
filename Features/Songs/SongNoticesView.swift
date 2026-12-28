import SwiftUI
import ClassDomain

extension View {
    /// On the app's tabs: says that a photo went out without its song, whenever the server's answer comes.
    func saysSongNotices() -> some View { modifier(SaysSongNotices()) }
}

private struct SaysSongNotices: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var camera = PhotoRouter.shared

    private struct Turn: Equatable {
        var posts: [SongNotices.Post]
        var hasCrews: Bool
        var canSay: Bool
    }

    func body(content: Content) -> some View {
        let turn = Turn(posts: SongNotices.shared.posts, hasCrews: !SocialModel.shared.crewChoices.isEmpty,
                        canSay: scenePhase == .active && camera.cameraRequest == nil)
        content.task(id: turn) { await say(turn) }
    }

    private func say(_ turn: Turn) async {
        guard turn.canSay, turn.hasCrews, let post = turn.posts.first else { return }
        // Crews answer one by one: a new answer starts this again, with both. And "Posted to …" may still be up.
        repeat {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
        } while Feedback.shared.message != nil
        let names = SocialModel.shared.crewChoices.filter { post.crewIDs.contains($0.groupID) }.map(\.groupName)
        // None: I've left them since.
        if !names.isEmpty { Feedback.shared.problem(PhotoPosting.doneWithoutSong(names)) }
        SongNotices.shared.said(post)
    }
}
