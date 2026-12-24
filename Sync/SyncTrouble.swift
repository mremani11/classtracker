import Foundation
import ClassDomain
import ClassSync

/// The one place where an error from the server, Firebase or the system becomes something to show. The whole
/// error goes to the log on this phone; the latest problem's code is kept for Debug settings.
enum SyncTrouble {
    static let key = "sync.lastProblem"

    struct Last: Codable, Equatable {
        /// What was being done: "create", "comment".
        var what: String
        var problem: SyncProblem
        var date: Date
    }

    /// Our own errors, which have plain words already, stay as they are. All others become a `SyncProblem`.
    static func explain(_ error: Error, what: String, defaults: UserDefaults = .standard, now: Date = .now) -> Error {
        switch error {
        case is SyncProblem, is CircleError, is CrewError, is SnapshotHubError, is FirebaseSyncError,
             is SocialError, is SyncError, is CommentValidationError:
            return error
        default:
            let e = error as NSError
            // The description also has what's inside: FirebaseAuth hides the server's word in an underlying error.
            let problem = SyncProblem(domain: e.domain, code: e.code, details: String(describing: e))
            TrackingLog.write("sync.problem", ["what": what, "kind": problem.kind.rawValue, "code": problem.code, "err": "\(e)"])
            if let data = try? JSONEncoder().encode(Last(what: what, problem: problem, date: now)) { defaults.set(data, forKey: key) }
            return problem
        }
    }

    /// The sentence to show.
    static func message(for error: Error, what: String, defaults: UserDefaults = .standard) -> String {
        let explained = explain(error, what: what, defaults: defaults)
        return (explained as? LocalizedError)?.errorDescription ?? SocialErrorText.message(for: explained)
    }

    /// Whether doing the same again can help. Not when the code is wrong or I'm in too many Crews.
    static func canTryAgain(after error: Error) -> Bool {
        switch error {
        case let e as CircleError: return e == .noAnswer || e == .couldNotPickCode
        case is CrewError, is SocialError, is SyncError, is CommentValidationError, is FirebaseSyncError: return false
        default: return true
        }
    }

    static func last(in defaults: UserDefaults = .standard) -> Last? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Last.self, from: $0) }
    }
}

/// Signing in, once at a time: two things that need it at the same moment get the same new person, not two.
/// Nothing of a try that failed is kept, so the next one asks the server afresh.
actor SignIn {
    private let current: @Sendable () -> String?
    private let signIn: @Sendable () async throws -> String
    private var running: Task<String, Error>?

    init(current: @escaping @Sendable () -> String?, signIn: @escaping @Sendable () async throws -> String) {
        self.current = current
        self.signIn = signIn
    }

    func uid() async throws -> String {
        if let uid = current() { return uid }
        if let running { return try await running.value }
        let task = Task { () async throws -> String in
            defer { running = nil }
            return try await signIn()
        }
        running = task
        return try await task.value
    }
}
