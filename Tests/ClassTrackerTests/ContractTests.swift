import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// The shared fields stages 5, 7 and 8 use, on Firestore: every new one round-trips, docs written
/// before it still decode, and the rules file names it with the same limits.
final class ContractLayoutTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_768_298_400)   // Tue 13 Jan 2026, 10:00 UTC

    private func summary(notOn: Bool = false) -> SessionSummary {
        SessionSummary(id: "bio#r0#d3:20260113", memberID: "uidA", classID: "bio", classLabel: "Bio 101",
                       scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                       minutesPresent: 0, status: .unverified, notOnThisWeek: notOn)
    }

    // MARK: "Not on this week"

    func testNotOnThisWeekRoundTrips() throws {
        let s = summary(notOn: true)
        var f = FirestoreLayout.summaryFields(s)
        XCTAssertEqual(f["notOn"] as? Bool, true)
        XCTAssertEqual(f["isCancelled"] as? Bool, true, "builds from before stage 7 leave it out of the score too")
        XCTAssertEqual(FirestoreLayout.summary(fields: f), s, "read back as not on, not as cancelled")
        // Firestore hands bools back as NSNumber.
        f["notOn"] = NSNumber(value: true)
        f["isCancelled"] = NSNumber(value: true)
        XCTAssertEqual(FirestoreLayout.summary(fields: f), s)
    }

    func testOtherSummariesKeepTheirOldShape() throws {
        let f = FirestoreLayout.summaryFields(summary())
        XCTAssertNil(f["notOn"], "rules from before stage 7 still accept it")
        let back = try XCTUnwrap(FirestoreLayout.summary(fields: f))
        XCTAssertFalse(back.notOnThisWeek)
        var cancelled = f
        cancelled["isCancelled"] = true
        XCTAssertEqual(FirestoreLayout.summary(fields: cancelled)?.isCancelled, true)
    }

    func testTheLedgerFindsUndoneMarks() {
        var ledger = PublishLedger()
        var plain = summary()
        plain.id = "bio#r0#d5:20260115"
        ledger.record([summary(notOn: true), plain])
        XCTAssertEqual(ledger.undoneNotOn(mine: [summary(notOn: true), plain]), [], "still marked")
        XCTAssertEqual(ledger.undoneNotOn(mine: [plain]), ["bio#r0#d3:20260113"], "undone before the class")
        XCTAssertEqual(ledger.undoneNotOn(mine: [summary(notOn: true)]), [], "other summaries are never withdrawn")
        XCTAssertEqual(ledger.undoneNotOn(mine: [summary(), plain]), [], "it has a result now: that is published over it")
    }

    /// What is due (`CrewFanout.due`) is less than what I have: withdrawing goes by all of it.
    func testAMarkThatIsntDueYetIsNotAnUndoneOne() {
        var ledger = PublishLedger()
        let mark = summary(notOn: true), long = mark.scheduledStart.addingTimeInterval(-30 * 86_400)
        ledger.record([mark])   // sent by a version that sent everything at once
        XCTAssertEqual(CrewFanout.due([mark], at: long), [])
        XCTAssertEqual(ledger.undoneNotOn(mine: [mark]), [])
    }

    // MARK: Selfie

    func testSelfieInThePhotoDoc() {
        let jpeg = Data(repeating: 1, count: 60_000), selfie = Data(repeating: 2, count: 20_000)
        let meta = PhotoMetadata(sessionID: "s", classID: "c", takenAt: start)
        let with = FirestoreLayout.photoFields(memberID: "uidA", jpeg: jpeg, selfie: selfie, metadata: meta)
        XCTAssertEqual(FirestoreLayout.photoJPEG(fields: with), jpeg)
        XCTAssertEqual(FirestoreLayout.photoSelfie(fields: with), selfie)
        let without = FirestoreLayout.photoFields(memberID: "uidA", jpeg: jpeg, metadata: meta)
        XCTAssertNil(without["selfie"], "a photo without one keeps the old shape")
        XCTAssertNil(FirestoreLayout.photoSelfie(fields: without))
        XCTAssertNil(FirestoreLayout.photoSelfie(fields: ["selfie": Data()]))
        XCTAssertNil(FirestoreLayout.photoSelfie(fields: ["selfie": "text"]))
        XCTAssertNil(FirestoreLayout.photoSelfie(fields: ["selfie": Data(count: 40_001)]))
    }

    func testSelfieDataReadsThePhotoDocAndCachesBoth() async throws {
        let jpeg = Data(repeating: 3, count: 50_000), selfie = Data(repeating: 4, count: 15_000)
        try await FirestoreSelfTest.cachePhoto("uidB_with", groupID: "selftest-selfie", jpeg: jpeg, selfie: selfie, takenAt: start)
        try await FirestoreSelfTest.cachePhoto("uidB_without", groupID: "selftest-selfie", jpeg: jpeg, selfie: nil, takenAt: start)
        let db = try await FirestoreSelfTest.offlineFirestore()

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ct-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let store = CircleStore(defaults: UserDefaults(suiteName: "ContractLayoutTests-\(UUID().uuidString)")!)
        let sync = FirebaseSync(groupID: "selftest-selfie", fallbackDisplayName: "Sam", db: db, store: store,
                                photoCache: SharedPhotoCache(directory: dir))
        let got = try await sync.selfieData("uidB_with")
        XCTAssertEqual(got, selfie)
        XCTAssertEqual(SharedPhotoCache(directory: dir).data(for: "uidB_with"), jpeg, "one read brings both")
        XCTAssertEqual(SharedPhotoCache(directory: dir).data(for: FirestoreLayout.selfieCacheKey("uidB_with")), selfie)
        let none = try await sync.selfieData("uidB_without")
        XCTAssertNil(none)
        XCTAssertNotNil(SharedPhotoCache(directory: dir).data(for: FirestoreLayout.selfieCacheKey("uidB_without")),
                        "remembered, so it costs one read only")
        let again = try await sync.selfieData("uidB_without")
        XCTAssertNil(again)
    }

    // MARK: Badges

    func testWornBadgesOnTheMemberDoc() {
        let update = FirestoreLayout.wornBadgesUpdate([.earlyBird, .perfectWeek])
        XCTAssertEqual(Set(update.keys), ["wornBadges"], "touches only the badges")
        XCTAssertEqual(update["wornBadges"] as? [String], ["earlyBird", "perfectWeek"])
        var fields = FirestoreLayout.memberFields(displayName: "Sam", joinCode: "ABCDEF")
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: fields).wornBadges, [], "docs from before stage 8")
        fields.merge(update) { _, new in new }
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: fields).wornBadges, [.earlyBird, .perfectWeek])
        // A newer app's kind and junk are skipped, never more than three.
        let odd: [Any] = ["someFutureBadge", 3, "comeback", "fullHouse", "fullMonth", "photoStreak"]
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: ["wornBadges": odd]).wornBadges, [.comeback, .fullHouse, .fullMonth])
        XCTAssertEqual(FirestoreLayout.member(id: "u", fields: ["wornBadges": "comeback"]).wornBadges, [])
    }

    func testWornBadgesAreRememberedOnThePhone() {
        let store = CircleStore(defaults: UserDefaults(suiteName: "ContractLayoutTests-\(UUID().uuidString)")!)
        XCTAssertNil(store.wornBadges, "never chosen: a Crew's copy is left alone")
        store.wornBadges = [.comeback, .earlyBird]
        XCTAssertEqual(CircleStore(defaults: store.defaults).wornBadges, [.comeback, .earlyBird])
        store.wornBadges = []
        XCTAssertEqual(store.wornBadges, [], "taking them all off is a choice too")
    }

    func testABadgeOnAPost() throws {
        let post = FeedItem(id: FeedItem.photoID("uidA_p1"), memberID: "uidA", createdAt: start,
                            kind: .photo(photoID: "uidA_p1", sessionID: nil, caption: "hi"), badge: .fullHouse)
        var f = try XCTUnwrap(FirestoreLayout.postFields(post))
        XCTAssertNil(f["badge"], "never written with the post: the rules only accept it afterwards")
        XCTAssertNil(FirestoreLayout.post(id: "uidA_p1", fields: f)?.badge, "posts from before stage 8")
        f[FirestoreLayout.postBadgeField] = BadgeKind.fullHouse.rawValue
        XCTAssertEqual(FirestoreLayout.post(id: "uidA_p1", fields: f), post)
        f[FirestoreLayout.postBadgeField] = "someFutureBadge"
        let unknown = try XCTUnwrap(FirestoreLayout.post(id: "uidA_p1", fields: f))
        XCTAssertNil(unknown.badge)
    }

    // MARK: Signature

    func testSignatureStrokesOnTheSignatureDoc() {
        let strokes = SignatureStrokes(strokes: [[.init(x: 0.1, y: 0.5), .init(x: 0.7, y: 0.31)], [.init(x: 0.9, y: 0.9)]])
        let s = AgreementSignature(memberID: "uidA", signedAt: start, effectiveFrom: start.addingTimeInterval(86_400),
                                   strokes: strokes)
        var f = FirestoreLayout.signatureFields(s)
        XCTAssertEqual((f["strokes"] as? Data)?.count, strokes.encodedSize)
        XCTAssertEqual(FirestoreLayout.signature(id: "uidA", fields: f), s)
        // Unreadable strokes: the signature still counts, date only.
        f["strokes"] = Data([9, 9, 9])
        XCTAssertEqual(FirestoreLayout.signature(id: "uidA", fields: f)?.signedAt, start)
        XCTAssertNil(FirestoreLayout.signature(id: "uidA", fields: f)?.strokes)
    }

    // MARK: Rules

    func testRulesAllowTheNewFieldsWithTheSameLimits() throws {
        let rules = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/firestore.rules"), encoding: .utf8)
        XCTAssertTrue(rules.contains("d.notOn is bool"))
        XCTAssertTrue(rules.contains("incoming().jpeg.size() <= \(PhotoBudget.maxMainBytes)"))
        XCTAssertTrue(rules.contains("incoming().selfie.size() <= \(PhotoBudget.maxSelfieBytes)"))
        XCTAssertTrue(rules.contains("b.size() <= \(WornBadges.maxWorn)"))
        XCTAssertTrue(rules.contains("incoming().strokes.size() <= 8192"))
        XCTAssertLessThanOrEqual(SignatureStrokes.maxEncodedBytes, 8192)
        // Every kind is a word the rules accept.
        let word = try NSRegularExpression(pattern: "^[A-Za-z0-9]{1,40}$")
        for kind in BadgeKind.allCases {
            let raw = kind.rawValue
            XCTAssertNotNil(word.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)), raw)
        }
    }
}

