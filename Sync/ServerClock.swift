import Foundation

/// What time it is at Google, whose servers have our data, because a phone's own clock can be set to anything. Asked
/// once per run, then counted on from there: an empty request to the server Firestore already uses, with nothing of
/// mine in it, that costs no reads.
actor ServerClock {
    static let shared = ServerClock()

    private let ask: @Sendable () async -> Date?
    /// After no answer it isn't asked again for this long: every Crew wants to know, one after another.
    private let pause: Duration
    private var failed: ContinuousClock.Instant?
    private var known: (date: Date, at: ContinuousClock.Instant)?
    private var asking: Task<Date?, Never>?

    init(pause: Duration = .seconds(30), ask: @escaping @Sendable () async -> Date? = { await ServerClock.fromGoogle() }) {
        self.pause = pause
        self.ask = ask
    }

    /// Nil: nobody knows, for example offline.
    func now() async -> Date? {
        if known == nil {
            if let failed, failed.duration(to: .now) < pause { return nil }
            let ask = self.ask
            let task = asking ?? Task { await ask() }
            asking = task
            let date = await task.value
            asking = nil
            if let date {
                if known == nil { known = (date, .now) }
            } else {
                failed = .now
            }
        }
        guard let known else { return nil }
        // Goes on while the phone sleeps, and doesn't change with its clock.
        let passed = known.at.duration(to: .now).components
        return known.date.addingTimeInterval(TimeInterval(passed.seconds) + TimeInterval(passed.attoseconds) / 1e18)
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
