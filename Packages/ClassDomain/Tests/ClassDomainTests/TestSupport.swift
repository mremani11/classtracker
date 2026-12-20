import Foundation
import ClassDomain

func makeCalendar(_ identifier: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: identifier)!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

let newYork = makeCalendar("America/New_York")
let amsterdam = makeCalendar("Europe/Amsterdam")

/// A local wall-clock time in `calendar` (New York by default).
func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
        _ calendar: Calendar = newYork) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

extension Date {
    func adding(minutes: Double) -> Date { addingTimeInterval(minutes * 60) }
    func adding(hours: Double) -> Date { addingTimeInterval(hours * 3600) }
}

/// A summary with sensible defaults: a 50-minute Bio class, verified.
func session(
    _ start: Date,
    minutes scheduled: Int = 50,
    present: Int = 50,
    status: SessionStatus = .verified,
    member: String = "me",
    classID: String = "bio",
    isTest: Bool = false,
    isCancelled: Bool = false,
    photoID: String? = nil,
    note: String? = nil
) -> SessionSummary {
    SessionSummary(
        id: "\(classID):\(Int(start.timeIntervalSince1970)):\(UUID().uuidString)",
        memberID: member, classID: classID, classLabel: classID.uppercased(),
        scheduledStart: start, scheduledEnd: start.adding(minutes: Double(scheduled)),
        minutesPresent: present, status: status, isTest: isTest, isCancelled: isCancelled,
        photoID: photoID, resolutionNote: note)
}

/// Far enough in the future that no Unverified session is pending.
let later = at(2030, 1, 1)