/// The selfie in the private archive.
@MainActor
final class SelfieStoreTests: XCTestCase {
    private func occurrence() -> ClassOccurrence {
        let start = Date(timeIntervalSince1970: 1_768_298_400)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        return ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000))
    }

    func testTheArchiveKeepsTheSelfieNextToThePhoto() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ct-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PhotoStore(directory: dir)
        let photo = ProcessedPhoto(archive: Data([1, 2]), share: Data([3]))
        let selfie = Data(repeating: 5, count: 20_000)
        let with = try store.add(photo, occurrence: occurrence(), selfie: selfie)
        let without = try store.add(photo, occurrence: occurrence())
        let tooBig = try store.add(photo, occurrence: occurrence(), selfie: Data(count: PhotoBudget.maxSelfieBytes + 1))

        let reloaded = PhotoStore(directory: dir)
        let record = try XCTUnwrap(reloaded.photos.first { $0.id == with.id })
        XCTAssertEqual(record.selfieBytes, 20_000)
        XCTAssertEqual(reloaded.selfieData(for: record), selfie)
        XCTAssertEqual(reloaded.data(for: record, variant: .share), Data([3]))
        XCTAssertNil(reloaded.selfieData(for: without))
        XCTAssertNil(tooBig.selfieBytes, "over the cap: the photo is kept without it")
        XCTAssertNil(reloaded.selfieData(for: tooBig))
    }

    func testPhotosFromBeforeStage5StillLoad() throws {
        let old = PhotoRecord(id: "p", occurrenceID: "o", classID: "c", className: "Bio",
                              takenAt: Date(timeIntervalSince1970: 0), archiveBytes: 1, shareBytes: 1)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json["selfieBytes"] = nil
        let back = try JSONDecoder().decode(PhotoRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back, old)
        XCTAssertNil(back.selfieBytes)
    }
}

