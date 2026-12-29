import XCTest
import ClassDomain
@testable import ClassTracker

/// `TrackingEngine.reconcile` with location on: Missed only for a class it could have seen.
@MainActor
final class ReconcileTests: XCTestCase {
    private var saved: [String: Any] = [:]

    override func setUp() async throws { saved = AppGroup.defaults.dictionaryRepresentation() }

    override func tearDown() async throws {
        let defaults = AppGroup.defaults
        for key in ["schedule.v1", "visits.v1", "heartbeat.v1", "pushReadings.v1", LocationSetting.key, ResultBackfill.meetingsKey, ResultBackfill.lastRunKey,
                    ResolutionStore.savedKey, ResolutionStore.savedKey + ".unreadable", ResolutionStore.savedKey + ".lostUntil",
                    ClassReminders.crewKey] {
            defaults.set(saved[key], forKey: key)
        }
    }

    func testAClassItCouldNotSeeEndsUnsure() throws {
        let calendar = Calendar.current, now = Date()
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)))
        func meeting(_ id: String, place: String) -> ClassMeeting {
            ClassMeeting(id: id, className: id, placeID: place, weekday: calendar.component(.weekday, from: yesterday),
                         startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        }
        let schedule = Schedule(places: [WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 42, longitude: -71, radius: 150)],
                                meetings: [meeting("placed", place: "sci"), meeting("imported", place: ClassMeeting.noPlaceID),
                                           meeting("undone", place: "sci"), meeting("silent", place: "sci"), meeting("still", place: "sci")])
        let occurrences = Dictionary(uniqueKeysWithValues: schedule.occurrences(on: yesterday).map { ($0.meeting.id, $0) })
        let undone = try XCTUnwrap(occurrences["undone"]), placed = try XCTUnwrap(occurrences["placed"])
        let silent = try XCTUnwrap(occurrences["silent"]), still = try XCTUnwrap(occurrences["still"])

        // Written straight to the store, so no region or reminder is registered by the test.
        let defaults = AppGroup.defaults
        defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
        defaults.set(nil, forKey: "visits.v1")
        defaults.set(nil, forKey: ResultBackfill.meetingsKey)
        LocationSetting.set(true)
        // Awake during all of them. One was read the whole time, one never, and one only when I came in.
        for minute in stride(from: 0.0, through: 50, by: 5) { VisitStore.heartbeat(placed.start.addingTimeInterval(minute * 60)) }
        func reading(_ occ: ClassOccurrence, _ minute: Double, lat: Double) -> [String: Any] {
            ["occurrenceID": occ.id, "t": occ.start.addingTimeInterval(minute * 60).timeIntervalSince1970, "lat": lat, "lon": -71.0, "acc": 10.0]
        }
        defaults.set(stride(from: 0.0, through: 50, by: 5).map { reading(placed, $0, lat: 43) } + [reading(still, -8, lat: 42)],
                     forKey: "pushReadings.v1")
        let entry = NotOnThisWeek.Entry(id: undone.id, meetingID: "undone", scheduledStart: undone.start, scheduledEnd: undone.end,
                                        markedAt: undone.start.addingTimeInterval(-3600))
        VisitStore.put(try XCTUnwrap(NotOnThisWeekStore.partUnwatchedRecord(entry, existing: nil, undoneAt: undone.halfwayPoint)))

        TrackingEngine.shared.reconcile(now: now)
        XCTAssertEqual(VisitStore.get(placed.id)?.status, .missed, "seen elsewhere from start to end")
        XCTAssertEqual(VisitStore.get(silent.id)?.status, .unverified, "no reading at all")
        XCTAssertEqual(VisitStore.get(still.id)?.status, .unverified, "there early, then nothing more was read")
        XCTAssertNotNil(VisitStore.get(still.id)?.arrival)
        XCTAssertEqual(VisitStore.get(try XCTUnwrap(occurrences["imported"]).id)?.status, .unverified, "no place: a photo decides")
        XCTAssertEqual(VisitStore.get(undone.id)?.status, .unverified, "put back on halfway through")

        // Unsure, then Missed after 24 h, or attended with a photo.
        let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: schedule, memberID: "me",
                                            resolutions: [:], countTestClasses: false, now: now)
        let imported = try XCTUnwrap(mine.first { $0.classID == "imported" })
        XCTAssertTrue(imported.isPending(at: imported.scheduledEnd.addingTimeInterval(23 * 3600)))
        XCTAssertEqual(imported.effectiveStatus(at: imported.scheduledEnd.addingTimeInterval(25 * 3600)), .missed)
    }

    /// Seen leaving, then nothing: I may have come back.
    func testSeenLeavingAndThenNothingIsUnsure() throws {
        let away: [(String, inside: [Double], outside: [Double])] = [
            ("before class", [-9, -5], [-4, 0, 3]), ("just after the start", [-5, 0, 4], [5, 9]),
        ]
        for (when, inside, outside) in away {
            let occ = try lateClass(locationOn: true, addedLate: false).occ
            func reading(_ minute: Double, lat: Double) -> [String: Any] {
                ["occurrenceID": occ.id, "t": occ.start.addingTimeInterval(minute * 60).timeIntervalSince1970, "lat": lat, "lon": -71.0, "acc": 10.0]
            }
            let readings = inside.map { reading($0, lat: 42) } + outside.map { reading($0, lat: 43) }
            AppGroup.defaults.set(readings, forKey: "pushReadings.v1")
            TrackingEngine.shared.reconcile()
            let record = try XCTUnwrap(VisitStore.get(occ.id))
            XCTAssertNotNil(record.leftAt, when)
            XCTAssertEqual(record.status, .unverified, when)
            // Watched until the end, it is a miss.
            VisitStore.put(VisitRecord(occurrenceID: occ.id, meetingID: "late", scheduledStart: occ.start, scheduledEnd: occ.end))
            AppGroup.defaults.set(readings + stride(from: 10.0, through: 50, by: 10).map { reading($0, lat: 43) }, forKey: "pushReadings.v1")
            TrackingEngine.shared.reconcile()
            XCTAssertEqual(VisitStore.get(occ.id)?.status, .missed, when)
        }
    }

    // MARK: Added to the timetable after it started

    private struct Late { var schedule: Schedule; var occ: ClassOccurrence; var entry: NotOnThisWeek.Entry }

    /// Yesterday's class, added to the timetable halfway through (`addedLate`) or long before, with the
    /// store set up as the app would have it.
    private func lateClass(locationOn: Bool, addedLate: Bool = true) throws -> Late {
        let calendar = Calendar.current
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        let meeting = ClassMeeting(id: "late", className: "Late", placeID: "sci", weekday: calendar.component(.weekday, from: yesterday),
                                   startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        let schedule = Schedule(places: [WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 42, longitude: -71, radius: 150)],
                                meetings: [meeting])
        let occ = try XCTUnwrap(schedule.occurrences(on: yesterday).first)
        let added = addedLate ? occ.halfwayPoint : occ.start.addingTimeInterval(-7 * 86_400)
        let defaults = AppGroup.defaults
        defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
        for key in ["visits.v1", "heartbeat.v1", "pushReadings.v1"] { defaults.removeObject(forKey: key) }
        defaults.set(["late": added.timeIntervalSince1970], forKey: ResultBackfill.meetingsKey)
        defaults.set(occ.start.addingTimeInterval(-86_400).timeIntervalSince1970, forKey: ResultBackfill.lastRunKey)
        LocationSetting.set(locationOn)
        return Late(schedule: schedule, occ: occ,
                    entry: .init(id: occ.id, meetingID: "late", scheduledStart: occ.start, scheduledEnd: occ.end, markedAt: added))
    }

    private func reading(_ occ: ClassOccurrence, at date: Date, inside: Bool) {
        AppGroup.defaults.set([["occurrenceID": occ.id, "t": date.timeIntervalSince1970, "lat": inside ? 42.0 : 43.0,
                                "lon": -71.0, "acc": 10.0] as [String: Any]], forKey: "pushReadings.v1")
    }

    func testALateUndoOfAClassAddedAfterItStartedKeepsItsPhoto() throws {
        for locationOn in [false, true] {
            let late = try lateClass(locationOn: locationOn)
            let undone = late.occ.halfwayPoint.addingTimeInterval(300)
            XCTAssertNil(NotOnThisWeekStore.recordAfterUndo(late.entry, undoneAt: undone), "location \(locationOn)")

            // The tracker looks at it again after the undo, and I'm somewhere else.
            if locationOn { reading(late.occ, at: undone.addingTimeInterval(60), inside: false) }
            ResultBackfill.run()
            XCTAssertNil(VisitStore.get(late.occ.id), "no result, so never Missed (location \(locationOn))")

            let photo = PhotoRecord(id: "p", occurrenceID: late.occ.id, classID: "late", className: "Late", takenAt: undone,
                                    archiveBytes: 1, shareBytes: 1)
            let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: late.schedule, memberID: "me",
                                                resolutions: [:], countTestClasses: false, classPhotos: [photo])
            XCTAssertEqual(mine.map(\.photoID), ["p"], "the photo counts it (location \(locationOn))")
        }
    }

    func testALateUndoOfAnOrdinaryClassStillEndsUnsure() throws {
        for locationOn in [false, true] {
            let late = try lateClass(locationOn: locationOn, addedLate: false)
            let record = NotOnThisWeekStore.recordAfterUndo(late.entry, undoneAt: late.occ.halfwayPoint)
            XCTAssertEqual(record?.partUnwatched, locationOn ? true : nil)
            if let record { VisitStore.put(record) }
            VisitStore.heartbeat(late.occ.halfwayPoint.addingTimeInterval(60))
            ResultBackfill.run()
            XCTAssertEqual(VisitStore.get(late.occ.id)?.status, .unverified, "location \(locationOn)")
        }
    }

    /// The Snap button is gone by then, so the tabs don't notice.
    func testAClassWithAPhotoGetsItsResultWhenItEndsWithTheAppOpen() throws {
        let late = try lateClass(locationOn: false, addedLate: false)
        let closes = late.occ.end.addingTimeInterval(CheckInGate.closesAfter)
        let watcher = ClassEndWatcher(since: late.occ.end)
        XCTAssertFalse(watcher.check(now: closes.addingTimeInterval(-10)))
        XCTAssertNil(VisitStore.get(late.occ.id))
        // Between two looks: the photo comes in, and the class ends.
        let photo = PhotoRecord(id: "p", occurrenceID: late.occ.id, classID: "late", className: "Late",
                                takenAt: closes.addingTimeInterval(-3), archiveBytes: 1, shareBytes: 1)
        XCTAssertNil(CheckInGate.evaluate(occurrenceID: nil, schedule: late.schedule, records: [:], photographed: [late.occ.id],
                                          now: photo.takenAt, calendar: .current).occurrence, "no Snap button")
        let after = closes.addingTimeInterval(5)
        XCTAssertTrue(watcher.check(now: after))
        XCTAssertEqual(VisitStore.get(late.occ.id)?.status, .unverified)
        let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: late.schedule, memberID: "me",
                                            resolutions: [:], countTestClasses: false, classPhotos: [photo], now: after)
        XCTAssertEqual(mine.map(\.photoID), ["p"])
        XCTAssertFalse(watcher.check(now: after.addingTimeInterval(15)), "once")
    }

    /// Until 23:58 yesterday: its camera closes at 0:03 today.
    func testAClassThatEndsJustBeforeMidnightGetsItsResult() throws {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let meeting = ClassMeeting(id: "late", className: "Late", placeID: ClassMeeting.noPlaceID, weekday: calendar.component(.weekday, from: yesterday),
                                   startMinute: 1380, endMinute: 1438, termStart: .distantPast, termEnd: .distantFuture)
        let schedule = Schedule(places: [], meetings: [meeting])
        let occ = try XCTUnwrap(schedule.occurrences(on: yesterday).first)
        let defaults = AppGroup.defaults
        for before in [-180, 60] as [TimeInterval] {   // the look before was yesterday, or already today
            defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
            defaults.removeObject(forKey: "visits.v1")
            defaults.set(["late": yesterday.addingTimeInterval(-7 * 86_400).timeIntervalSince1970], forKey: ResultBackfill.meetingsKey)
            defaults.set(occ.start.timeIntervalSince1970, forKey: ResultBackfill.lastRunKey)
            LocationSetting.set(false)
            let watcher = ClassEndWatcher(since: today.addingTimeInterval(before))
            XCTAssertFalse(watcher.check(now: today.addingTimeInterval(120)))
            XCTAssertNil(VisitStore.get(occ.id))
            XCTAssertTrue(watcher.check(now: today.addingTimeInterval(190)), "since \(before)")
            XCTAssertEqual(VisitStore.get(occ.id)?.status, .unverified)
        }
    }

    func testARecordTheTrackerAlreadyHadIsAlwaysFlagged() throws {
        for locationOn in [false, true] {
            let late = try lateClass(locationOn: locationOn)
            VisitStore.put(VisitRecord(occurrenceID: late.occ.id, meetingID: "late", scheduledStart: late.occ.start,
                                       scheduledEnd: late.occ.end))
            XCTAssertEqual(NotOnThisWeekStore.recordAfterUndo(late.entry, undoneAt: late.occ.halfwayPoint)?.partUnwatched, true)
        }
    }

    func testBeingThereForTheEndOfAClassAddedLateIsNeverMissed() throws {
        let late = try lateClass(locationOn: true)
        reading(late.occ, at: late.occ.end.addingTimeInterval(-300), inside: true)
        TrackingEngine.shared.reconcile()
        let record = try XCTUnwrap(VisitStore.get(late.occ.id))
        XCTAssertNotNil(record.arrival)
        XCTAssertEqual(record.status, .unverified)
    }

    // MARK: Closed by iOS before the record was done

    /// Classes of Monday 4 January 2027 and one of 21 December, opened again on Friday the 8th: too late for the tracker.
    func testAClassTheAppNeverFinishedGetsItsResultOnce() throws {
        let calendar = Calendar.current
        func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
        }
        let monday = try date(2027, 1, 4), friday = try date(2027, 1, 8), before = try date(2026, 12, 21)
        let ids = ["half", "under", "trip", "photo", "off", "never"]
        var schedule = Schedule(meetings: ids.map {
            ClassMeeting(id: $0, className: $0, placeID: "sci", weekday: calendar.component(.weekday, from: monday),
                         startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        })
        let classes = Dictionary(uniqueKeysWithValues: schedule.occurrences(on: monday).map { ($0.meeting.id, $0) })
        let old = try XCTUnwrap(schedule.occurrences(on: before).first { $0.meeting.id == "half" })
        try schedule.markNotOn(try XCTUnwrap(classes["off"]), at: before)
        let defaults = AppGroup.defaults
        for locationOn in [true, false] {
            defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
            for key in ["visits.v1", "heartbeat.v1", "pushReadings.v1"] { defaults.removeObject(forKey: key) }
            defaults.set(Dictionary(uniqueKeysWithValues: ids.map { ($0, before.addingTimeInterval(-30 * 86_400).timeIntervalSince1970) }),
                         forKey: ResultBackfill.meetingsKey)
            // It ran since, and left them.
            defaults.set(friday.addingTimeInterval(-3600).timeIntervalSince1970, forKey: ResultBackfill.lastRunKey)
            LocationSetting.set(locationOn)
            func seen(_ occ: ClassOccurrence, _ minutes: Double, moved: TimeInterval = 0) {
                let start = occ.start.addingTimeInterval(moved)
                var record = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: start, scheduledEnd: occ.end.addingTimeInterval(moved))
                record.arrival = start
                record.intervals = [ClassTracker.PresenceInterval(start: start, end: start.addingTimeInterval(minutes * 60))]
                VisitStore.put(record)
            }
            seen(try XCTUnwrap(classes["half"]), 25)
            seen(try XCTUnwrap(classes["under"]), 24)
            seen(try XCTUnwrap(classes["trip"]), 25, moved: -6 * 3600)   // recorded in another time zone
            seen(try XCTUnwrap(classes["photo"]), 5)
            seen(try XCTUnwrap(classes["off"]), 50)
            seen(old, 50)

            XCTAssertEqual(ResultBackfill.run(now: friday), 4, "location \(locationOn)")
            func status(_ id: String) -> VisitRecord.Status? { classes[id].flatMap { VisitStore.get($0.id)?.status } }
            XCTAssertEqual(ids.map { status($0) }, [.verified, .unverified, .verified, .unverified, .watching, nil], "location \(locationOn)")
            XCTAssertEqual(VisitStore.get(old.id)?.status, .watching, "a week that was over by 28 December stays")
            XCTAssertEqual(ResultBackfill.run(now: friday.addingTimeInterval(60)), 0, "once")

            let photo = PhotoRecord(id: "p", occurrenceID: try XCTUnwrap(classes["photo"]).id, classID: "photo", className: "photo",
                                    takenAt: try XCTUnwrap(classes["photo"]).start, archiveBytes: 1, shareBytes: 1)
            let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: schedule, memberID: "me", resolutions: [:],
                                                countTestClasses: false, classPhotos: [photo], now: friday)
            XCTAssertEqual(Set(mine.map(\.id)).count, mine.count, "nothing twice")
            func counts(_ id: String) -> ScoringState? { mine.first { $0.classID == id }?.scoringState(at: friday) }
            XCTAssertEqual(ids.map { counts($0) }, [.counted(attended: true), .counted(attended: false), .counted(attended: true),
                                             .counted(attended: true), .cancelled, nil])
            XCTAssertNil(mine.first { $0.id == old.id })
        }
    }

    /// A class on this day at 10:00 with one meeting, seen from the start for some minutes and then no more.
    private func closed(on day: DateComponents, seen minutes: Double) throws -> ClassOccurrence {
        let calendar = Calendar.current
        let date = try XCTUnwrap(calendar.date(from: day))
        let meeting = ClassMeeting(id: "closed", className: "Closed", placeID: "sci", weekday: calendar.component(.weekday, from: date),
                                   startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        let schedule = Schedule(places: [WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 42, longitude: -71, radius: 150)],
                                meetings: [meeting])
        let occ = try XCTUnwrap(schedule.occurrences(on: date).first)
        let defaults = AppGroup.defaults
        defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
        for key in ["visits.v1", "heartbeat.v1", "pushReadings.v1", ResolutionStore.savedKey, ClassReminders.crewKey] { defaults.removeObject(forKey: key) }
        defaults.set(["closed": occ.start.addingTimeInterval(-30 * 86_400).timeIntervalSince1970], forKey: ResultBackfill.meetingsKey)
        defaults.set(occ.start.timeIntervalSince1970, forKey: ResultBackfill.lastRunKey)
        LocationSetting.set(true)
        var record = VisitRecord(occurrenceID: occ.id, meetingID: "closed", scheduledStart: occ.start, scheduledEnd: occ.end)
        record.arrival = occ.start
        record.lastInside = occ.start.addingTimeInterval(minutes * 60)
        record.intervals = [ClassTracker.PresenceInterval(start: occ.start, end: occ.start.addingTimeInterval(minutes * 60))]
        VisitStore.put(record)
        return occ
    }

    func testWhenTheAppIsOpenedAgainMakesNoDifference() throws {
        for (seen, expected) in [(24.0, VisitRecord.Status.unverified), (25, .verified)] {
            for hours in [1.0, 20, 47, 100, 500] {
                let occ = try closed(on: DateComponents(year: 2027, month: 1, day: 5), seen: seen)
                ResultBackfill.run(now: occ.end.addingTimeInterval(hours * 3600))
                let record = try XCTUnwrap(VisitStore.get(occ.id))
                XCTAssertEqual(record.status, expected, "\(seen) min, opened after \(hours) h")
                XCTAssertEqual(record.minutesPresent, Int(seen), "no minutes are added")
            }
        }
    }

    func testAClassFromBeforeTheRuleIsStillTakenAsThereUntilTheEnd() throws {
        let occ = try closed(on: DateComponents(year: 2026, month: 12, day: 27), seen: 10)
        TrackingEngine.shared.reconcile(now: occ.end.addingTimeInterval(20 * 3600))
        XCTAssertEqual(VisitStore.get(occ.id)?.status, .estimated)
        XCTAssertEqual(VisitStore.get(occ.id)?.minutesPresent, 50)
    }

    private let tuesday = DateComponents(year: 2027, month: 1, day: 5), science = "building:sci"

    /// The app is started again, reads these positions first (minutes after the start), and then hears that I left.
    private func leave(_ occ: ClassOccurrence, at minute: Double, readings: [(minute: Double, inside: Bool)] = []) -> Bool {
        let engine = TrackingEngine.shared, left = occ.start.addingTimeInterval(minute * 60)
        engine.rememberOpenClasses()
        AppGroup.defaults.set(readings.map { reading in
            ["occurrenceID": occ.id, "t": occ.start.addingTimeInterval(reading.minute * 60).timeIntervalSince1970,
             "lat": reading.inside ? 42.0 : 43.0, "lon": -71.0, "acc": 10.0] as [String: Any]
        }, forKey: "pushReadings.v1")
        engine.reconcile(now: left)   // may make it Unsure already
        return engine.noteLeft(regionIdentifier: science, at: left)
    }

    func testLeavingTheBuildingCompletesAClassTheAppWasClosedIn() throws {
        for (left, minutes, attended) in [(52.0, 52, true), (65, 55, true), (20, 20, false)] {
            let occ = try closed(on: tuesday, seen: 10)
            XCTAssertTrue(leave(occ, at: left))
            XCTAssertEqual(VisitStore.get(occ.id)?.minutesPresent, minutes)
            ResultBackfill.run(now: occ.end.addingTimeInterval(3600))
            XCTAssertEqual(VisitStore.get(occ.id)?.status, attended ? .verified : .unverified, "left at \(left)")
            XCTAssertFalse(TrackingEngine.shared.noteLeft(regionIdentifier: science, at: occ.end), "once")
        }
        let occ = try closed(on: tuesday, seen: 10)
        TrackingEngine.shared.rememberOpenClasses()
        XCTAssertFalse(TrackingEngine.shared.noteLeft(regionIdentifier: "building:other", at: occ.end), "another building")
    }

    func testAReadingFromTheLaunchDoesNotHideHowLongIWasThere() throws {
        let cases: [([(minute: Double, inside: Bool)], Int)] = [
            ([(51, true)], 52), ([(12, true)], 52), ([(51.5, false)], 51), ([(51, true), (51.8, false)], 51),
            ([(30, false)], 30), ([(30, false), (51, true)], 30),
        ]
        for (readings, minutes) in cases {
            let occ = try closed(on: tuesday, seen: 10)
            XCTAssertTrue(leave(occ, at: 52, readings: readings), "\(readings)")
            XCTAssertEqual(VisitStore.get(occ.id)?.minutesPresent, minutes, "\(readings)")
            ResultBackfill.run(now: occ.end.addingTimeInterval(3600))
            XCTAssertEqual(VisitStore.get(occ.id)?.status, .verified, "\(readings)")
        }
        // Seen outside before the app was closed: only until then, and what the launch saw.
        let occ = try closed(on: tuesday, seen: 10)
        var record = try XCTUnwrap(VisitStore.get(occ.id))
        record.outsideSince = occ.start.addingTimeInterval(12 * 60)
        VisitStore.put(record)
        XCTAssertTrue(leave(occ, at: 52, readings: [(51, true)]))
        XCTAssertEqual(VisitStore.get(occ.id)?.minutesPresent, 12)
    }

    func testAnythingISaidWinsOverALateLeaving() throws {
        let answers = ResolutionStore.shared
        let words: [(String, (ClassOccurrence) throws -> Void)] = [
            ("I missed it", { XCTAssertTrue(answers.resolveMissed($0.id, classEnd: $0.end, at: $0.end)) }),
            ("a note", { XCTAssertTrue(answers.resolve($0.id, note: "Phone died", classEnd: $0.end, at: $0.end)) }),
            ("a photo", { answers.attachPhoto("p", to: $0.id, at: $0.end) }),
            ("cancelled", { occ in
                let crew = ClassReminders.CrewFacts(crewID: "c", cancelled: [occ.id])
                AppGroup.defaults.set(try JSONEncoder().encode(crew), forKey: ClassReminders.crewKey)
            }),
            ("off, or in a break", { occ in
                var schedule = TrackingEngine.shared.schedule
                try schedule.markNotOn(occ, at: occ.start)
                AppGroup.defaults.set(try JSONEncoder().encode(schedule), forKey: "schedule.v1")
            }),
            ("an answer that can't be read", { _ in AppGroup.defaults.set(Data("nonsense".utf8), forKey: ResolutionStore.savedKey) }),
        ]
        for (word, say) in words {
            let occ = try closed(on: tuesday, seen: 10)
            try say(occ)
            XCTAssertFalse(leave(occ, at: 60), word)
            XCTAssertEqual(VisitStore.get(occ.id)?.minutesPresent, 10, word)
            XCTAssertNotEqual(VisitStore.get(occ.id)?.status, .verified, word)
        }
    }

    func testLeavingOnlyFillsInWhenIOSStartedTheAppForIt() {
        let launch = Date(timeIntervalSince1970: 1_800_000_000)
        func why(_ seconds: TimeInterval, waited: TimeInterval = 5, onScreen: Bool = false, background: Bool = true) -> String? {
            let left = launch.addingTimeInterval(seconds)
            return TrackingEngine.whyNotUsed(leavingAt: left, now: left.addingTimeInterval(waited), launchedAt: launch,
                                             wasOnScreen: onScreen, isInBackground: background)
        }
        XCTAssertNil(why(2))
        XCTAssertNil(why(2, waited: 29))
        XCTAssertEqual(why(2, waited: 30), "too late")
        XCTAssertEqual(why(2, waited: 3 * 86_400), "too late", "frozen while it waited, and woken days later")
        XCTAssertEqual(why(600), "app was running", "the readings decide")
        XCTAssertEqual(why(2, onScreen: true), "on screen", "I opened it")
        XCTAssertEqual(why(2, background: false), "on screen")
    }

    /// Recorded at home, opened six hours further east: there the timetable says it was over before it began.
    func testAnUnfinishedClassIsNotMissedAfterAFlight() throws {
        for hours in [6.0, -6] {
            let occ = try closed(on: tuesday, seen: 10)
            var record = try XCTUnwrap(VisitStore.get(occ.id))
            let start = occ.start.addingTimeInterval(hours * 3600)
            record.scheduledStart = start
            record.scheduledEnd = occ.end.addingTimeInterval(hours * 3600)
            record.arrival = start
            record.lastInside = start.addingTimeInterval(600)
            record.intervals = [ClassTracker.PresenceInterval(start: start, end: start.addingTimeInterval(600))]
            var coverage = ReadingCoverage()
            for minute in [0.0, 5, 10] { coverage.add(start.addingTimeInterval(minute * 60), classStart: start) }
            record.coverage = coverage
            VisitStore.put(record)
            TrackingEngine.shared.reconcile(now: record.scheduledStart.addingTimeInterval(1200))
            XCTAssertEqual(VisitStore.get(occ.id)?.status, .watching, "still on, \(hours) h")
            TrackingEngine.shared.reconcile(now: max(occ.end, record.scheduledEnd).addingTimeInterval(3600))
            XCTAssertEqual(VisitStore.get(occ.id)?.status, .unverified, "\(hours) h")
        }
    }

    func testTimeSeenTwiceCountsOnceForTheTrackerToo() throws {
        let occ = try closed(on: tuesday, seen: 20)
        var record = try XCTUnwrap(VisitStore.get(occ.id))
        record.intervals.append(ClassTracker.PresenceInterval(start: occ.start.addingTimeInterval(300), end: occ.start.addingTimeInterval(1440)))
        VisitStore.put(record)
        let now = occ.end.addingTimeInterval(3600)
        TrackingEngine.shared.reconcile(now: now)
        XCTAssertEqual(VisitStore.get(occ.id)?.status, .unverified, "24 minutes, not 39")
        let mine = SessionAdapter.summaries(records: Array(VisitStore.all().values), schedule: TrackingEngine.shared.schedule, memberID: "me",
                                            resolutions: [:], countTestClasses: false, now: now)
        XCTAssertEqual(mine.first?.minutesPresent, 24)
        XCTAssertEqual(mine.first?.scoringState(at: now), .pending, "it asks")
    }
}
