import Foundation
import Observation

/// Getting into the phone's calendars: iOS's question, its answer, and what "Your calendars" shows until then.
/// It doesn't know EventKit, so all of it is tested.
///
/// The answer to the question isn't enough. It can say "allowed" while the status still says "not asked", and
/// it can fail to come at all. So the page believes whichever says it first, the answer or the status, keeps
/// looking at the status while it waits, and after a while offers to try again.
@MainActor
@Observable
final class CalendarPermission {
    enum Status { case notAsked, allowed, refused }

    enum Page: Equatable {
        /// `isSlow`: nothing came for a while.
        case waiting(isSlow: Bool)
        case allowed
        case refused
    }

    private(set) var page = Page.waiting(isSlow: false)

    @ObservationIgnored private let status: () -> Status
    @ObservationIgnored private let ask: () async throws -> Bool
    @ObservationIgnored private let every: Duration
    @ObservationIgnored private let slowAfter: Duration
    /// Goes up with every try: an answer to an earlier one only counts when it's a yes.
    @ObservationIgnored private var attempt = 0

    /// - Parameters:
    ///   - status: what iOS says now.
    ///   - ask: iOS's question; true = allowed.
    ///   - every: how often to look at the status while waiting.
    ///   - slowAfter: when to offer another try.
    init(status: @escaping () -> Status, ask: @escaping () async throws -> Bool, every: Duration = .milliseconds(500),
         slowAfter: Duration = .seconds(8)) {
        self.status = status
        self.ask = ask
        self.every = every
        self.slowAfter = slowAfter
        look()
    }

    /// Asks if needed and waits until it's known. Also "Try again". Ends early when its task is cancelled; the
    /// answer still counts then.
    func find() async {
        look()
        guard isWaiting else { return }
        attempt += 1
        let mine = attempt
        page = .waiting(isSlow: false)
        Task {
            let allowed = try? await ask()
            if allowed == true { page = .allowed } else if mine == attempt { answeredWithoutAYes() }
        }
        let clock = ContinuousClock(), start = clock.now
        while isWaiting, mine == attempt, !Task.isCancelled {
            try? await Task.sleep(for: every)
            look()
            if page == .waiting(isSlow: false), clock.now - start >= slowAfter { page = .waiting(isSlow: true) }
        }
    }

    /// Looks at the status: while waiting, and when the app comes back from the iPhone's Settings.
    func look() {
        switch status() {
        case .allowed: page = .allowed
        case .refused: page = .refused
        case .notAsked: break
        }
    }

    private var isWaiting: Bool { if case .waiting = page { true } else { false } }

    /// "No", or iOS couldn't ask: then the status doesn't change and only another try helps.
    private func answeredWithoutAYes() {
        look()
        if isWaiting { page = .waiting(isSlow: true) }
    }
}
