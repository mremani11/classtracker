import Foundation
import UserNotifications

/// The random in-class photo nudge ("Photo time"), handoff section 2: a random time inside each class,
/// only if arrival was logged, no countdown.
///
/// Why it is not a pre-scheduled local notification: iOS keeps at most 64 pending notifications (the
/// backup reminders already use them), and a scheduled one would fire even if you never arrived.
/// Instead the time is picked deterministically per occurrence (seeded by its id, so it survives
/// relaunches and never needs storing), and the tracking engine, which is awake with continuous
/// location during class, posts it on the first reading/sample at or after that time
/// (hook in `TrackingEngine.handle(location:for:)` → `PhotoNudgeService.evaluate`).
enum PhotoNudge {
    /// Nudge window inside the class: from 5 minutes after start to 10 minutes before end.
    static let afterStart: TimeInterval = 5 * 60
    static let beforeEnd: TimeInterval = 10 * 60

    enum Reason: String, Equatable {
        case alreadySent, noArrival, leftClass, hasPhoto, classOver
    }

    enum Decision: Equatable {
        case wait(until: Date)
        case post
        case skip(Reason)
    }

    /// Where the nudge may fall. Classes too short for the window (under 15 min) use their midpoint.
    static func window(for occ: ClassOccurrence) -> DateInterval {
        let lower = occ.start.addingTimeInterval(afterStart)
        let upper = occ.end.addingTimeInterval(-beforeEnd)
        if upper > lower { return DateInterval(start: lower, end: upper) }
        return DateInterval(start: occ.halfwayPoint, duration: 0)
    }

    /// The nudge time for this occurrence: same id, same time, on every launch.
    static func time(for occ: ClassOccurrence) -> Date {
        let w = window(for: occ)
        let span = UInt64(max(0, w.duration.rounded(.down)))
        let offset = mix(fnv1a(occ.id)) % (span + 1)
        return w.start.addingTimeInterval(TimeInterval(offset))
    }

    static func decide(occurrence occ: ClassOccurrence, record: VisitRecord?, hasPhoto: Bool,
                       alreadySent: Bool, now: Date) -> Decision {
        let at = time(for: occ)
        if now < at { return .wait(until: at) }
        if now > occ.end { return .skip(.classOver) }
        if alreadySent { return .skip(.alreadySent) }
        guard let record, record.arrival != nil else { return .skip(.noArrival) }
        if record.leftAt != nil { return .skip(.leftClass) }
        if hasPhoto { return .skip(.hasPhoto) }
        return .post
    }

    /// FNV-1a 64-bit. Stable across launches, unlike `String.hashValue` (randomly seeded per process).
    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// SplitMix64 finaliser: spreads similar ids (same meeting, next day) across the window.
    static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9e37_79b9_7f4a_7c15
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// Posts the nudge and remembers that it was sent (at most once per occurrence).
@MainActor
enum PhotoNudgeService {
    private static let sentKey = "photoNudge.sent.v1"
    private static let maxRemembered = 500
    /// Log "planned"/"skipped" once per occurrence and reason per launch, not on every reading.
    private static var logged = Set<String>()

    static func wasSent(_ occurrenceID: String) -> Bool {
        (AppGroup.defaults.stringArray(forKey: sentKey) ?? []).contains(occurrenceID)
    }

    private static func markSent(_ occurrenceID: String) {
        var ids = AppGroup.defaults.stringArray(forKey: sentKey) ?? []
        ids.append(occurrenceID)
        if ids.count > maxRemembered { ids.removeFirst(ids.count - maxRemembered) }
        AppGroup.defaults.set(ids, forKey: sentKey)
    }

    /// Called by the engine after every in-class reading/sample has updated the visit record.
    static func evaluate(occurrence occ: ClassOccurrence, record: VisitRecord, now: Date = .now) {
        let decision = PhotoNudge.decide(occurrence: occ, record: record,
                                         hasPhoto: PhotoStore.shared.hasPhoto(occurrenceID: occ.id),
                                         alreadySent: wasSent(occ.id), now: now)
        switch decision {
        case .wait(let at):
            logOnce("\(occ.id):planned", ["action": "planned", "class": occ.meeting.className,
                                          "at": ISO8601DateFormatter().string(from: at)])
        case .skip(let reason):
            logOnce("\(occ.id):\(reason.rawValue)", ["action": "skipped", "class": occ.meeting.className,
                                                     "reason": reason.rawValue])
        case .post:
            markSent(occ.id)
            PhotoNudgeNotification.post(for: occ)
            TrackingLog.write("photo_nudge", ["action": "posted", "class": occ.meeting.className,
                                              "occurrence": occ.id])
        }
    }

    private static func logOnce(_ key: String, _ fields: [String: Any]) {
        guard logged.insert(key).inserted else { return }
        TrackingLog.write("photo_nudge", fields)
    }
}

/// The nudge notification. Sibling of `BackupReminders.postNow`, plus the occurrence in `userInfo` so a
/// tap opens the camera for that class (AppDelegate → `PhotoRouter`). Uses its own userInfo key, so the
/// backup reminder's tap handling (`occurrenceID` → Late check-in) never sees it.
enum PhotoNudgeNotification {
    static let occurrenceKey = "photoNudgeOccurrenceID"

    static func identifier(for occurrenceID: String) -> String { "photonudge:\(occurrenceID)" }

    static func post(for occ: ClassOccurrence) {
        let content = UNMutableNotificationContent()
        content.title = "Photo time 📸"
        content.body = "Snap a check-in photo in \(occ.meeting.className)."
        content.sound = .default
        content.userInfo = [occurrenceKey: occ.id]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier(for: occ.id), content: content, trigger: trigger))
    }

    /// Clears a delivered nudge once its photo is taken.
    static func clear(occurrenceID: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier(for: occurrenceID)])
    }
}
