import XCTest
import ClassDomain
@testable import ClassTracker

final class TimetableConversionTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let science = WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 40.0, longitude: -75.0, radius: 150)
    private let library = WatchedPlace(id: "lib", name: "Library", kind: .building, latitude: 40.01, longitude: -75.0, radius: 150)
    private let campus = WatchedPlace(id: "campus", name: "Campus", kind: .campusRing, latitude: 40.0, longitude: -75.0, radius: 600)
    private let unused = WatchedPlace(id: "old", name: "Old hall", kind: .building, latitude: 41.0, longitude: -75.0, radius: 150)

    /// Bio 101, Tue + Thu 10:00 to 10:50, term 2026-01-05 ... 2026-04-30.
    private func bio(place: String = "sci") -> TimetableEntry {
        TimetableEntry(id: "bio", name: "Bio 101", placeID: place, weekdays: [3, 5], startMinute: 600, endMinute: 650,
                       termStart: date(2026, 1, 5), termEnd: date(2026, 4, 30, 15))
    }

    private func chem() -> TimetableEntry {
        TimetableEntry(id: "chem", name: "Chem 110", placeID: "sci", weekdays: [2], startMinute: 780, endMinute: 855,
                       termStart: date(2026, 1, 5), termEnd: date(2026, 4, 30))
    }

    private func testClass() -> (ClassMeeting, WatchedPlace) {
        let place = WatchedPlace(id: "T-PLACE", name: "Home test", kind: .building, latitude: 39.0, longitude: -76.0, radius: 100)
        let meeting = ClassMeeting(id: "T-MEETING", className: "Home test", placeID: place.id, weekday: 4,
                                   startMinute: 1200, endMinute: 1230, termStart: date(2026, 1, 7), termEnd: date(2026, 1, 7), isTest: true)
        return (meeting, place)
    }

    // MARK: Meetings

    func testOneMeetingPerWeekdayWithStableIDs() {
        let meetings = TimetableConversion.currentMeetings(bio(), calendar: calendar)
        XCTAssertEqual(meetings.map(\.id), ["bio#r0#d3", "bio#r0#d5"])
        XCTAssertEqual(meetings.map(\.weekday), [3, 5])
        XCTAssertTrue(meetings.allSatisfy { !$0.isTest && $0.placeID == "sci" && $0.startMinute == 600 && $0.endMinute == 650 })
        XCTAssertEqual(meetings[0].termStart, date(2026, 1, 5))
        XCTAssertEqual(meetings[0].termEnd, date(2026, 4, 30), "term end normalised to the start of the last day")
        XCTAssertEqual(TimetableConversion.classID(fromMeetingID: meetings[1].id), "bio")
        XCTAssertEqual(TimetableConversion.classID(fromMeetingID: "A-UUID"), "A-UUID")
    }

    func testLastDayOfTermStillHasItsClass() {
        let schedule = TimetableConversion.schedule(entries: [bio()], places: [science], preserving: Schedule(), calendar: calendar)
        XCTAssertEqual(schedule.occurrences(on: date(2026, 4, 30, 8), calendar: calendar).count, 1, "Thu 30 Apr is the last day")
        XCTAssertTrue(schedule.occurrences(on: date(2026, 5, 5, 8), calendar: calendar).isEmpty)
    }

    // MARK: Shared building

    func testClassesInOneBuildingShareOnePlace() {
        let schedule = TimetableConversion.schedule(entries: [bio(), chem()], places: [science, library, campus, unused],
                                                    preserving: Schedule(), calendar: calendar)
        XCTAssertEqual(schedule.meetings.count, 3)
        XCTAssertEqual(Set(schedule.meetings.map(\.placeID)), ["sci"])
        XCTAssertEqual(schedule.places.filter { $0.kind == .building }.map(\.id), ["sci"], "unused buildings are not watched")
        XCTAssertTrue(schedule.places.contains { $0.id == "campus" }, "rings are always watched")
    }

    func testPinWithin30mReusesTheBuilding() {
        // ~11 m north of the Science building.
        let near = TimetableConversion.matchingPlace(latitude: 40.0001, longitude: -75.0, in: [science, library, campus])
        XCTAssertEqual(near?.id, "sci")
        // ~55 m north: a new building.
        XCTAssertNil(TimetableConversion.matchingPlace(latitude: 40.0005, longitude: -75.0, in: [science, library]))
        // Rings never count as a building match.
        XCTAssertNil(TimetableConversion.matchingPlace(latitude: 40.0, longitude: -75.0, in: [campus]))
    }

    // MARK: Test classes preserved

    func testSavingKeepsTestClassesAndTheirPlaces() {
        let (testMeeting, testPlace) = testClass()
        let existing = Schedule(places: [testPlace, unused], meetings: [testMeeting])
        let schedule = TimetableConversion.schedule(entries: [bio()], places: [science], preserving: existing, calendar: calendar)
        XCTAssertTrue(schedule.meetings.contains(testMeeting))
        XCTAssertTrue(schedule.places.contains(testPlace))
        XCTAssertFalse(schedule.places.contains { $0.id == "old" }, "old non-test places are replaced by the timetable")
        XCTAssertEqual(schedule.meetings.filter { !$0.isTest }.count, 2)

        // Saving again (the existing schedule now has the timetable in it) does not duplicate anything.
        let again = TimetableConversion.schedule(entries: [bio()], places: [science], preserving: schedule, calendar: calendar)
        XCTAssertEqual(again.meetings, schedule.meetings)
        XCTAssertEqual(again.places, schedule.places)
    }

    // MARK: Edits apply from the next session that hasn't started

    private func movedToEleven() -> TimetableEntry {
        var edited = bio()
        edited.startMinute = 660
        edited.endMinute = 710
        return edited
    }

    func testEditBeforeTodaysSessionStartsTheNewMeetingToday() {
        let now = date(2026, 2, 10, 9, 49)   // a Tuesday; Bio starts 10:00, its grace at 9:50
        let result = TimetableConversion.applyEdit(old: bio(), edited: movedToEleven(), now: now, calendar: calendar)

        XCTAssertEqual(TimetableConversion.cutoverDay(bio(), now: now, calendar: calendar), date(2026, 2, 10))
        XCTAssertEqual(result.revision, 1)
        XCTAssertEqual(result.effectiveFrom, date(2026, 2, 10))
        XCTAssertEqual(result.retired.map(\.id), ["bio#r0#d3", "bio#r0#d5"])
        XCTAssertTrue(result.retired.allSatisfy { $0.termEnd < date(2026, 2, 10) && $0.termEnd >= date(2026, 2, 9) },
                      "old meetings end yesterday")
        XCTAssertTrue(result.retired.allSatisfy { $0.startMinute == 600 }, "past sessions keep the old time")

        let schedule = TimetableConversion.schedule(entries: [result], places: [science], preserving: Schedule(), calendar: calendar)
        // A past Tuesday: old meeting, old time, old id (so its visit record still matches).
        let past = schedule.occurrences(on: date(2026, 2, 3), calendar: calendar)
        XCTAssertEqual(past.map(\.meeting.id), ["bio#r0#d3"])
        XCTAssertEqual(past.first?.start, date(2026, 2, 3, 10))
        // Today and later: only the new meeting.
        let todayOccs = schedule.occurrences(on: now, calendar: calendar)
        XCTAssertEqual(todayOccs.map(\.meeting.id), ["bio#r1#d3"])
        XCTAssertEqual(todayOccs.first?.start, date(2026, 2, 10, 11))
        XCTAssertEqual(schedule.occurrences(on: date(2026, 2, 12), calendar: calendar).map(\.meeting.id), ["bio#r1#d5"])
    }

    func testEditAfterTodaysSessionStartedKeepsTodayOnTheOldMeeting() {
        // 9:50 is the start of the grace window: today's session has begun. 14:00 is after it ended.
        for now in [date(2026, 2, 10, 9, 50), date(2026, 2, 10, 10, 20), date(2026, 2, 10, 14)] {
            XCTAssertEqual(TimetableConversion.cutoverDay(bio(), now: now, calendar: calendar), date(2026, 2, 11))
            let result = TimetableConversion.applyEdit(old: bio(), edited: movedToEleven(), now: now, calendar: calendar)
            XCTAssertEqual(result.revision, 1)
            XCTAssertEqual(result.effectiveFrom, date(2026, 2, 11), "new revision starts tomorrow")
            XCTAssertTrue(result.retired.allSatisfy { $0.termEnd >= date(2026, 2, 10) && $0.termEnd < date(2026, 2, 11) },
                          "old meetings run through today")

            let schedule = TimetableConversion.schedule(entries: [result], places: [science], preserving: Schedule(), calendar: calendar)
            let todayOccs = schedule.occurrences(on: now, calendar: calendar)
            XCTAssertEqual(todayOccs.map(\.meeting.id), ["bio#r0#d3"], "today's session keeps its visit record's meeting")
            XCTAssertEqual(todayOccs.first?.start, date(2026, 2, 10, 10))
            XCTAssertEqual(todayOccs.first?.id, "bio#r0#d3:20260210")
            XCTAssertEqual(schedule.occurrences(on: date(2026, 2, 12), calendar: calendar).map(\.meeting.id), ["bio#r1#d5"])
            XCTAssertEqual(schedule.occurrences(on: date(2026, 2, 17), calendar: calendar).first?.start, date(2026, 2, 17, 11))
        }
    }

    func testEditOnADayWithoutTheClassStartsToday() {
        let wednesday = date(2026, 2, 11, 20)   // Bio meets Tue and Thu
        XCTAssertEqual(TimetableConversion.cutoverDay(bio(), now: wednesday, calendar: calendar), date(2026, 2, 11))
        let result = TimetableConversion.applyEdit(old: bio(), edited: movedToEleven(), now: wednesday, calendar: calendar)
        XCTAssertEqual(result.effectiveFrom, date(2026, 2, 11))
    }

    func testEditOnTheFirstDayAfterTheFirstSessionStartedStillKeepsIt() {
        // Term starts today; without the started session there would be nothing to keep.
        var firstDay = bio()
        firstDay.termStart = date(2026, 2, 10)
        var edited = movedToEleven()
        edited.termStart = date(2026, 2, 10)
        let now = date(2026, 2, 10, 10, 30)
        let result = TimetableConversion.applyEdit(old: firstDay, edited: edited, now: now, calendar: calendar)
        XCTAssertEqual(result.revision, 1)
        XCTAssertEqual(result.effectiveFrom, date(2026, 2, 11))
        let schedule = TimetableConversion.schedule(entries: [result], places: [science], preserving: Schedule(), calendar: calendar)
        XCTAssertEqual(schedule.occurrences(on: now, calendar: calendar).map(\.meeting.id), ["bio#r0#d3"])

        // Before the first session started: replaced in place, as before.
        let early = TimetableConversion.applyEdit(old: firstDay, edited: edited, now: date(2026, 2, 10, 8), calendar: calendar)
        XCTAssertEqual(early.revision, 0)
        XCTAssertTrue(early.retired.isEmpty)
    }

    func testEditBeforeTermStartReplacesInPlace() {
        var edited = bio()
        edited.weekdays = [2]
        let result = TimetableConversion.applyEdit(old: bio(), edited: edited, now: date(2026, 1, 2), calendar: calendar)
        XCTAssertEqual(result.revision, 0)
        XCTAssertTrue(result.retired.isEmpty)
        XCTAssertEqual(TimetableConversion.allMeetings(result, calendar: calendar).map(\.id), ["bio#r0#d2"])
    }

    // MARK: Moved to a time that has passed

    /// Added on Tuesday 10 February at 8:00 for 14:00 (its first day), then moved at 13:00.
    private func moved(to startMinute: Int) -> TimetableEntry {
        var old = bio()
        (old.termStart, old.startMinute, old.endMinute) = (date(2026, 2, 10), 840, 890)
        var edited = old
        (edited.startMinute, edited.endMinute) = (startMinute, startMinute + 50)
        return TimetableConversion.applyEdit(old: old, edited: edited, now: date(2026, 2, 10, 13), calendar: calendar)
    }

    /// The classes that get an Unsure (later Missed) result on Tuesday evening.
    @MainActor private func asked(_ entry: TimetableEntry) -> [String] {
        let schedule = Schedule(places: [], meetings: TimetableConversion.allMeetings(entry, calendar: calendar))
        // Every meeting id is dated the first time it's seen: the first ones at 8:00, new ones at 13:00.
        let known = Backfill.recordingNewMeetings(["bio#r0#d3", "bio#r0#d5"], in: [:], at: date(2026, 2, 10, 8))
        let added = Backfill.recordingNewMeetings(schedule.meetings.map(\.id), in: known, at: date(2026, 2, 10, 13))
        let evening = date(2026, 2, 10, 20)
        return Backfill.occurrencesNeedingResult(
            ResultBackfill.occurrences(schedule, from: date(2026, 2, 10, 8), to: evening, calendar: calendar),
            lastRun: date(2026, 2, 10, 8), now: evening, addedAt: added, hasResult: []).map(\.id)
    }

    @MainActor func testMovingTodaysClassIntoThePastIsNoMiss() {
        for start in [720, 750, 780] {   // over, going on, starting this minute
            let result = moved(to: start)
            XCTAssertEqual(result.revision, 1, "\(start)")
            XCTAssertTrue(result.retired.isEmpty, "nothing was held at the old time")
            XCTAssertEqual(TimetableConversion.currentMeetings(result, calendar: calendar).map(\.id), ["bio#r1#d3", "bio#r1#d5"])
        }
        XCTAssertEqual(asked(moved(to: 720)), [])
    }

    @MainActor func testMovingTodaysClassToLaterStillCounts() {
        let result = moved(to: 900)
        XCTAssertEqual(result.revision, 0, "replaced in place")
        XCTAssertEqual(asked(result), ["bio#r0#d3:20260210"])
    }

    func testMovingTheTermBackIsNoMissEither() {
        var old = bio()
        old.termStart = date(2026, 2, 12)
        var edited = old
        edited.termStart = date(2026, 2, 10)
        let result = TimetableConversion.applyEdit(old: old, edited: edited, now: date(2026, 2, 11, 9), calendar: calendar)
        XCTAssertEqual(result.revision, 1, "yesterday's class would be asked about")
    }

    func testRenameOnlyKeepsMeetingIDs() {
        var edited = bio()
        edited.name = "Biology 101"
        let result = TimetableConversion.applyEdit(old: bio(), edited: edited, now: date(2026, 2, 10), calendar: calendar)
        XCTAssertEqual(result.revision, 0)
        XCTAssertTrue(result.retired.isEmpty)
        XCTAssertEqual(TimetableConversion.currentMeetings(result, calendar: calendar).first?.className, "Biology 101")
    }

    func testTwoEditsOnTheSameDayDoNotRetireTwice() {
        var first = bio()
        first.startMinute = 660
        first.endMinute = 710
        let today = date(2026, 2, 10, 9)
        let once = TimetableConversion.applyEdit(old: bio(), edited: first, now: today, calendar: calendar)
        var second = first
        second.placeID = "lib"
        let twice = TimetableConversion.applyEdit(old: once, edited: second, now: today.addingTimeInterval(3600), calendar: calendar)
        XCTAssertEqual(twice.revision, 1)
        XCTAssertEqual(twice.retired.count, 2)
        XCTAssertEqual(TimetableConversion.currentMeetings(twice, calendar: calendar).map(\.placeID), ["lib", "lib"])
    }

    // MARK: A change that is still to come

    /// Tue + Thu 10:00 until 23 February, 11:00 from the 24th (a Tuesday). Changed on Tuesday the 10th at 8:00.
    private func changingLater() -> TimetableEntry {
        TimetableConversion.applyEdit(old: bio(), edited: movedToEleven(), now: date(2026, 2, 10, 8), calendar: calendar, startingOn: date(2026, 2, 24))
    }

    private func starts(_ entry: TimetableEntry, _ days: [Int]) -> [Date] {
        let schedule = TimetableConversion.schedule(entries: [entry], places: [science, library], preserving: Schedule(), calendar: calendar)
        return days.flatMap { schedule.occurrences(on: date(2026, 2, $0), calendar: calendar).map(\.start) }
    }

    func testAChangeThatStartsLaterKeepsTheOldTimesUntilThen() {
        let entry = changingLater()
        XCTAssertEqual(entry.effectiveFrom, date(2026, 2, 24, 12))
        XCTAssertEqual(starts(entry, [3, 10, 19, 24, 26]), [date(2026, 2, 3, 10), date(2026, 2, 10, 10), date(2026, 2, 19, 10), date(2026, 2, 24, 11), date(2026, 2, 26, 11)])
        let periods = TimetableConversion.periods(entry, now: date(2026, 2, 10, 8), calendar: calendar)
        XCTAssertEqual(periods.map(\.id), ["bio#r0", "bio"])
        XCTAssertEqual(periods.map(\.startMinute), [600, 660])
        XCTAssertEqual(periods.map(\.termEnd), [date(2026, 2, 23), entry.termEnd])
        XCTAssertEqual(TimetableConversion.periods(bio(), now: date(2026, 2, 10, 8), calendar: calendar), [bio()])
    }

    func testTheChangeIsOnOneDayInEveryTimeZone() {
        let entry = changingLater()   // made in New York
        for zone in ["America/New_York", "Europe/Berlin", "Asia/Tokyo", "Pacific/Auckland", "America/Los_Angeles", "Pacific/Honolulu"] {
            var there = calendar
            there.timeZone = TimeZone(identifier: zone)!
            // As the tracker had it, and sent to it again over there.
            for builtIn in [calendar, there] {
                let schedule = TimetableConversion.schedule(entries: [entry], places: [science], preserving: Schedule(), calendar: builtIn)
                for (day, start) in [(17, 600), (19, 600), (24, nil), (26, 660)] as [(Int, Int?)] {
                    let classes = schedule.occurrences(on: there.date(from: DateComponents(year: 2026, month: 2, day: day))!, calendar: there)
                    XCTAssertEqual(classes.count, 1, "\(zone), 2026-02-\(day)")
                    if let start { XCTAssertEqual(classes.first?.meeting.startMinute, start, "\(zone), 2026-02-\(day)") }
                }
            }
        }
    }

    func testEarlierMeetingsComeBackFromTheTracker() {
        let entry = changingLater()
        let schedule = TimetableConversion.schedule(entries: [entry, chem()], places: [science], preserving: Schedule(), calendar: calendar)
        XCTAssertEqual(TimetableConversion.retired(of: "bio", revision: entry.revision, in: schedule), entry.retired)
        XCTAssertEqual(TimetableConversion.retired(of: "chem", revision: 0, in: schedule), [])
    }

    func testOnlyWhatIsStillOnIsShown() {
        let entry = changingLater()   // Tue and Thu, from Tuesday the 24th on at 11:00
        func shown(_ e: TimetableEntry, _ now: Date) -> [Int] { TimetableConversion.shownPeriods(e, now: now, calendar: calendar).map(\.startMinute) }
        XCTAssertEqual(shown(entry, date(2026, 2, 10, 8)), [600, 660])
        XCTAssertEqual(shown(entry, date(2026, 2, 19, 10, 30)), [600, 660], "the last one at the old time is on")
        XCTAssertEqual(shown(entry, date(2026, 2, 19, 11)), [660])
        XCTAssertEqual(shown(entry, date(2026, 2, 24, 8)), [660])
        XCTAssertEqual(shown(bio(), date(2026, 2, 10, 8)), [600])
        // It stops before the change.
        var short = entry
        short.termEnd = date(2026, 2, 20)
        XCTAssertEqual(shown(short, date(2026, 2, 10, 8)), [600])
        // An ordinary edit after today's class: the next one is at the new time.
        let edited = TimetableConversion.applyEdit(old: bio(), edited: movedToEleven(), now: date(2026, 2, 10, 14), calendar: calendar)
        XCTAssertEqual(shown(edited, date(2026, 2, 10, 14)), [660])
    }

    func testMarksStayThroughAChangeThatStartsLater() throws {
        let now = date(2026, 2, 10, 8)
        var before = TimetableConversion.schedule(entries: [bio()], places: [science], preserving: Schedule(), calendar: calendar, now: now)
        for day in [12, 26] { try before.markNotOn(try XCTUnwrap(before.occurrences(on: date(2026, 2, day), calendar: calendar).first), at: now) }
        let after = TimetableConversion.schedule(entries: [changingLater()], places: [science], preserving: before, calendar: calendar, now: now)
        XCTAssertEqual(after.notOn?.entries.map(\.scheduledStart), [date(2026, 2, 12, 10), date(2026, 2, 26, 11)], "before and after it")
        XCTAssertEqual(after.notOn?.entries.map(\.meetingID), ["bio#r0#d5", "bio#r1#d5"])
    }

    func testEditsWhileAChangeIsStillToCome() {
        let old = changingLater(), now = date(2026, 2, 12, 8)
        func edit(_ change: (inout TimetableEntry) -> Void) -> TimetableEntry {
            var edited = old
            change(&edited)
            return TimetableConversion.applyEdit(old: old, edited: edited, now: now, calendar: calendar)
        }
        XCTAssertEqual(edit { _ in }, old, "saving without a change changes nothing")
        // Its times: those from the 24th, the ones in the form.
        XCTAssertEqual(starts(edit { ($0.startMinute, $0.endMinute) = (720, 770) }, [10, 19, 24]), [date(2026, 2, 10, 10), date(2026, 2, 19, 10), date(2026, 2, 24, 12)])
        // Its last day, before the change.
        XCTAssertEqual(starts(edit { $0.termEnd = date(2026, 2, 17) }, [10, 17, 19, 24]), [date(2026, 2, 10, 10), date(2026, 2, 17, 10)])
        XCTAssertEqual(starts(edit { $0.termEnd = date(2026, 2, 5) }, [5, 10, 17, 24]), [date(2026, 2, 5, 10), date(2026, 2, 10, 10)], "what has been stays")
        // Its name and place: at once, and never for what has been.
        let named = edit { $0.name = "Biology" }
        XCTAssertEqual(Set(TimetableConversion.allMeetings(named, calendar: calendar).map(\.className)), ["Biology"])
        let moved = edit { $0.placeID = "lib" }
        let schedule = TimetableConversion.schedule(entries: [moved], places: [science, library], preserving: Schedule(), calendar: calendar)
        XCTAssertEqual([10, 12, 19, 24].flatMap { schedule.occurrences(on: date(2026, 2, $0), calendar: calendar).map(\.meeting.placeID) }, ["sci", "lib", "lib", "lib"])
        XCTAssertEqual(starts(moved, [10, 12, 19, 24]), [date(2026, 2, 10, 10), date(2026, 2, 12, 10), date(2026, 2, 19, 10), date(2026, 2, 24, 11)])
        XCTAssertEqual(Set(schedule.meetings.map(\.id)).count, schedule.meetings.count)
    }

    func testDeletingAClassThatWouldChangeLater() throws {
        let entry = changingLater()
        for (now, left) in [(date(2026, 2, 12, 8), [date(2026, 2, 10, 10)]), (date(2026, 2, 12, 12), [date(2026, 2, 10, 10), date(2026, 2, 12, 10)])] {
            let gone = try XCTUnwrap(TimetableConversion.archive(entry, today: now, calendar: calendar))
            XCTAssertEqual(starts(gone, [10, 12, 17, 24]), left, "nothing goes on until the change")
        }
    }

    func testDeleteKeepsHistoryOnly() {
        let today = date(2026, 3, 2)
        let archived = TimetableConversion.archive(bio(), today: today, calendar: calendar)
        XCTAssertNotNil(archived)
        XCTAssertTrue(TimetableConversion.currentMeetings(archived!, calendar: calendar).isEmpty)
        let schedule = TimetableConversion.schedule(entries: [archived!], places: [science], preserving: Schedule(), calendar: calendar)
        XCTAssertEqual(schedule.occurrences(on: date(2026, 2, 26), calendar: calendar).count, 1, "past Thursday kept")
        XCTAssertTrue(schedule.occurrences(on: date(2026, 3, 3), calendar: calendar).isEmpty, "nothing from today on")

        // A class that never started is removed outright.
        XCTAssertNil(TimetableConversion.archive(bio(), today: date(2026, 1, 1), calendar: calendar))
    }

    /// My Crews have the class since its photo, so my own phone keeps it too, whenever that day it's deleted.
    func testDeletingAClassKeepsTheOneAPhotoCountsToday() throws {
        // The day in an id is the phone's, not this calendar's.
        let id = "bio#r0#d3:" + ClassOccurrence.dayKey.string(from: date(2026, 2, 10, 10))
        func photo(_ at: Date) -> PhotoRecord {
            PhotoRecord(id: "p1", occurrenceID: id, classID: "bio#r0#d3", className: "Bio 101", takenAt: at, archiveBytes: 1, shareBytes: 1)
        }
        func schedule(_ entry: TimetableEntry) -> Schedule {
            TimetableConversion.schedule(entries: [entry], places: [science], preserving: Schedule(), calendar: calendar)
        }
        func mine(_ schedule: Schedule, _ photo: PhotoRecord, _ records: [VisitRecord], _ now: Date) -> [SessionSummary] {
            SessionAdapter.summaries(records: records, schedule: schedule, memberID: "me", resolutions: [:], countTestClasses: false,
                                     classPhotos: [photo], now: now, calendar: calendar)
        }
        var firstDay = bio()
        firstDay.termStart = date(2026, 2, 10)
        let watching = VisitRecord(occurrenceID: id, meetingID: "bio#r0#d3",
                                   scheduledStart: date(2026, 2, 10, 10), scheduledEnd: date(2026, 2, 10, 10, 50))
        // Just before the start, during class, and that afternoon.
        for (taken, now) in [(date(2026, 2, 10, 9, 56), date(2026, 2, 10, 9, 58)), (date(2026, 2, 10, 10, 5), date(2026, 2, 10, 10, 20)),
                             (date(2026, 2, 10, 10, 5), date(2026, 2, 10, 14))] {
            for entry in [bio(), firstDay] {
                let gone = try XCTUnwrap(TimetableConversion.archive(entry, today: now, calendar: calendar, photos: [photo(taken)]))
                XCTAssertEqual(gone.archivedAt, now)
                XCTAssertEqual(starts(gone, [10, 12, 17]), [date(2026, 2, 10, 10)], "today's, and nothing after it")
                for records in [[], [watching]] {
                    let before = mine(schedule(entry), photo(taken), records, now)
                    XCTAssertEqual(before.map { $0.scoringState(at: now) }, [.counted(attended: true)])
                    XCTAssertEqual(mine(schedule(gone), photo(taken), records, now), before, "what my Crews have")
                }
            }
        }
        // Without a photo that counts, it goes as before: today's class can't become a miss.
        let now = date(2026, 2, 10, 10, 20)
        for photos in [[], [photo(date(2026, 2, 10, 9, 54))]] {
            XCTAssertEqual(starts(try XCTUnwrap(TimetableConversion.archive(bio(), today: now, calendar: calendar, photos: photos)), [10, 12]), [])
            XCTAssertNil(TimetableConversion.archive(firstDay, today: now, calendar: calendar, photos: photos))
        }
        XCTAssertTrue(DeleteText.message(firstDay, today: now, calendar: calendar, photos: [photo(now)]).contains("today’s class"))
    }

    func testScheduleSurvivesEncoding() throws {
        // The tracker persists the schedule as JSON: a converted timetable must round-trip.
        let (testMeeting, testPlace) = testClass()
        let schedule = TimetableConversion.schedule(entries: [bio(), chem()], places: [science, campus],
                                                    preserving: Schedule(places: [testPlace], meetings: [testMeeting]),
                                                    calendar: calendar)
        let decoded = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(schedule))
        XCTAssertEqual(decoded.meetings, schedule.meetings)
        XCTAssertEqual(decoded.places, schedule.places)
    }

    func testTermRangesPerClass() {
        let schedule = TimetableConversion.schedule(entries: [bio(), chem()], places: [science], preserving: Schedule(), calendar: calendar)
        let terms = TimetableConversion.termRanges(for: schedule, calendar: calendar)
        XCTAssertEqual(terms.map(\.classID), ["bio", "chem"])
        XCTAssertEqual(terms[0].start, date(2026, 1, 5))
        XCTAssertEqual(terms[0].end, date(2026, 5, 1), "exclusive end: midnight after the last day")
    }
}
