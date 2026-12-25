import Foundation
import ClassDomain
import ClassSync

/// What the joining screens ask of the Crews' server. The phone's own (`live`), or a stand-in for the
/// pictures of every screen. **`CrewActions.make` is the one place that decides** (like `CameraSources`).
@MainActor
struct CrewActions {
    static var make: @MainActor () -> CrewActions = { .live }

    /// False: this build has no Firebase settings, so there is nothing to join.
    var isConnected: Bool
    var myID: @MainActor () -> String?
    var myName: @MainActor () -> String
    var saveName: @MainActor (String) async throws -> Void
    /// The Crew the code leads to if I'm in it already, nil for one I can join; throws when there is none.
    var find: @MainActor (_ code: String) async throws -> CrewMembership?
    var create: @MainActor (_ name: String) async throws -> CrewMembership
    var join: @MainActor (_ code: String) async throws -> CrewMembership
    /// A Crew whose answer came after the app was closed.
    var finishStarted: @MainActor () async -> CrewMembership?
    var members: @MainActor (_ groupID: String) -> AsyncStream<[Member]>?
    /// The Crew that `finishStarted`, whoever called it, found since the last `create`.
    var finished: @MainActor () -> CrewMembership? = { nil }
    /// Gives a Crew I made another name, here and on the server.
    var rename: @MainActor (_ crew: CrewMembership, _ name: String) -> CrewMembership = { crew, name in
        CrewMembership(groupID: crew.groupID, groupName: name, inviteCode: crew.inviteCode)
    }
    /// The Crew of mine that goes by this name already, other than `groupID`.
    var named: @MainActor (_ name: String, _ besides: String?) -> CrewMembership? = { _, _ in nil }
    /// Puts one of my Crews on screen.
    var show: @MainActor (_ crew: CrewMembership) -> Void = { _ in }

    static var live: CrewActions { of(.shared) }

    static func of(_ provider: SyncProvider) -> CrewActions {
        CrewActions(isConnected: provider.isFirebaseConfigured,
                           myID: { FirebaseIdentity.currentUID },
                           myName: { provider.displayName },
                           saveName: { try await provider.saveDisplayName($0) },
                           find: { try await provider.crewIAmIn(code: $0) },
                           create: { try await provider.create(groupName: $0) },
                           join: { try await provider.join(code: $0) },
                           finishStarted: { await provider.finishStartedCrew() },
                           members: { provider.observeMembers(of: $0) },
                           finished: { provider.finishedCrew },
                           rename: { provider.rename($0, to: $1) },
                           named: { provider.crews.named($0, besides: $1) },
                           show: { provider.select($0.groupID) })
    }
}
