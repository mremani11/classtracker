import Foundation

/// Keeps the reactions and comments of the Crews being looked at loaded, from the first photo of a Crew
/// until the screen closes. Letting go and attaching again on every step would read them all again.
@MainActor
final class ConversationHolder {
    private var tasks: [String: Task<Void, Never>] = [:]
    private let follow: @MainActor (String) async -> Void

    init(follow: @escaping @MainActor (String) async -> Void = { await SocialModel.shared.followConversations(in: $0) }) {
        self.follow = follow
    }

    deinit { tasks.values.forEach { $0.cancel() } }

    /// Does nothing for a Crew that's already held.
    func hold(_ crewID: String?) {
        guard let crewID, tasks[crewID] == nil else { return }
        let follow = self.follow
        tasks[crewID] = Task { await follow(crewID) }
    }

    func releaseAll() {
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
    }
}
