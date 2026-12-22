import Foundation
import UserNotifications

/// The class-start reminder (docs/PRODUCT.md, "Notifications"): at the start of every class,
/// "BIO 201 is on · Take a photo so it counts". Tapping it opens the camera for that class
/// (AppDelegate → `PhotoRouter`). It replaced the 10-minute backup reminder with its "I'm here"
/// button and the random in-class photo nudge. Nothing is ever sent after a miss.
///
/// Local notifications, pre-scheduled so they arrive even if the app was swiped away. iOS keeps at
/// most 64 pending per app, so only the next `daysAhead` days are scheduled, at most `limit` of them
/// (room left for the immediate alerts below), and the list is topped up on every launch, every
/// app open and every timetable save.
enum ClassReminders {
    static let identifierPrefix = "classstart:"
    /// Identifier prefixes of the reminders this replaced, cleared when rescheduling.
    static let legacyPrefixes = ["backup:"]
    /// `userInfo` key holding the occurrence id.
    static let occurrenceKey = "classReminderOccurrenceID"
    /// `userInfo` keys of the old backup reminder and photo nudge: a delivered one tapped after the
    /// update still opens the camera (and nothing else).
    static let legacyOccurrenceKeys = ["occurrenceID", "photoNudgeOccurrenceID"]
    static let daysAhead = 7
    /// Under iOS's 64 pending notifications, with room for health and swipe-away alerts.
    static let limit = 60

    static func identifier(for occurrenceID: String) -> String { identifierPrefix + occurrenceID }

    static func title(for occ: ClassOccurrence) -> String { "\(occ.meeting.className) is on" }
    static let body = "Take a photo so it counts"

    /// Which classes get a reminder (pure): those starting after `now` with no photo yet, soonest
    /// first, at most `limit`.
    static func plan(_ occurrences: [ClassOccurrence], now: Date, photographed: Set<String>,
                     limit: Int = ClassReminders.limit) -> [ClassOccurrence] {
        let upcoming = occurrences
            .filter { $0.start > now && !photographed.contains($0.id) }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        return Array(upcoming.prefix(max(0, limit)))
    }

    /// The occurrence a tapped reminder is for (also the old backup reminder and photo nudge).
    static func occurrenceID(from userInfo: [AnyHashable: Any]) -> String? {
        for key in [occurrenceKey] + legacyOccurrenceKeys {
            if let id = userInfo[key] as? String { return id }
        }
        return nil
    }

    /// No actions any more: this also clears the old "I'm here" category.
    static func registerCategories() {
        UNUserNotificationCenter.current().setNotificationCategories([])
    }

    /// Replaces every pending class reminder with the plan for the next `daysAhead` days.
    @MainActor
    static func reschedule(schedule: Schedule, now: Date = .now) {
        let photographed = Set(PhotoStore.shared.library.photos.map(\.occurrenceID))
        let planned = plan(schedule.occurrences(from: now, days: daysAhead), now: now, photographed: photographed)
        let requests = planned.map(request(for:))
        let prefixes = [identifierPrefix] + legacyPrefixes
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for request in requests { center.add(request) }
        }
        TrackingLog.write("class_reminders", ["scheduled": requests.count])
    }

    static func request(for occ: ClassOccurrence) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title(for: occ)
        content.body = body
        content.sound = .default
        content.userInfo = [occurrenceKey: occ.id]
        // Breaks through Focus if the Time Sensitive entitlement is present; otherwise iOS treats
        // it as a normal notification.
        content.interruptionLevel = .timeSensitive
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: occ.start)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier(for: occ.id), content: content, trigger: trigger)
    }

    /// A photo was taken for this class: its reminder is no longer needed.
    static func clear(occurrenceID: String) {
        let id = identifier(for: occurrenceID)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Immediate alert (location health problems, signing expiry, swipe-away warning).
    static func postNow(title: String, body: String, id: String = UUID().uuidString) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