/// Recurrence and "Not on this week" through the schedule, the timetable and the summaries.
final class RecurringScheduleTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func entry(_ recurrence: MeetingRecurrence = .weekly) -> TimetableEntry {
        TimetableEntry(id: "lab", name: "BIO lab", placeID: "sci", weekdays: [5], startMinute: 870, endMinute: 990,
                       termStart: date(2027, 1, 4), termEnd: date(2027, 4, 30), recurrence: recurrence)
    }

    private func schedule(_ entry: TimetableEntry, preserving old: Schedule = Schedule(), now: Date) -> Schedule {
        TimetableConversion.schedule(entries: [entry], places: [], preserving: old, calendar: calendar, now: now)
    }

    private func days(_ s: Schedule, from: Date, count: Int, all: Bool = false) -> [Int] {
        s.occurrences(from: from, days: count, calendar: calendar, includingNotOn: all)
            .map { calendar.component(.day, from: $0.start) }
    }

    // MARK: Recurrence

    func testEveryTwoWeeksAndExactDaysReachTheSchedule() {
        let now = date(2027, 1, 4)
        XCTAssertEqual(days(schedule(entry(), now: now), from: now, count: 28), [7, 14, 21, 28])
        let biweekly = entry(.everyTwoWeeks(anchor: CalendarDay(year: 2027, month: 1, day: 5)))
        XCTAssertEqual(days(schedule(biweekly, now: now), from: now, count: 28), [7, 21])
        // As drawn (09-timetable-3-lab-days): two Thursdays tapped, and a Friday; the time of day stays.
        let exact = entry(.exactDates([CalendarDay(year: 2027, month: 1, day: 21), CalendarDay(year: 2027, month: 1, day: 7),
                                       CalendarDay(year: 2027, month: 1, day: 15)]))
        let s = schedule(exact, now: now)
        XCTAssertEqual(days(s, from: now, count: 60), [7, 15, 21])
        XCTAssertEqual(s.occurrences(on: date(2027, 1, 15), calendar: calendar).first?.start, date(2027, 1, 15, 14, 30))
    }

    func testSchedulesSavedBeforeStage7DecodeAsWeekly() throws {
        let now = date(2027, 1, 4)
        let weekly = schedule(entry(), now: now)
        XCTAssertNil(weekly.meetings.first?.recurrence, "weekly classes are stored as before")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(weekly)) as? [String: Any])
        XCTAssertNil(json["notOn"])
        json["notOn"] = nil
        let old = try JSONDecoder().decode(Schedule.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(days(old, from: now, count: 14), [7, 14])
        XCTAssertTrue(old.notOnIDs.isEmpty)
        // And a biweekly one survives saving.
        let biweekly = schedule(entry(.everyTwoWeeks(anchor: CalendarDay(year: 2027, month: 1, day: 5))), now: now)
        let back = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(biweekly))
        XCTAssertEqual(back.meetings, biweekly.meetings)
    }

    func testChangingTheRecurrenceKeepsThePast() {
        // Weekly until Tuesday 19 Jan, then every two weeks: the 7th and 14th stay as they were.
        let edited = entry(.everyTwoWeeks(anchor: CalendarDay(year: 2027, month: 1, day: 28)))
        let result = TimetableConversion.applyEdit(old: entry(), edited: edited, now: date(2027, 1, 19, 12), calendar: calendar)
        XCTAssertEqual(result.revision, 1)
        let s = schedule(result, now: date(2027, 1, 19, 12))
        XCTAssertEqual(days(s, from: date(2027, 1, 4), count: 42), [7, 14, 28, 11])
    }

    func testRecurrenceIsKeptBesideTheTimetable() throws {
        let suite = "RecurringScheduleTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TimetableRecurrenceStore.recurrence(for: "lab", defaults: defaults), .weekly, "saved before stage 7")
        let r = MeetingRecurrence.everyTwoWeeks(anchor: CalendarDay(year: 2027, month: 1, day: 5))
        TimetableRecurrenceStore.set(r, for: "lab", defaults: defaults)
        XCTAssertEqual(TimetableRecurrenceStore.recurrence(for: "lab", defaults: defaults), r)
        XCTAssertEqual(TimetableRecurrenceStore.recurrence(for: "bio", defaults: defaults), .weekly)
        TimetableRecurrenceStore.set(.weekly, for: "lab", defaults: defaults)
        XCTAssertEqual(TimetableRecurrenceStore.recurrence(for: "lab", defaults: defaults), .weekly)
    }

    // MARK: Not on this week

    private func summaries(_ s: Schedule, records: [VisitRecord] = [], photos: [PhotoRecord] = [], now: Date) -> [SessionSummary] {
        SessionAdapter.summaries(records: records, schedule: s, memberID: "me", resolutions: [:], countTestClasses: false,
                                 classPhotos: photos, now: now, calendar: calendar)
    }

    func testMarkAndUndo() throws {
        let now = date(2027, 1, 5)
        var s = schedule(entry(), now: now)
        let lab = try XCTUnwrap(s.occurrences(on: date(2027, 1, 7), calendar: calendar).first)
        try s.markNotOn(lab, at: now)
        XCTAssertEqual(s.notOnIDs, [lab.id])
        XCTAssertEqual(days(s, from: now, count: 14), [14], "no reminder, no camera, no result, not \"left\"")
        XCTAssertEqual(days(s, from: now, count: 14, all: true), [7, 14], "still listed when asked for")

        // My Crews see it at once, ahead of the class, and it never counts.
        let mine = summaries(s, now: now)
        XCTAssertEqual(mine.map(\.id), [lab.id])
        XCTAssertEqual(mine.first?.classLabel, "BIO lab")
        XCTAssertEqual(mine.first?.classID, "lab")
        XCTAssertEqual(mine.first?.notOnThisWeek, true)
        XCTAssertEqual(mine.first?.scoringState(at: date(2027, 2, 1)), .cancelled)
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(s)).notOn, s.notOn)

        try s.undoNotOn(lab.id, at: date(2027, 1, 7, 16))
        XCTAssertNil(s.notOn)
        XCTAssertEqual(days(s, from: now, count: 14), [7, 14])
        XCTAssertTrue(summaries(s, now: now).isEmpty)

        XCTAssertThrowsError(try s.markNotOn(lab, at: lab.end)) {
            XCTAssertEqual($0 as? NotOnThisWeekError, .classEnded)
        }
    }

    @MainActor
    func testTheBackfillLeavesAMarkedClassAlone() throws {
        let now = date(2027, 1, 5)
        var s = schedule(entry(), now: now)
        let lab = try XCTUnwrap(s.occurrences(on: date(2027, 1, 7), calendar: calendar).first)
        try s.markNotOn(lab, at: now)
        let walked = ResultBackfill.occurrences(s, from: now, to: date(2027, 1, 16), calendar: calendar)
        XCTAssertEqual(walked.count, 1, "only the 14th")
    }

    func testAMarkedClassWithARecordOrAPhotoIsFlaggedNotDuplicated() throws {
        let now = date(2027, 1, 7, 15)
        var s = schedule(entry(), now: now)
        let lab = try XCTUnwrap(s.occurrences(on: now, calendar: calendar).first)
        try s.markNotOn(lab, at: now)
        // Marked while the tracker was watching: no result will come, the flag still goes out.
        var record = VisitRecord(occurrenceID: lab.id, meetingID: lab.meeting.id, scheduledStart: lab.start, scheduledEnd: lab.end)
        XCTAssertEqual(summaries(s, records: [record], now: now).map(\.notOnThisWeek), [true])
        // It had a result already.
        record.status = .missed
        let missed = summaries(s, records: [record], now: now)
        XCTAssertEqual(missed.map(\.status), [.missed])
        XCTAssertEqual(missed.map(\.notOnThisWeek), [true])
        // A photo and no record.
        let photo = PhotoRecord(id: "p", occurrenceID: lab.id, classID: lab.meeting.id, className: "BIO lab",
                                takenAt: lab.start.addingTimeInterval(600), archiveBytes: 1, shareBytes: 1)
        let after = summaries(s, photos: [photo], now: lab.end.addingTimeInterval(3600))
        XCTAssertEqual(after.map(\.photoID), ["p"])
        XCTAssertEqual(after.map(\.notOnThisWeek), [true])
        XCTAssertEqual(after.first?.hasVerifiedSeal, false)
    }

    func testAMarkFollowsTheClassThroughAnEdit() throws {
        let now = date(2027, 1, 19, 12)
        var s = schedule(entry(), now: now)
        let past = try XCTUnwrap(s.occurrences(on: date(2027, 1, 14), calendar: calendar).first)
        let next = try XCTUnwrap(s.occurrences(on: date(2027, 1, 21), calendar: calendar).first)
        try s.markNotOn(past, at: date(2027, 1, 14, 9))
        try s.markNotOn(next, at: now)

        // An hour later: new meeting ids, the mark moves along with its new time.
        var later = entry()
        later.startMinute += 60
        later.endMinute += 60
        let edited = TimetableConversion.applyEdit(old: entry(), edited: later, now: now, calendar: calendar)
        let after = schedule(edited, preserving: s, now: now)
        let moved = try XCTUnwrap(after.occurrences(on: date(2027, 1, 21), calendar: calendar, includingNotOn: true).first)
        XCTAssertNotEqual(moved.id, next.id)
        XCTAssertEqual(after.notOnIDs, [past.id, moved.id])
        XCTAssertEqual(after.notOn?.entry(moved.id)?.scheduledStart, date(2027, 1, 21, 15, 30))

        // Moved to Mondays: there's no class on the 21st to mark any more. History stays.
        var mondays = entry()
        mondays.weekdays = [2]
        let monday = TimetableConversion.applyEdit(old: entry(), edited: mondays, now: now, calendar: calendar)
        XCTAssertEqual(schedule(monday, preserving: s, now: now).notOnIDs, [past.id])
    }
}
