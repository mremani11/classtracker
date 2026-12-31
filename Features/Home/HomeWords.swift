import Foundation
import ClassDomain

/// The headline of Home and the line under it, from what my classes are doing (`HomeMoment`), without SwiftUI or
/// state so every sentence can be tested.
struct HomeWords: Equatable {
    var title: String
    var line: String

    /// The class that is on, for its line.
    struct ClassOn: Equatable {
        var start: Date
        var end: Date
        var room: String = ""
    }

    /// - Parameters:
    ///   - classOn: the class of `HomeMoment.classIsOn`.
    ///   - room: where the class of `HomeMoment.next` is; empty when it isn't known.
    static func make(_ moment: HomeMoment, classOn: ClassOn? = nil, room: String = "", now: Date, calendar: Calendar) -> HomeWords {
        switch moment {
        case .noCrew:
            return HomeWords(title: "You’re not in a Crew yet", line: "Your friends’ photos and the board live there.")
        case .classIsOn(let label):
            return HomeWords(title: "\(label) is on", line: classOn.map { line($0, now: now) } ?? "")
        case .photoIsIn(let label, let at):
            return HomeWords(title: "You’re in", line: "\(label), \(CrewCopy.time(at))")
        case .weekIsOver(let week):
            return HomeWords(title: "Week \(week) is over", line: "See who won")
        case .needsClasses(newTerm: false):
            return HomeWords(title: "When are you in class?", line: "Add your classes and your week starts.")
        case .needsClasses(newTerm: true):
            return HomeWords(title: "Your old classes are over", line: "Bring in the new ones.")
        case .unreadable:
            return HomeWords(title: "This week", line: "Your timetable can’t be opened right now.")
        case .dayIsDone(let day):
            return HomeWords(title: "Done for today", line: done(day))
        case .next(let next, let isFirst):
            let time = CrewCopy.time(next.scheduledStart)
            let when = calendar.isDate(next.scheduledStart, inSameDayAs: now) ? time
                : FirstStepWords.when(next.scheduledStart, now: now, calendar: calendar).capitalizedFirst
            return HomeWords(title: "\(next.classLabel) is \(isFirst ? "first" : "next")", line: with(room, when))
        case .nothingComing:
            return HomeWords(title: "Nothing on right now", line: "No class of yours is coming up.")
        }
    }

    private static func line(_ on: ClassOn, now: Date) -> String {
        let when: String
        if now < on.start {
            when = "starts at \(CrewCopy.time(on.start))"
        } else if now < on.end {
            when = "until \(CrewCopy.time(on.end))"
        } else {
            when = "just over, a photo still counts"
        }
        return on.room.isEmpty ? when.capitalizedFirst : "\(place(on.room)), \(when)"
    }

    private static func with(_ room: String, _ when: String) -> String {
        room.isEmpty ? when : "\(when), \(place(room))"
    }

    /// "Room 214", but "Aula" and "SCI 101" as they were typed.
    static func place(_ room: String) -> String {
        room.first?.isNumber == true ? "Room \(room)" : room
    }

    private static func done(_ day: HomeMoment.Day) -> String {
        if day.unanswered > 0 { return "\(day.unanswered) still to answer on Me" }
        if day.went == 0 { return "No classes left today" }
        if day.went == day.classes {
            switch day.classes {
            case 1: return "You made it"
            case 2: return "You made both"
            case 3: return "You made all three"
            default: return "You made all \(day.classes)"
            }
        }
        return "You made \(day.went) of \(day.classes)"
    }

    /// The class after a day or a week that is over: "Tomorrow: ARTH 210 at 9:00".
    static func coming(_ next: PlannedClass, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: next.scheduledStart)).day ?? 0
        let time = CrewCopy.time(next.scheduledStart)
        switch days {
        case ..<1: return "Next: \(next.classLabel) at \(time)"
        case 1: return "Tomorrow: \(next.classLabel) at \(time)"
        case 2..<7: return "\(CrewCopy.weekday(next.scheduledStart)): \(next.classLabel) at \(time)"
        default: return "Next: \(next.classLabel) \(FirstStepWords.when(next.scheduledStart, now: now, calendar: calendar))"
        }
    }

    /// "New bet, from Monday".
    static func news(_ news: HomeNews) -> String {
        func from(_ date: Date?) -> String { date.map { ", from \(CrewCopy.weekday($0))" } ?? "" }
        switch news {
        case .bet(let date): return "New bet\(from(date))"
        case .season(let date): return "New season\(from(date))"
        }
    }

    /// "Jo and Priya are already in".
    static func alreadyIn(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return "\(names[0]) is already in"
        case 2: return "\(names[0]) and \(names[1]) are already in"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more are already in"
        }
    }
}
