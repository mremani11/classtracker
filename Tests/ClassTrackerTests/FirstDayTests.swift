import XCTest
import SwiftData
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The first day: the words on Home for each moment, and what is remembered. When each moment comes is in
/// ClassDomain (`CalmHomeTests`).
@MainActor
final class FirstDayTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour))!
    }

    private func bio(_ start: Date) -> PlannedClass {
        PlannedClass(id: "b", classID: "b", classLabel: "BIO 201", scheduledStart: start, scheduledEnd: start.addingTimeInterval(3000))
    }

    private func words(_ moment: HomeMoment, on: HomeWords.ClassOn? = nil, room: String = "", now: Date? = nil) -> HomeWords {
        .make(moment, classOn: on, room: room, now: now ?? at(7, 12), calendar: calendar)
    }

    /// Every moment has a headline and a line. One without classes to talk about never says so about a timetable
    /// that can't be opened.
    func testEveryMomentHasWords() {
        let day = HomeMoment.Day(went: 1, classes: 2, unanswered: 0)
        let all: [HomeMoment] = [.noCrew, .photoIsIn(label: "BIO 201", at: at(7, 9)), .weekIsOver(week: 36), .needsClasses(newTerm: false),
                                 .needsClasses(newTerm: true), .unreadable, .dayIsDone(day), .next(bio(at(8, 9)), isFirst: false), .nothingComing]
        for moment in all {
            XCTAssertFalse(words(moment).title.isEmpty, "\(moment)")
            XCTAssertFalse(words(moment).line.isEmpty, "\(moment)")
        }
        XCTAssertNotEqual(words(.needsClasses(newTerm: true)), words(.needsClasses(newTerm: false)))
        XCTAssertTrue(words(.unreadable).line.contains("can’t be opened"))
        XCTAssertNotEqual(words(.unreadable), words(.nothingComing))
    }

    func testAClassThatIsOn() {
        let on = HomeWords.ClassOn(start: at(7, 10), end: at(7, 11), room: "214")
        func line(_ now: Date) -> String { words(.classIsOn(label: "BIO 201"), on: on, now: now).line }
        XCTAssertEqual(words(.classIsOn(label: "BIO 201"), on: on).title, "BIO 201 is on")
        XCTAssertEqual(line(at(7, 10)), "Room 214, until \(CrewCopy.time(at(7, 11)))")
        XCTAssertEqual(line(at(7, 9)), "Room 214, starts at \(CrewCopy.time(at(7, 10)))")
        XCTAssertEqual(line(at(7, 11)), "Room 214, just over, a photo still counts")
        let nowhere = HomeWords.ClassOn(start: at(7, 10), end: at(7, 11))
        XCTAssertEqual(words(.classIsOn(label: "BIO 201"), on: nowhere, now: at(7, 10)).line, "Until \(CrewCopy.time(at(7, 11)))")
        XCTAssertEqual(HomeWords.place("Aula"), "Aula")
        XCTAssertEqual(HomeWords.place("SCI 101"), "SCI 101")
    }

    func testTheNextClass() {
        let today = words(.next(bio(at(7, 15)), isFirst: false), room: "214")
        XCTAssertEqual(today.title, "BIO 201 is next")
        XCTAssertEqual(today.line, "\(CrewCopy.time(at(7, 15))), Room 214")
        let tomorrow = words(.next(bio(at(8, 9)), isFirst: true))
        XCTAssertEqual(tomorrow.title, "BIO 201 is first")
        XCTAssertEqual(tomorrow.line, "Tomorrow at \(CrewCopy.time(at(8, 9)))")
    }

    func testADayThatIsOver() {
        func line(_ went: Int, _ classes: Int, unanswered: Int = 0) -> String {
            words(.dayIsDone(.init(went: went, classes: classes, unanswered: unanswered))).line
        }
        XCTAssertEqual([line(1, 1), line(2, 2), line(3, 3), line(4, 4)], ["You made it", "You made both", "You made all three", "You made all 4"])
        XCTAssertEqual(line(1, 3), "You made 1 of 3")
        XCTAssertEqual(line(0, 2), "No classes left today", "no words about missing them all")
        XCTAssertEqual(line(1, 2, unanswered: 1), "1 still to answer on Me", "nobody knows yet how the day went")
    }

    func testWhatComesAfter() {
        func coming(_ start: Date) -> String { HomeWords.coming(bio(start), now: at(7, 18), calendar: calendar) }
        XCTAssertEqual(coming(at(8, 9)), "Tomorrow: BIO 201 at \(CrewCopy.time(at(8, 9)))")
        XCTAssertEqual(coming(at(10, 9)), "\(CrewCopy.weekday(at(10, 9))): BIO 201 at \(CrewCopy.time(at(10, 9)))")
        XCTAssertFalse(coming(at(14, 9)).hasPrefix(CrewCopy.weekday(at(14, 9))), "a week away: the date, not the day it is today")
    }

    func testWhoIsAlreadyIn() {
        XCTAssertEqual(HomeWords.alreadyIn([]), "")
        XCTAssertEqual(HomeWords.alreadyIn(["Jo"]), "Jo is already in")
        XCTAssertEqual(HomeWords.alreadyIn(["Jo", "Priya"]), "Jo and Priya are already in")
        XCTAssertEqual(HomeWords.alreadyIn(["Jo", "Priya", "Sam", "Leo"]), "Jo, Priya and 2 more are already in")
    }

    func testARoomIsOnlySaidWhenItIsSure() throws {
        let suite = "ct-rooms-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ClassRoomStore.room(for: "bio", on: 2, defaults: defaults), "")
        ClassRoomStore.set("214", for: "bio", defaults: defaults)
        XCTAssertEqual(ClassRoomStore.room(for: "bio", on: 2, defaults: defaults), "214")
        defaults.set(Data("{ no days".utf8), forKey: TimetableDayTimesStore.key)
        XCTAssertEqual(ClassRoomStore.room(for: "bio", on: 2, defaults: defaults), "", "a day may have a room of its own, and it can't be read")
    }

    func testWhenTheNextClassIs() {
        let monday = at(7, 12)
        func when(_ date: Date) -> String { FirstStepWords.when(date, now: monday, calendar: calendar) }
        XCTAssertTrue(when(at(7, 15)).hasPrefix("today at "))
        XCTAssertTrue(when(at(8, 9)).hasPrefix("tomorrow at "))
        XCTAssertEqual(when(at(9, 9)), "on \(CrewCopy.weekday(at(9, 9))) at \(CrewCopy.time(at(9, 9)))")
        XCTAssertEqual(when(at(13, 9)), "on \(CrewCopy.weekday(at(13, 9))) at \(CrewCopy.time(at(13, 9)))")
        XCTAssertFalse(when(at(14, 9)).contains(CrewCopy.weekday(at(14, 9))), "a week away: the date, not the day it is today")
    }

    func testAnEmptyWeekOnlyAsksForClassesWhenThereAreNone() {
        func week(_ state: TimetableState) -> (text: String, button: String?) {
            FirstStepWords.emptyWeek(state, now: at(7, 12), calendar: calendar)
        }
        XCTAssertEqual(week(.none).button, "Add my classes")
        XCTAssertEqual(week(.over).button, "Add my classes")
        XCTAssertNil(week(.has(next: nil)).button)
        XCTAssertNil(week(.has(next: bio(at(14, 9)))).button)
        XCTAssertTrue(week(.has(next: bio(at(14, 9)))).text.contains("BIO 201"))
        XCTAssertTrue(week(.unknown).text.contains("can’t be opened"))
        XCTAssertEqual(week(.unknown).button, "Try again")
        XCTAssertNotEqual(FirstStepWords.emptyWeek(.unknown, triedAgain: true, now: at(7, 12), calendar: calendar).text, week(.unknown).text)
    }

    func testReadingTheTimetable() throws {
        let suite = "ct-reading-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try ModelContainer(for: TimetableClass.self, TimetablePlace.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = TimetableStore(open: { container })
        func reading() -> TimetableReading { FirstDay.reading(store: store, defaults: defaults) }
        XCTAssertEqual(reading().tracker, [])
        XCTAssertEqual(reading().saved, .init(live: 0, deleted: 0))

        var entry = TimetableEntry(id: "first-day-bio", name: "BIO 201", weekdays: [2], startMinute: 540, endMinute: 590,
                                   termStart: at(1, 0), termEnd: at(28, 0))
        let saved = TimetableClass(entry: entry)
        container.mainContext.insert(saved)
        func track() throws {
            let schedule = TimetableConversion.schedule(entries: [entry], places: [], preserving: Schedule(), calendar: calendar)
            defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
        }
        try track()
        XCTAssertEqual(reading().saved, .init(live: 1, deleted: 0))
        XCTAssertEqual(reading().tracker?.map(\.isDeleted), [false])

        entry = try XCTUnwrap(TimetableConversion.archive(entry, today: at(20, 0), calendar: calendar))
        saved.update(from: entry)
        try track()
        XCTAssertEqual(reading().saved, .init(live: 0, deleted: 1))
        XCTAssertEqual(reading().tracker?.map(\.isDeleted), [true])

        defaults.set(Data("{ no schedule".utf8), forKey: "schedule.v1")
        XCTAssertNil(reading().tracker, "there, but it can't be read")
        XCTAssertNil(FirstDay.reading(store: TimetableStore(open: { throw CocoaError(.fileReadNoPermission) }), defaults: defaults).saved)
    }

    func testFakeDataThatNobodyChoseKeepsTheTestScreensAway() {
        let d = UserDefaults.standard, keys = [DataFlags.useFakeDataKey, DataFlags.countTestClassesKey, TestScreens.key]
        let before = keys.map { d.object(forKey: $0) }, schedule = TrackingEngine.shared.schedule
        defer {
            for (key, value) in zip(keys, before) { d.set(value, forKey: key) }
            TrackingEngine.shared.schedule = schedule
        }
        keys.forEach { d.removeObject(forKey: $0) }
        TrackingEngine.shared.schedule = Schedule()
        XCTAssertFalse(TestScreens.areShown())
        DataFlags.useFakeData = true
        XCTAssertTrue(TestScreens.areShown())
        DataFlags.useFakeData = false
        XCTAssertFalse(TestScreens.areShown())
        DataFlags.countTestClasses = true
        XCTAssertTrue(TestScreens.areShown())
    }

    func testAnInviteIsRememberedOnThisPhone() throws {
        let suite = "ct-invites-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sent = InvitesSent(defaults: defaults)
        XCTAssertTrue(sent.crewIDs.isEmpty)
        sent.mark("a")
        sent.mark("a")
        sent.mark("b")
        XCTAssertEqual(InvitesSent(defaults: defaults).crewIDs, ["a", "b"])
    }
}
