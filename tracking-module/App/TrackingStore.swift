import Foundation

/// Shared App Group so the app, the widget and (phase 2) the location push extension
/// read and write the same files. Change this to your own group id.
enum AppGroup {
    static let id = "group.com.example.classtracker"

    static var containerURL: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }
}

/// Append-only diagnostics log (one JSON object per line). This is what the in-app
/// log screen shows and what you export after each test.
enum TrackingLog {
    private static let queue = DispatchQueue(label: "tracking.log")
    private static var url: URL { AppGroup.containerURL.appendingPathComponent("tracking-log.jsonl") }

    static func write(_ event: String, _ fields: [String: Any] = [:]) {
        var entry = fields
        entry["event"] = event
        entry["t"] = ISO8601DateFormatter().string(from: .now)
        queue.async {
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
            var line = data
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line)
                try? handle.close()
            } else {
                try? line.write(to: url, options: .atomic)
            }
        }
    }

    static func exportURL() -> URL { url }
}

/// One stretch of time the app saw you inside a class's place.
struct PresenceInterval: Codable, Hashable {
    var start: Date
    var end: Date
}

/// Live record for a class session while (and after) it is watched.
struct VisitRecord: Codable, Hashable {
    enum Status: String, Codable {
        case watching        // class in progress, app tracking
        case verified        // arrival and stay seen
        case estimated       // arrival seen, leave never seen; capped at scheduled end
        case lateCheckIn     // app was not running; you tapped the backup reminder
        case unverified      // app knows it was not watching and you did not tap
        case missed          // app was watching and you stayed under half
    }

    var occurrenceID: String
    var meetingID: String
    var scheduledStart: Date
    var scheduledEnd: Date
    var arrival: Date?
    var lastInside: Date?
    var leftAt: Date?
    /// First reading outside the radius, waiting for a second one to confirm leaving.
    var outsideSince: Date?
    var intervals: [PresenceInterval] = []
    var checkInTappedAt: Date?
    var usedSimulatedLocation = false
    var status: Status = .watching

    var minutesPresent: Int {
        let lower = scheduledStart.addingTimeInterval(-10 * 60), upper = scheduledEnd.addingTimeInterval(5 * 60)
        let seconds = intervals.reduce(0.0) { total, i in
            let s = max(i.start, lower), e = min(i.end, upper)
            return total + max(0, e.timeIntervalSince(s))
        }
        return Int(seconds / 60)
    }

    var classMinutes: Int { Int(scheduledEnd.timeIntervalSince(scheduledStart) / 60) }
    var attended: Bool { minutesPresent * 2 >= classMinutes }
}

/// Persists visit records and the app's own "I was alive" heartbeat so gaps can be detected.
enum VisitStore {
    private static let visitsKey = "visits.v1"
    private static let heartbeatKey = "heartbeat.v1"

    static func all() -> [String: VisitRecord] {
        guard let data = AppGroup.defaults.data(forKey: visitsKey),
              let decoded = try? JSONDecoder().decode([String: VisitRecord].self, from: data) else { return [:] }
        return decoded
    }

    static func get(_ id: String) -> VisitRecord? { all()[id] }

    static func put(_ record: VisitRecord) {
        var records = all()
        records[record.occurrenceID] = record
        if let data = try? JSONEncoder().encode(records) { AppGroup.defaults.set(data, forKey: visitsKey) }
    }

    /// Called on every wake and every 5 minutes while tracking.
    static func heartbeat(_ date: Date = .now) {
        var beats = AppGroup.defaults.array(forKey: heartbeatKey) as? [Double] ?? []
        beats.append(date.timeIntervalSince1970)
        if beats.count > 2_000 { beats.removeFirst(beats.count - 2_000) }
        AppGroup.defaults.set(beats, forKey: heartbeatKey)
    }

    static func lastHeartbeat() -> Date? {
        (AppGroup.defaults.array(forKey: heartbeatKey) as? [Double])?.last.map(Date.init(timeIntervalSince1970:))
    }

    /// True if the app logged at least one heartbeat during the window.
    static func wasAlive(between start: Date, and end: Date) -> Bool {
        let beats = AppGroup.defaults.array(forKey: heartbeatKey) as? [Double] ?? []
        return beats.contains { $0 >= start.timeIntervalSince1970 && $0 <= end.timeIntervalSince1970 }
    }
}
