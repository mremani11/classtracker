import Foundation
import ClassDomain

/// Shared App Group so the app, the widget and (phase 2) the location push extension
/// read and write the same files. Must match the App Group in project.yml.
enum AppGroup {
    static let id = "group.com.classtracker.app"

    /// False when the signing tool dropped or renamed the group (e.g. SideStore); storage then
    /// falls back to the app's own Application Support folder.
    static var isAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil
    }

    static var containerURL: URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
            return group
        }
        // Application Support does not exist on a fresh install: create it, or every write fails.
        let local = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        return local
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }
}

/// Reads JSON saved in the defaults. Data that is there but makes no sense is copied to `<key>.unreadable`
/// first: whoever reads it goes on as if there were nothing, and the next save replaces it.
enum SavedJSON {
    static func read<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        if let value = try? JSONDecoder().decode(type, from: data) { return value }
        setAside(data, key: key, in: defaults)
        return nil
    }

    /// Something is saved, and it makes no sense: not the same as nothing.
    static func isUnreadable<T: Decodable>(_ type: T.Type, key: String, in defaults: UserDefaults) -> Bool {
        defaults.data(forKey: key).map { (try? JSONDecoder().decode(type, from: $0)) == nil } ?? false
    }

    /// Up to when what was saved here is lost: when it was first found unreadable, also after something new was
    /// saved in its place. Nil: nothing ever was. See `LostResults`.
    static func lostUntil<T: Decodable>(_ type: T.Type, key: String, in defaults: UserDefaults, now: Date = .now) -> Date? {
        if isUnreadable(type, key: key, in: defaults), let data = defaults.data(forKey: key) { setAside(data, key: key, in: defaults, now: now) }
        guard defaults.array(forKey: key + ".unreadable")?.isEmpty == false else { return nil }
        if let time = defaults.object(forKey: key + ".lostUntil") as? Double { return Date(timeIntervalSince1970: time) }
        // Set aside by a version that didn't say when.
        defaults.set(now.timeIntervalSince1970, forKey: key + ".lostUntil")
        return now
    }

    /// Keeps a copy of what can't be read, once.
    static func setAside(_ data: Data, key: String, in defaults: UserDefaults, now: Date = .now) {
        let copies = key + ".unreadable"
        var kept = defaults.array(forKey: copies) as? [Data] ?? []
        if !kept.contains(data) {
            kept.append(data)
            defaults.set(kept, forKey: copies)
            defaults.set(now.timeIntervalSince1970, forKey: key + ".lostUntil")
            TrackingLog.write("saved.set_aside", ["key": key, "bytes": data.count])
        }
    }
}

/// Append-only diagnostics log (one JSON object per line). This is what the in-app
/// log screen shows and what you export after each test. Never a coordinate or a place in it (`LogPrivacy`).
enum TrackingLog {
    private static let queue = DispatchQueue(label: "tracking.log")
    /// The log is cut back to its newest half when it gets this big, so it never fills the phone.
    static let maxBytes = 4_000_000
    private static var url: URL { AppGroup.containerURL.appendingPathComponent("tracking-log.jsonl") }

    static func write(_ event: String, _ fields: [String: Any] = [:]) {
        var entry = LogPrivacy.cleaned(fields)
        entry["event"] = event
        entry["t"] = ISO8601DateFormatter().string(from: .now)
        queue.async {
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
            var line = data
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: url) {
                let size = handle.seekToEndOfFile()
                handle.write(line)
                try? handle.close()
                if size > UInt64(maxBytes), let all = try? Data(contentsOf: url) {
                    try? newest(of: all, bytes: maxBytes / 2).write(to: url, options: .atomic)
                }
            } else {
                try? line.write(to: url, options: .atomic)
            }
        }
    }

    /// The last whole lines of `log`, at most `bytes` of them.
    static func newest(of log: Data, bytes: Int) -> Data {
        guard log.count > bytes else { return log }
        let tail = log.suffix(bytes)
        guard let firstBreak = tail.firstIndex(of: 0x0A) else { return Data() }
        return Data(tail[tail.index(after: firstBreak)...])
    }

    /// Location was turned off: what came from it goes.
    static func removeLocation() {
        queue.async { _ = removeLocation(at: url) }
    }

    static let cleanedKey = "trackingLog.withoutPlaces.v1"

    /// Once after updating: older versions wrote coordinates and places in the log. Asked at every launch and
    /// tried again while the log can't be read.
    static func removeOldPlaces() {
        guard !AppGroup.defaults.bool(forKey: cleanedKey) else { return }
        queue.async {
            if removeLocation(at: url) { AppGroup.defaults.set(true, forKey: cleanedKey) }
        }
    }

    /// True: nothing from location is left in that file.
    static func removeLocation(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard let log = try? Data(contentsOf: url) else { return false }
        let kept = LogPrivacy.withoutLocation(log)
        guard kept.count != log.count else { return true }
        return (try? kept.write(to: url, options: .atomic)) != nil
    }

    static func exportURL() -> URL { url }

    /// Every line written so far (waits for pending writes, so the newest line is included).
    static func readAll() -> String {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Test build only: empties the log.
    static func clear() {
        queue.sync {
            try? FileManager.default.removeItem(at: url)
        }
    }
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
        case estimated       // before 28 December 2026: arrival seen, leave never seen, taken as there until the end
        case lateCheckIn     // app was not running; you tapped the old backup reminder (kept for saved records)
        case unverified      // no result from location: "Unsure" on screen, asks "Were you there?"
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
    /// The class had started when its "Not on this week" mark was undone, or when it was added to the
    /// timetable: the minutes before weren't measured, so it never ends Missed (`LocationVerdict`).
    /// Optional so saved records still decode.
    var partUnwatched: Bool?
    /// When readings came in. Nil: none did, or a record from before this was kept.
    var coverage: ReadingCoverage?

    /// The same calculation as the score's: time seen twice counts once.
    var minutesPresent: Int {
        Attendance.minutesPresent(intervals: intervals.map { ClassDomain.PresenceInterval(start: $0.start, end: $0.end) },
                                  scheduledStart: scheduledStart, scheduledEnd: scheduledEnd)
    }

    var classMinutes: Int { Int((scheduledEnd.timeIntervalSince(scheduledStart) / 60).rounded()) }
    var attended: Bool { Attendance.isAttended(minutesPresent: minutesPresent, scheduledMinutes: classMinutes) }
}

/// Persists visit records and the app's own "I was alive" heartbeat so gaps can be detected.
enum VisitStore {
    static let visitsKey = "visits.v1"
    private static let heartbeatKey = "heartbeat.v1"

    static func all() -> [String: VisitRecord] {
        SavedJSON.read([String: VisitRecord].self, key: visitsKey, from: AppGroup.defaults) ?? [:]
    }

    static func get(_ id: String) -> VisitRecord? { all()[id] }

    static func put(_ record: VisitRecord) {
        var records = all()
        records[record.occurrenceID] = record
        if let data = try? JSONEncoder().encode(records) { AppGroup.defaults.set(data, forKey: visitsKey) }
    }

    /// Writes several records in one go (the backfill after a long gap).
    static func putAll(_ batch: [VisitRecord]) {
        guard !batch.isEmpty else { return }
        var records = all()
        for record in batch { records[record.occurrenceID] = record }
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
