import Foundation
import UserNotifications

/// Pre-scheduled local notifications, 10 minutes into each class, cancelled when an arrival is logged.
/// iOS delivers these even if the app was swiped away or never woke, so they are the layer of last resort.
///
/// iOS keeps at most 64 pending local notifications per app, so only the next 7 days are scheduled,
/// and the list is topped up on every wake.
enum BackupReminders {
    static let category = "CLASS_BACKUP"
    static let hereAction = "IM_HERE"
    static let offset: TimeInterval = 10 * 60

    static func registerCategory() {
        let here = UNNotificationAction(identifier: hereAction, title: "I'm here", options: [.foreground])
        let cat = UNNotificationCategory(identifier: category, actions: [here], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([cat])
    }

    static func identifier(for occ: ClassOccurrence) -> String { "backup:\(occ.id)" }

    static func rescheduleWeek(schedule: Schedule, now: Date = .now) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix("backup:") }
            center.removePendingNotificationRequests(withIdentifiers: old)

            let logged = VisitStore.all()
            for occ in schedule.occurrences(from: now, days: 7) {
                let fire = occ.start.addingTimeInterval(offset)
                guard fire > now, logged[occ.id]?.arrival == nil else { continue }

                let content = UNMutableNotificationContent()
                content.title = "Not seeing you in \(occ.meeting.className)"
                content.body = "Tap if you're here and I'll check you in."
                content.sound = .default
                content.categoryIdentifier = category
                content.userInfo = ["occurrenceID": occ.id]
                // Breaks through Focus if the Time Sensitive entitlement is present; otherwise iOS
                // treats it as a normal notification. Test whether free signing keeps the entitlement.
                content.interruptionLevel = .timeSensitive

                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                center.add(UNNotificationRequest(identifier: identifier(for: occ), content: content, trigger: trigger))
            }
        }
    }

    static func cancel(for occ: ClassOccurrence) {
        let id = identifier(for: occ)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Immediate alert (health problems, swipe-away warning).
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
