import Foundation

/// What time it is at Google, whose servers have our data, because a phone's own clock can be set to anything. Asked
/// once per run, then counted on from there: an empty request to the server Firestore already uses, with nothing of
/// mine in it, that costs no reads.
actor ServerClock {
    static let shared = ServerClock()

    private let ask: @Sendable () async -> Date?
    private let instant: @Sendable () -> ContinuousClock.Instant
    private var known: (date: Date, at: ContinuousClock.Instant)?
    private var asking: Task<Answer, Never>?

    private enum Answer {
        case date(Date, at: ContinuousClock.Instant)
        case nothing
        /// It took so long that the app must have been frozen meanwhile: the time may be long past.
        case late
    }
    static let longestAnswer: Duration = .seconds(10)

    init(instant: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
         ask: @escaping @Sendable () async -> Date? = { await ServerClock.fromGoogle() }) {
        self.instant = instant
        self.ask = ask
    }

    /// Nil: nobody knows, for example offline.
    func now() async -> Date? {
        var tries = 0
        while known == nil, tries < 2 {
            tries += 1
            let isMine = asking == nil
            let task = asking ?? question()
            asking = task
            let answer = await task.value
            if asking == task { asking = nil }
            switch answer {
            case .date(let date, let at): if known == nil { known = (date, at) }
            case .late: break
            // Somebody else's may have begun before the connection came back.
            case .nothing: if isMine { return nil }
            }
        }
        guard let known else { return nil }
        // Goes on while the phone sleeps, and doesn't change with its clock.
        let passed = known.at.duration(to: instant()).components
        return known.date.addingTimeInterval(TimeInterval(passed.seconds) + TimeInterval(passed.attoseconds) / 1e18)
    }

    private func question() -> Task<Answer, Never> {
        Task { [ask, instant] in
            let start = instant()
            let date = await ask()
            let end = instant()
            guard start.duration(to: end) <= Self.longestAnswer else { return .late }
            return date.map { Answer.date($0, at: end) } ?? .nothing
        }
    }

    private static func fromGoogle() async -> Date? {
        guard let url = URL(string: "https://firestore.googleapis.com/") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, answer) = try? await session.data(for: request) else { return nil }
        return (answer as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date").flatMap(date(fromHeader:))
    }

    /// "Tue, 29 Dec 2026 00:28:27 GMT".
    static func date(fromHeader text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return format.date(from: text)
    }
}
