import XCTest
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
        XCTAssertNotNil(FirstStepWords.noCrew.button)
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
        XCTAssertNotEqual(week(.unknown).button, "Add my classes")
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
