import XCTest
import SwiftData
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The first day: the words for each step, and what is remembered. When each step comes is in ClassDomain
/// (`FirstStepsTests`).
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

    private func words(_ step: FirstStep, crews: [String] = ["Lab Rats"], now: Date? = nil) -> FirstStepWords {
        .make(step, crews: crews.map { (id: $0, name: $0) }, now: now ?? at(7, 12), calendar: calendar)
    }

    func testOnlyStepsWithSomethingToDoHaveAButton() {
        XCTAssertEqual(words(.join).button, "Join or start a Crew")
        XCTAssertNotNil(words(.addClasses(newTerm: false)).button)
        XCTAssertNotNil(words(.addClasses(newTerm: true)).button)
        XCTAssertNil(words(.classIsOn(label: "BIO 201")).button, "the Snap button is there already")
        XCTAssertNil(words(.nextClass(bio(at(8, 9)))).button)
        XCTAssertNil(words(.wait).button)
    }

    func testTheCrewIsNamed() {
        XCTAssertEqual(words(.invite(crewID: "Roomies"), crews: ["Lab Rats", "Roomies"]).button, "Invite friends to Roomies")
        XCTAssertTrue(words(.addClasses(newTerm: false)).sub.contains("Lab Rats"))
        XCTAssertTrue(words(.addClasses(newTerm: false), crews: ["Lab Rats", "Roomies"]).sub.contains("your Crews"))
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

    func testAClassNextWeekIsntThisWeeksFirstPhoto() {
        let saturday = at(12, 12)
        XCTAssertTrue(words(.nextClass(bio(at(8, 9)))).sub.contains("of the week"))
        XCTAssertFalse(words(.nextClass(bio(at(14, 9))), now: saturday).sub.contains("of the week"))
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
