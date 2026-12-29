import Foundation

/// Orders the publishing of overlapping reloads (`AppDataModel.reload`): one after another, and only
/// the newest. Without it an older reload, still waiting for the network, could publish a "Not on this
/// week" mark after a newer one had withdrawn it.
///
/// An older reload that is already publishing finishes first, so the newer one sees everything it sent
/// (the publish ledger) and can withdraw it.
@MainActor
final class ReloadQueue {
    private var newest = 0
    private var running: Task<Void, Never>?

    /// A new reload starts; every earlier one is now out of date.
    func begin() -> Int {
        newest += 1
        return newest
    }

    func isNewest(_ token: Int) -> Bool { token == newest }

    /// Runs `publish` once whatever is publishing is done, unless a newer reload started by then.
    /// Returns true when `token` is still the newest afterwards.
    func run(_ token: Int, _ publish: @escaping @MainActor () async -> Void) async -> Bool {
        let before = running
        let task = Task { @MainActor in
            await before?.value
            guard self.isNewest(token) else { return }
            await publish()
        }
        running = task
        await task.value
        return isNewest(token)
    }

    /// Runs `work` in its turn without being a reload: every reload goes on as if it weren't there.
    func add<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let before = running
        let task = Task { @MainActor in
            await before?.value
            return await work()
        }
        running = Task { _ = await task.value }
        return await task.value
    }
}
