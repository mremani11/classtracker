import Foundation

/// A class's times are clock times: "9:00" is 9:00 on the clock, also on the day the clocks change, when
/// 9:00 is 8 or 10 hours after midnight.
public enum ClassTime {
    /// The class on `day`, from its minutes on the clock. An end of 1440 or more is on the next day.
    ///
    /// On the night the clocks change:
    /// - a time that comes twice is the first one;
    /// - a class that starts at a time that's skipped starts right after the skipped hour, and one that
    ///   starts or ends in it keeps its length.
    public static func session(on day: Date, startMinute: Int, endMinute: Int,
                               calendar: Calendar) -> (start: Date, end: Date)? {
        guard let start = date(startMinute, on: day, calendar: calendar),
              let end = date(endMinute, on: day, calendar: calendar) else { return nil }
        guard start.exists, end.exists else {
            return (start.date, start.date.addingTimeInterval(Double(endMinute - startMinute) * 60))
        }
        return (start.date, end.date)
    }

    /// The time on the clock at `date`, in minutes: 540 is 9:00.
    public static func minute(of date: Date, calendar: Calendar) -> Int {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    private static func date(_ minute: Int, on day: Date, calendar: Calendar) -> (date: Date, exists: Bool)? {
        let time = minute % minutesPerDay
        guard let thatDay = calendar.date(byAdding: .day, value: minute / minutesPerDay, to: calendar.startOfDay(for: day)),
              let date = calendar.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: thatDay,
                                       matchingPolicy: .nextTime, repeatedTimePolicy: .first) else { return nil }
        return (date, Self.minute(of: date, calendar: calendar) == time)
    }

    private static let minutesPerDay = 24 * 60
}
