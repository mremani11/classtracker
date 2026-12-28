import XCTest
import UserNotifications
import ClassDomain
@testable import ClassTracker

/// Breaks in the tracker's timetable, and the plan of what the phone says. (The rules themselves are tested in
/// the package.)
@MainActor
final class BreaksAndAlertsTests: XCTestCase {
    /// In the phone's own time zone, as in the app: the day in a class's id is the phone's.
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: m, day: d, hour: h, minute: min))!
    }

    private func day(_ m: Int, _ d: Int) -> CalendarDay { CalendarDay(year: 2027, month: m, day: d) }

    /// 9:00 to 9:50 on Mondays (2), Wednesdays and Fridays.
    private func meetings(_ classID: String = "bio", revision: Int = 0, hour: Int = 9) -> [ClassMeeting] {
        [2, 4, 6].map {
            ClassMeeting(id: "\(classID)#r\(revision)#d\($0)", className: "BIO 201", placeID: "", weekday: $0,
                         startMinute: hour * 60, endMinute: hour * 60 + 50, termStart: date(1, 4), termEnd: date(5, 1))
        }
    }

    private func readingWeek(now: Date) throws -> ClassBreaks {
        var breaks = ClassBreaks()
        try breaks.add(from: day(2, 15), to: day(2, 19), id: "rw", now: now, calendar: calendar)
        return breaks
    }

    // MARK: Breaks

    func testABreakTakesItsClassesOffAndNothingElse() throws {
        let now = date(2, 10, 12)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9), date(2, 17, 9), date(2, 19, 9)])
        XCTAssertEqual(schedule.occurrences(from: date(2, 12), days: 11, calendar: calendar).map(\.start), [date(2, 12, 9), date(2, 22, 9)])
        let once = schedule
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn, once.notOn, "every save goes over it again")
    }

    func testAClassThatHasStartedTodayStays() throws {
        let now = date(2, 15, 9, 10)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 17, 9), date(2, 19, 9)])
    }

    func testAnImportKeepsTheBreak() throws {
        let now = date(2, 10, 12)
        let breaks = try readingWeek(now: now)
        var old = Schedule(places: [], meetings: meetings())
        old.applyBreaks(breaks, now: now, calendar: calendar)
        // New times for one class, and a class that wasn't there.
        var new = Schedule(places: [], meetings: meetings(revision: 1, hour: 11) + meetings("econ", hour: 14))
        new.notOn = TimetableConversion.carriedMarks(old.notOn, into: new, now: now, calendar: calendar)
        XCTAssertEqual(new.notOn?.entries.map(\.breakID), ["rw", "rw", "rw"])
        new.applyBreaks(breaks, now: now, calendar: calendar)
        XCTAssertEqual(new.notOn?.entries.count, 6)
        XCTAssertEqual(new.occurrences(from: date(2, 13), days: 8, calendar: calendar), [])
    }

    func testOneClassPutBackOnStaysOn() throws {
        let now = date(2, 10, 12)
        var breaks = try readingWeek(now: now)
        breaks.putBackOn(classID: "bio", on: day(2, 17))
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(breaks, now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9), date(2, 19, 9)])
    }

    func testUndoGivesBackOnlyWhatIsntOver() throws {
        let now = date(2, 10, 12)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), now: now, calendar: calendar)
        let undone = schedule.undoBreak("rw", of: ClassBreaks(), at: date(2, 17, 9, 20), calendar: calendar)
        XCTAssertEqual(undone.back.map(\.scheduledStart), [date(2, 17, 9), date(2, 19, 9)])
        XCTAssertEqual(undone.stillOff, [])
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9)])
    }

    func testUndoingOneOfTwoOverlappingBreaksLeavesTheOther() throws {
        let now = date(2, 10, 12), during = date(2, 17, 9, 20)
        var breaks = try readingWeek(now: now)
        try breaks.add(from: day(2, 17), to: day(2, 24), id: "trip", now: now, calendar: calendar)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(breaks, now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.breakID), ["rw", "rw", "rw", "trip", "trip"])
        breaks.undo("rw", now: during, calendar: calendar)
        let undone = schedule.undoBreak("rw", of: breaks, at: during, calendar: calendar)
        XCTAssertEqual(undone.back, [])
        XCTAssertEqual(undone.stillOff.map(\.scheduledStart), [date(2, 17, 9), date(2, 19, 9)], "also the one that's on")
        XCTAssertEqual(schedule.notOn?.entries.map(\.breakID), ["rw", "trip", "trip", "trip", "trip"])
        // And then the other one.
        breaks.undo("trip", now: during, calendar: calendar)
        XCTAssertEqual(schedule.undoBreak("trip", of: breaks, at: during, calendar: calendar).back.count, 4)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 15, 9)])
    }

    func testWhatAnUndoSays() {
        XCTAssertEqual(BreakText.undone(back: 3, stillOff: 0), "Your classes are back on")
        XCTAssertEqual(BreakText.undone(back: 0, stillOff: 2), "Still off: another break covers these classes")
        XCTAssertEqual(BreakText.undone(back: 1, stillOff: 2), "1 back on, 2 still off for another break")
        XCTAssertEqual(BreakText.undone(back: 0, stillOff: 0), "That break is gone")
    }

    func testAClassWithAResultIsNeverTakenOff() throws {
        let now = date(2, 15, 8, 57)   // its photo can be taken since two minutes
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(try readingWeek(now: now), withResult: ["bio#r0#d2:20270215"], now: now, calendar: calendar)
        XCTAssertEqual(schedule.notOn?.entries.map(\.scheduledStart), [date(2, 17, 9), date(2, 19, 9)])
    }

    func testABreakTakesOnlyTheWeeksAClassMeets() throws {
        let now = date(2, 10, 12)
        var breaks = ClassBreaks()
        try breaks.add(from: day(2, 15), to: day(2, 28), id: "long", now: now, calendar: calendar)
        var fortnightly = meetings("lab"), exact = meetings("trip")
        for i in fortnightly.indices { fortnightly[i].recurrence = .everyTwoWeeks(anchor: day(2, 8)) }
        for i in exact.indices { exact[i].recurrence = .exactDates([day(2, 12), day(2, 19), day(3, 5)]) }
        var schedule = Schedule(places: [], meetings: fortnightly + exact)
        schedule.applyBreaks(breaks, now: now, calendar: calendar)
        let off = Dictionary(grouping: schedule.notOn?.entries ?? []) { TimetableConversion.classID(fromMeetingID: $0.meetingID) }
        XCTAssertEqual(off["lab"]?.map(\.scheduledStart), [date(2, 22, 9), date(2, 24, 9), date(2, 26, 9)])
        XCTAssertEqual(off["trip"]?.map(\.scheduledStart), [date(2, 19, 9)])
        XCTAssertEqual(schedule.occurrences(from: date(3, 1), days: 7, calendar: calendar).map(\.start), [date(3, 5, 9)])
    }

    // MARK: Breaks as they're saved

    /// 9:00 to 9:50 every day, saved as the tracker's own timetable. Puts everything back afterwards.
    private func withSavedTimetable(_ body: () throws -> Void) throws {
        let defaults = AppGroup.defaults
        let keys = ["schedule.v1", "visits.v1", ResolutionStore.savedKey, BreakStore.key, BreakStore.key + ".unreadable", LocationSetting.key, ResultBackfill.meetingsKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
            ClassReminders.reschedule()
        }
        for key in keys { defaults.removeObject(forKey: key) }
        LocationSetting.set(false)
        TrackingEngine.shared.schedule = Schedule(places: [], meetings: daily("bio"))
        try body()
    }

    private func daily(_ classID: String) -> [ClassMeeting] {
        (1...7).map { ClassMeeting(id: "\(classID)#r0#d\($0)", className: "BIO 201", placeID: "", weekday: $0, startMinute: 540, endMinute: 590,
                                   termStart: .distantPast, termEnd: .distantFuture) }
    }

    private func dayFromNow(_ days: Int) throws -> CalendarDay {
        CalendarDay(try XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: .now)), calendar: .current)
    }

    private var offDays: [CalendarDay] {
        (TrackingEngine.shared.schedule.notOn?.entries ?? []).map { CalendarDay($0.scheduledStart, calendar: .current) }
    }

    func testABreakIsSavedUndoneAndKeptThroughASave() throws {
        try withSavedTimetable {
            let engine = TrackingEngine.shared
            try BreakStore.add(from: dayFromNow(2), to: dayFromNow(5))
            XCTAssertEqual(offDays, try (2...5).map { try dayFromNow($0) })

            // One class of it is on after all, and the next save leaves it on.
            let entry = try XCTUnwrap(engine.schedule.notOn?.entries.first)
            try NotOnThisWeekStore.undo(entry.id)
            XCTAssertEqual(offDays, try (3...5).map { try dayFromNow($0) })
            var timetable = engine.schedule
            timetable.meetings += daily("econ")
            engine.schedule = timetable
            let off = Dictionary(grouping: engine.schedule.notOn?.entries ?? []) { TimetableConversion.classID(fromMeetingID: $0.meetingID) }
            XCTAssertEqual(off["bio"]?.count, 3)
            XCTAssertEqual(off["econ"]?.count, 4, "a class added later is off on all of them")

            // A second break over part of it takes those over.
            try BreakStore.add(from: dayFromNow(5), to: dayFromNow(6))
            let all = try XCTUnwrap(BreakStore.read()?.list)
            XCTAssertEqual(all.count, 2)
            let undone = try BreakStore.undo(all[0].id)
            XCTAssertEqual(undone.back, 5)
            XCTAssertEqual(undone.stillOff, 2)
            XCTAssertEqual(Set(offDays), Set(try (5...6).map { try dayFromNow($0) }))
            XCTAssertEqual(BreakStore.read()?.list.map(\.id), [all[1].id])
        }
    }

    /// Its start can be on the next day where the phone is now.
    func testPuttingAClassBackOnFarFromHome() throws {
        try withSavedTimetable {
            try BreakStore.add(from: dayFromNow(2), to: dayFromNow(5))
            var entry = try XCTUnwrap(TrackingEngine.shared.schedule.notOn?.entries.first)
            entry.scheduledStart += 86_400
            XCTAssertEqual(entry.day, try dayFromNow(2))
            try BreakStore.putBackOn(entry)
            let kept = try XCTUnwrap(BreakStore.read()?.list.first), classID = TimetableConversion.classID(fromMeetingID: entry.meetingID)
            XCTAssertFalse(kept.covers(classID: classID, on: try dayFromNow(2)))
            XCTAssertTrue(kept.covers(classID: classID, on: try dayFromNow(3)))
        }
    }

    func testBreaksThatCantBeReadChangeNothing() throws {
        try withSavedTimetable {
            try BreakStore.add(from: dayFromNow(2), to: dayFromNow(3))
            let garbage = Data("nonsense".utf8)
            AppGroup.defaults.set(garbage, forKey: BreakStore.key)
            XCTAssertThrowsError(try BreakStore.add(from: dayFromNow(4), to: dayFromNow(5))) { XCTAssertEqual($0 as? ClassBreakError, .unreadable) }
            XCTAssertThrowsError(try BreakStore.undo("x"))
            let timetable = TrackingEngine.shared.schedule
            TrackingEngine.shared.schedule = timetable
            XCTAssertEqual(offDays, try (2...3).map { try dayFromNow($0) }, "what is off stays off")
            XCTAssertEqual(AppGroup.defaults.data(forKey: BreakStore.key), garbage)
        }
    }

    func testAClassWithAResultCantBeMarkedOff() throws {
        try withSavedTimetable {
            let occ = try XCTUnwrap(TrackingEngine.shared.schedule.occurrences(from: .now, days: 3).last)
            var record = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start, scheduledEnd: occ.end)
            VisitStore.put(record)
            XCTAssertFalse(NotOnThisWeekStore.withResult.contains(occ.id), "watching isn't a result")
            record.status = .verified
            VisitStore.put(record)
            XCTAssertThrowsError(try NotOnThisWeekStore.mark(occ)) { XCTAssertEqual($0 as? NotOnThisWeekError, .hasResult) }
            XCTAssertFalse(NotOnThisWeekStore.isMarked(occ.id))
        }
    }

    // MARK: Results that can't be read

    func testResultsThatCantBeReadAreNotReplacedByMisses() throws {
        try withSavedTimetable {
            let defaults = AppGroup.defaults, copies = VisitStore.visitsKey + ".unreadable", since = VisitStore.visitsKey + ".lostUntil"
            let saved = [copies, since, ResultBackfill.lastRunKey].map { ($0, defaults.object(forKey: $0)) }
            defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
            for (key, _) in saved { defaults.removeObject(forKey: key) }
            let schedule = TrackingEngine.shared.schedule, now = Date.now
            let added = Dictionary(uniqueKeysWithValues: schedule.meetings.map { ($0.id, now.timeIntervalSince1970 - 30 * 86_400) })
            defaults.set(added, forKey: ResultBackfill.meetingsKey)
            defaults.set(now.timeIntervalSince1970 - 5 * 86_400, forKey: ResultBackfill.lastRunKey)
            let garbage = Data("nonsense".utf8)
            defaults.set(garbage, forKey: VisitStore.visitsKey)

            for locationOn in [false, true] {
                LocationSetting.set(locationOn)
                XCTAssertEqual(ResultBackfill.run(now: now), 0, "location \(locationOn)")
                XCTAssertEqual(defaults.data(forKey: VisitStore.visitsKey), garbage)
            }
            LocationSetting.set(false)

            // Classes from now on get theirs, and the lost ones stay unknown.
            let later = now.addingTimeInterval(2 * 86_400)
            XCTAssertGreaterThan(ResultBackfill.run(now: later), 0)
            XCTAssertTrue(VisitStore.all().values.allSatisfy { $0.scheduledEnd > now })
            let lost = try XCTUnwrap(LostData.results(now: later))
            XCTAssertEqual(lost.timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1)
            XCTAssertEqual(defaults.array(forKey: copies) as? [Data], [garbage])
        }
    }

    func testALostClassCanStillBeAnswered() throws {
        try withSavedTimetable {
            let defaults = AppGroup.defaults, extra = [VisitStore.visitsKey + ".unreadable", VisitStore.visitsKey + ".lostUntil", ResultBackfill.lastRunKey]
            let saved = extra.map { ($0, defaults.object(forKey: $0)) }
            defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
            for key in extra { defaults.removeObject(forKey: key) }
            let schedule = TrackingEngine.shared.schedule, now = Date.now
            let occ = try XCTUnwrap(schedule.occurrences(from: now.addingTimeInterval(-2 * 86_400), days: 3).last { $0.watchEnd < now })
            defaults.set(Data("nonsense".utf8), forKey: VisitStore.visitsKey)
            let lostUntil = try XCTUnwrap(LostData.results(now: now))
            func mine() -> [SessionSummary] {
                SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: schedule, memberID: "me",
                                         resolutions: ResolutionStore.shared.all(), countTestClasses: false, lostUntil: lostUntil, now: now)
            }
            XCTAssertEqual(mine(), [])
            // A minute before it's too late.
            XCTAssertTrue(ResolutionStore.shared.resolve(occ.id, note: "I was there", classEnd: occ.end, at: occ.end.addingTimeInterval(86_340)))
            ResultBackfill.run(now: now)
            XCTAssertEqual(mine(), [], "nothing is made up")
            ResultBackfill.makeResult(forAnswered: occ.id, start: occ.start, end: occ.end)
            XCTAssertEqual(mine().map(\.id), [occ.id])
            XCTAssertEqual(mine().first?.scoringState(at: now), .counted(attended: true))
        }
    }

    func testWhichClassesAreLost() throws {
        let schedule = Schedule(places: [], meetings: meetings()), all = schedule.occurrences(from: date(2, 1), days: 12, calendar: calendar)
        XCTAssertEqual(all.count, 6)
        func record(_ occ: ClassOccurrence, _ status: VisitRecord.Status) -> VisitRecord {
            var record = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start, scheduledEnd: occ.end)
            record.status = status
            return record
        }
        // Mon 1: known. Wed 3: no proof left. Fri 5: nothing left. Mon 8: never finished. Wed 10: after the loss.
        let records = [record(all[0], .verified), record(all[1], .unverified), record(all[3], .watching)]
        func lost(addedAt: Date, until: Date?) -> [Date] {
            SessionAdapter.lost(mine: [all[0].id], records: records, schedule: schedule,
                                addedAt: Dictionary(uniqueKeysWithValues: schedule.meetings.map { ($0.id, addedAt) }), memberID: "me",
                                lostUntil: until, countTestClasses: false, calendar: calendar).map(\.scheduledStart).sorted()
        }
        XCTAssertEqual(lost(addedAt: date(2, 1), until: date(2, 9)), [date(2, 3, 9), date(2, 5, 9)])
        XCTAssertEqual(lost(addedAt: date(2, 4), until: date(2, 9)), [date(2, 3, 9), date(2, 5, 9)], "a record says it counted")
        XCTAssertEqual(lost(addedAt: date(2, 6), until: date(2, 9)), [date(2, 3, 9)])
        XCTAssertEqual(lost(addedAt: date(2, 1), until: nil), [])
    }

    func testNothingIsKnownBeforeTheFirstLoad() {
        XCTAssertEqual(AppDataModel().results, .notLoaded)
    }

    func testLostAnswersAndPhotosDontMakeAMiss() throws {
        let schedule = Schedule(places: [], meetings: meetings()), now = date(2, 12, 12)
        let records = try [date(2, 8), date(2, 10)].map { day -> VisitRecord in
            let occ = try XCTUnwrap(schedule.occurrences(on: day, calendar: calendar).first)
            var record = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start, scheduledEnd: occ.end)
            record.status = .unverified
            return record
        }
        func mine(_ lostUntil: Date?) -> [Date] {
            SessionAdapter.summaries(records: records, schedule: schedule, memberID: "me", resolutions: [:], countTestClasses: false,
                                     lostUntil: lostUntil, now: now, calendar: calendar).map(\.scheduledStart)
        }
        XCTAssertEqual(mine(nil).count, 2)
        XCTAssertEqual(mine(date(2, 9)), [date(2, 10, 9)])
        XCTAssertEqual(mine(now), [])
    }

    func testAPhotoListSetAsideIsRemembered() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(PhotoStore(directory: directory).listLostUntil(now: .now))
        try Data("nonsense".utf8).write(to: directory.appendingPathComponent("photos.json"))
        let store = PhotoStore(directory: directory), now = Date.now
        XCTAssertEqual(store.listLostUntil(now: now), now, "not read yet")
        store.recoverIndex()
        XCTAssertNotNil(store.listLostUntil(now: .distantFuture))
        XCTAssertNotEqual(store.listLostUntil(now: .distantFuture), .distantFuture)
        XCTAssertNotNil(PhotoStore(directory: directory).listLostUntil(now: .now), "also after a relaunch")
    }

    func testNoQuestionAboutAClassWhoseResultIsLost() {
        let now = date(2, 10, 9, 55)
        var facts = ClassReminders.Facts()
        facts.lostUntil = now
        let plan = self.plan(Schedule(places: [], meetings: meetings()), facts, now: now)
        XCTAssertEqual(times(plan, .question).first, date(2, 12, 10, 5))
        XCTAssertFalse(plan.openQuestions.contains("bio#r0#d4:20270210"))
    }

    // MARK: Answers

    func testAnAnswerIsKeptForADayAndIMissedItToo() throws {
        let suite = "test.answers.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ResolutionStore(defaults: defaults), end = date(2, 10, 9, 50)
        XCTAssertFalse(store.resolve("a", note: "there", classEnd: end, at: date(2, 11, 9, 50)))
        XCTAssertFalse(store.resolveMissed("a", classEnd: end, at: date(2, 11, 9, 50)))
        XCTAssertNil(store.get("a"), "too late: nothing is saved")

        XCTAssertTrue(store.resolveMissed("a", classEnd: end, at: date(2, 10, 12)))
        XCTAssertEqual(ClassReminders.settled(records: [:], resolutions: store.all()), ["a"], "no more questions")
        let start = date(2, 10, 9)
        let summary = SessionSummary(id: "a", memberID: "me", classID: "bio", classLabel: "BIO 201", scheduledStart: start, scheduledEnd: end,
                                     minutesPresent: 0, status: .unverified)
        XCTAssertEqual(SessionAdapter.apply(store.get("a"), to: summary), summary, "it scores like no answer")

        XCTAssertTrue(store.resolve("a", note: "I was there after all", classEnd: end, at: date(2, 10, 13)))
        XCTAssertNil(store.get("a")?.missed)
        XCTAssertEqual(SessionAdapter.apply(store.get("a"), to: summary).resolutionNote, "I was there after all")
    }

    func testAnswersSavedBeforeStillRead() throws {
        let old = #"{"a":{"note":"phone died","updatedAt":0}}"#
        XCTAssertEqual(try JSONDecoder().decode([String: SessionResolution].self, from: Data(old.utf8))["a"]?.note, "phone died")
    }

    func testBreaksThatCantBeReadAreNotNone() throws {
        let suite = "test.breaks.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(BreakStore.read(from: defaults), ClassBreaks())
        let garbage = Data("nonsense".utf8)
        defaults.set(garbage, forKey: BreakStore.key)
        XCTAssertNil(BreakStore.read(from: defaults))
        XCTAssertEqual(defaults.data(forKey: BreakStore.key), garbage, "still there")
        XCTAssertTrue(SavedJSON.isUnreadable(ClassBreaks.self, key: BreakStore.key, in: defaults))
        XCTAssertFalse(SavedJSON.isUnreadable(ClassBreaks.self, key: "nothing", in: defaults))
    }

    // MARK: Alerts

    private func plan(_ schedule: Schedule, _ facts: ClassReminders.Facts = .init(), now: Date) -> ClassReminders.Plan {
        ClassReminders.plan(schedule, facts: facts, now: now, calendar: calendar)
    }

    private func times(_ plan: ClassReminders.Plan, _ kind: PlannedAlert.Kind) -> [Date] {
        plan.alerts.filter { $0.kind == kind }.map(\.fireAt)
    }

    func testRemindersReachWeeksAhead() throws {
        let now = date(2, 10, 12)
        let starts = times(plan(Schedule(places: [], meetings: meetings()), now: now), .classStart)
        XCTAssertGreaterThan(try XCTUnwrap(starts.last), now.addingTimeInterval(30 * 86_400))
    }

    func testABreakIsQuietAndTheFirstDayBackIsAnnounced() throws {
        let now = date(2, 10, 12)
        var facts = ClassReminders.Facts()
        facts.breaks = try readingWeek(now: now)
        var schedule = Schedule(places: [], meetings: meetings())
        schedule.applyBreaks(facts.breaks, now: now, calendar: calendar)
        let plan = self.plan(schedule, facts, now: now)
        XCTAssertEqual(times(plan, .backToClass), [date(2, 21, 18)])
        let week = date(2, 15)...date(2, 20)
        XCTAssertFalse((times(plan, .classStart) + times(plan, .question)).contains { week.contains($0) })
        XCTAssertTrue(times(plan, .classStart).contains(date(2, 22, 9)))
    }

    func testOneQuestionPerClassAndNoneThatIsSettled() throws {
        let schedule = Schedule(places: [], meetings: meetings())
        let now = date(2, 10, 9, 55)   // BIO 201 just ended
        let id = "bio#r0#d4:20270210"
        XCTAssertEqual(times(plan(schedule, now: now), .question).first, date(2, 10, 10, 5))
        XCTAssertTrue(plan(schedule, now: now).openQuestions.contains(id))
        let settled: [(inout ClassReminders.Facts) -> Void] = [
            { $0.photographed = [id] }, { $0.settled = [id] }, { $0.cancelled = [id] }, { $0.addedAt = ["bio#r0#d4": now] },
        ]
        for change in settled {
            var facts = ClassReminders.Facts()
            change(&facts)
            let plan = self.plan(schedule, facts, now: now)
            XCTAssertEqual(times(plan, .question).first, date(2, 12, 10, 5))
            XCTAssertFalse(plan.openQuestions.contains(id), "also gone from the Lock Screen")
        }
        var asked = ClassReminders.Facts()
        asked.asked = [id]
        XCTAssertEqual(times(plan(schedule, asked, now: now), .question).first, date(2, 12, 10, 5))
        XCTAssertTrue(plan(schedule, asked, now: now).openQuestions.contains(id), "the one that came stays until it's answered")
        XCTAssertFalse(plan(schedule, now: date(2, 11, 10)).openQuestions.contains(id), "a day later it's too late")
        var off = schedule
        let occ = try XCTUnwrap(schedule.occurrences(on: date(2, 10), calendar: calendar).first)
        XCTAssertEqual(occ.id, id)
        try off.markNotOn(occ, at: date(2, 10, 8))
        XCTAssertFalse(plan(off, now: now).openQuestions.contains(id))
    }

    func testAnswersThatCantBeReadLeaveTheQuestionsAlone() {
        var facts = ClassReminders.Facts()
        facts.canTellAnswers = false
        let plan = self.plan(Schedule(places: [], meetings: meetings()), facts, now: date(2, 10, 12))
        XCTAssertEqual(plan.keeps, [.question])
        XCTAssertEqual(times(plan, .question), [])
        XCTAssertLessThanOrEqual(plan.alerts.count, AlertPlan.limit - AlertPlan.questionLimit, "room for the ones that stay")
    }

    func testBreaksOrCrewFactsThatCantBeReadLeaveTheirAlertsAlone() throws {
        let schedule = Schedule(places: [], meetings: meetings()), now = date(2, 10, 12)
        var facts = ClassReminders.Facts()
        facts.canTellBreaks = false
        XCTAssertEqual(plan(schedule, facts, now: now).keeps, [.backToClass])
        XCTAssertFalse(times(plan(schedule, facts, now: now), .question).isEmpty, "the rest goes on")
        facts = ClassReminders.Facts()
        facts.canTellCrew = false
        let noCrew = plan(schedule, facts, now: now)
        XCTAssertEqual(noCrew.keeps, [.question, .recap], "one of them may be cancelled")
        XCTAssertEqual(times(noCrew, .question), [])
        XCTAssertFalse(times(noCrew, .classStart).isEmpty)
        XCTAssertLessThanOrEqual(noCrew.alerts.count, AlertPlan.limit - AlertPlan.questionLimit - AlertPlan.rareLimit)
    }

    /// 9:00, 10:00 and 11:00 on Monday, Wednesday and Friday.
    private var fullDays: Schedule { Schedule(places: [], meetings: meetings("a") + meetings("b", hour: 10) + meetings("c", hour: 11)) }

    func testNoAlertComesDuringAClass() {
        let now = date(2, 10, 8, 50)
        var facts = ClassReminders.Facts()
        facts.photographed = ["b#r0#d4:20270210"]   // I'm in it, with or without a photo
        facts.recapWeeks = [date(2, 8)]
        let plan = self.plan(fullDays, facts, now: now)
        XCTAssertEqual(times(plan, .question).prefix(2), [date(2, 10, 10, 55), date(2, 10, 12, 5)], "between two classes, not in one")
        let others = plan.alerts.filter { $0.kind != .classStart }.map(\.fireAt)
        let classes = fullDays.occurrences(from: now, days: 60, calendar: calendar)
        XCTAssertFalse(others.contains { time in classes.contains { $0.start <= time && time < $0.end } })
        XCTAssertEqual(times(plan, .classStart).first, date(2, 10, 9), "these stay as they are")
        // Early on Monday there is one at 8:30.
        let early = Schedule(places: [], meetings: [ClassMeeting(id: "e#r0#d2", className: "E", placeID: "", weekday: 2, startMinute: 510, endMinute: 560,
                                                                 termStart: date(1, 4), termEnd: date(5, 1))])
        XCTAssertEqual(times(self.plan(early, facts, now: now), .recap), [date(2, 15, 9, 25)])
    }

    func testFewQuestionsAndTheRestIsForClassStarts() {
        let now = date(2, 10, 8, 50)
        var facts = ClassReminders.Facts()
        facts.opened = now
        let plan = self.plan(fullDays, facts, now: now)
        XCTAssertEqual(times(plan, .question).count, 3)
        XCTAssertEqual(times(plan, .classStart).count, 57)
        // They came, and the app stayed closed.
        facts.askedAt = times(plan, .question)
        facts.asked = Set(plan.alerts.filter { $0.kind == .question }.map(\.key))
        let later = date(2, 15, 8)
        XCTAssertEqual(times(self.plan(fullDays, facts, now: later), .question), [])
        facts.opened = later
        XCTAssertEqual(times(self.plan(fullDays, facts, now: later), .question).count, 3)
    }

    func testWhichClassesAreAskedAboutIsRemembered() {
        let now = date(2, 10, 12)
        let before = ["shown": now.timeIntervalSince1970 - 60, "coming": now.timeIntervalSince1970 + 60, "old": now.timeIntervalSince1970 - 8 * 86_400]
        let after = ClassReminders.askedAfter(before, planning: [PlannedAlert(kind: .question, key: "next", fireAt: date(2, 12, 10))],
                                              opened: now, now: now)
        XCTAssertEqual(Set(after.keys), ["shown", "next"], "one that is no longer planned never came")
        let closed = ClassReminders.askedAfter(before, planning: [], opened: now.addingTimeInterval(-9 * 86_400), now: now)
        XCTAssertEqual(Set(closed.keys), ["shown", "old"], "unanswered since the app was last opened")
    }

    func testTheRecapOnlyWhenThereIsOne() {
        let schedule = Schedule(places: [], meetings: meetings()), now = date(2, 10, 12)
        XCTAssertEqual(times(plan(schedule, now: now), .recap), [])
        var facts = ClassReminders.Facts()
        facts.recapWeeks = [date(2, 1), date(2, 8)]
        XCTAssertEqual(times(plan(schedule, facts, now: now), .recap), [date(2, 15, 8, 45)], "last week's time has been")
        XCTAssertEqual(plan(schedule, facts, now: now).openRecaps.count, 2)
        facts.asks = false
        XCTAssertEqual(times(plan(schedule, facts, now: now), .recap), [], "nobody's week")
    }

    func testEachAlertOpensItsOwnThing() throws {
        let schedule = Schedule(places: [], meetings: meetings())
        let occ = try XCTUnwrap(schedule.occurrences(on: date(2, 10), calendar: calendar).first)
        func info(_ kind: PlannedAlert.Kind) throws -> [AnyHashable: Any] {
            let request = try XCTUnwrap(ClassReminders.request(for: PlannedAlert(kind: kind, key: occ.id, fireAt: occ.end), about: occ, calendar: calendar))
            return request.content.userInfo
        }
        XCTAssertEqual(ClassReminders.occurrenceID(from: try info(.classStart)), occ.id)
        XCTAssertNil(ClassReminders.occurrenceID(from: try info(.question)), "no camera: the class is over")
        XCTAssertEqual(try info(.question)[ClassReminders.questionKey] as? String, occ.id)
        XCTAssertNotNil(try info(.recap)[ClassReminders.recapKey])
        XCTAssertTrue(try info(.backToClass).isEmpty, "just opens the app")
    }
}
