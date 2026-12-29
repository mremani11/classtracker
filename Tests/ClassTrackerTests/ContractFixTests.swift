import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Fix round 1 of the stage 4-8 contract, the pure parts: Firestore mapping of the badge's place, what a
/// light snapshot says it has, classes without a place, a mark undone late, and the order of reloads.
final class ContractFixLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_523_200)   // Thu 17 Dec 2026, 16:00 UTC

    // MARK: The badge's place

    func testBadgePositionOnAPost() throws {
        let post = FeedItem(id: FeedItem.photoID("uidA_p1"), memberID: "uidA", createdAt: now,
                            kind: .photo(photoID: "uidA_p1", sessionID: nil), badge: .earlyBird,
                            badgePosition: BadgePosition(x: 0.776, y: 0.532))
        var f = try XCTUnwrap(FirestoreLayout.postFields(post))
        XCTAssertNil(f["badgeAt"], "never written with the post")
        f["badge"] = "earlyBird"
        f["badgeAt"] = FirestoreLayout.badgePositionFields(BadgePosition(x: 0.776, y: 0.532))
        XCTAssertEqual(FirestoreLayout.post(id: "uidA_p1", fields: f), post)
        f["badgeAt"] = nil
        let corner = try XCTUnwrap(FirestoreLayout.post(id: "uidA_p1", fields: f))
        XCTAssertNil(corner.badgePosition)
        XCTAssertEqual(corner.shownBadgePosition, .defaultCorner)
    }

    func testDamagedBadgePositionsAreTheDefaultCorner() {
        XCTAssertEqual(FirestoreLayout.badgePosition(["x": NSNumber(value: 1), "y": NSNumber(value: 0)]), BadgePosition(x: 1, y: 0))
        for bad: Any in ["left", ["x": 0.5], ["x": 1.5, "y": 0.5], ["x": "a", "y": 0.5], ["x": Double.nan, "y": 0.5]] {
            XCTAssertNil(FirestoreLayout.badgePosition(bad), "\(bad)")
        }
        XCTAssertNil(FirestoreLayout.badgePosition(nil))
    }

    func testThePhotoDocOfAnItem() {
        XCTAssertEqual(FirestoreLayout.photoDocID(itemID: "photo:uidA_p1"), "uidA_p1")
        XCTAssertNil(FirestoreLayout.photoDocID(itemID: "agreement:uidA_p1"))
        XCTAssertNil(FirestoreLayout.photoDocID(itemID: "photo:a/b"))
        XCTAssertNil(FirestoreLayout.photoDocID(itemID: "photo:"))
    }

    func testRulesNameTheBadgesPlace() throws {
        let rules = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/firestore.rules"), encoding: .utf8)
        XCTAssertTrue(rules.contains("hasOnly(['\(FirestoreLayout.postBadgeField)', '\(FirestoreLayout.badgePositionField)'])"))
        XCTAssertTrue(rules.contains("p.x >= 0 && p.x <= 1"))
        XCTAssertTrue(rules.contains("p.y >= 0 && p.y <= 1"))
    }

    // MARK: Pending writes on the phone

    func testPendingWritesSurviveARelaunchPerCrew() {
        let store = CircleStore(defaults: UserDefaults(suiteName: "ContractFix-\(UUID().uuidString)")!)
        XCTAssertTrue(store.pending(groupID: "g1", memberID: "uidA").isEmpty)
        var pending = PendingWrites()
        pending.put(PendingWrite(photoID: "uidA_p1", metadata: PhotoMetadata(takenAt: now, caption: "hi"), hasPost: true))
        store.savePending(pending, groupID: "g1", memberID: "uidA")
        XCTAssertEqual(CircleStore(defaults: store.defaults).pending(groupID: "g1", memberID: "uidA"), pending)
        XCTAssertTrue(store.pending(groupID: "g2", memberID: "uidA").isEmpty)
        store.savePending(PendingWrites(), groupID: "g1", memberID: "uidA")
        XCTAssertNil(store.defaults.data(forKey: CircleStore.pendingKeyPrefix + "g1.uidA"), "nothing left behind")
    }

    // MARK: What a light snapshot has

    private func lightAssembler() -> SnapshotAssembler {
        let a = SnapshotAssembler(groupID: "g1", set: .light)
        _ = a.update(groupFields: ["name": "Flat 4"])
        _ = a.update(members: [Member(id: "uidA", displayName: "Alex"), Member(id: "uidB", displayName: "Sam")])
        _ = a.update(summaries: [])
        return a
    }

    private var fire: Reaction { Reaction(itemID: "photo:uidB_p", memberID: "uidA", emoji: "🔥", createdAt: now) }

    func testALightSnapshotHasItsVotesAndSaysWhatIsMissing() throws {
        let a = lightAssembler()
        XCTAssertNil(a.update(posts: []), "waits for the cancellations")
        let vote = Cancellation(id: "uidB_c", posterID: "uidB", sessionID: "bio:20261217", classID: "bio", classLabel: "Bio",
                                scheduledStart: now, scheduledEnd: now.addingTimeInterval(3000), postedAt: now)
        let snap = try XCTUnwrap(a.update(cancellations: [vote]))
        XCTAssertEqual(snap.cancellations, [vote])
        XCTAssertEqual(snap.loaded, [])
    }

    func testReactionsAndCommentsComeAndGoOnDemand() throws {
        let a = lightAssembler()
        _ = a.update(posts: [])
        _ = a.update(cancellations: [])
        XCTAssertEqual(a.update(reactions: [fire])?.reactions, [], "nobody asked for them")

        XCTAssertEqual(a.followConversations(true)?.loaded, [])
        let half = try XCTUnwrap(a.update(reactions: [fire]))
        XCTAssertEqual(half.loaded, [], "the comments aren't here yet")
        XCTAssertEqual(half.reactions, [])
        let both = try XCTUnwrap(a.update(comments: []))
        XCTAssertEqual(both.loaded, .conversations)
        XCTAssertEqual(both.reactions, [fire])

        let after = try XCTUnwrap(a.followConversations(false))
        XCTAssertEqual(after.loaded, [])
        XCTAssertEqual(after.reactions, [])
        XCTAssertEqual(a.update(comments: [])?.loaded, [], "a late answer is ignored")
    }

    func testAFullSnapshotKnowsWhenTheSignaturesHaveArrived() throws {
        let a = SnapshotAssembler(groupID: "g1")
        _ = a.update(groupFields: ["name": "Flat 4"])
        _ = a.update(members: [])
        _ = a.update(summaries: [])
        _ = a.update(posts: [])
        _ = a.update(cancellations: [])
        _ = a.update(reactions: [])
        _ = a.update(comments: [])
        XCTAssertEqual(a.update(proposals: [])?.loaded, .conversations, "until then nobody may take it for a Crew without a bet")
        XCTAssertEqual(a.update(signatures: [])?.loaded, .all)
    }

    func testTheHubWaitsForThePartACommandNeeds() async throws {
        let hub = SnapshotHub()
        var snap = GroupSnapshot(group: FriendGroup(id: "g", name: "G", memberIDs: [], agreement: ""), members: [],
                                 summaries: [], loaded: [])
        hub.receive(snap)
        let any = await hub.firstSnapshot(timeout: 0)
        XCTAssertNotNil(any)
        let missing = await hub.firstSnapshot(timeout: 0, with: .conversations)
        XCTAssertNil(missing)
        snap.loaded = .conversations
        hub.receive(snap)
        let there = await hub.firstSnapshot(timeout: 0, with: .conversations)
        XCTAssertNotNil(there)
        hub.stop()
    }

    func testSomethingAddedToAStoppedBagIsStoppedAtOnce() {
        let bag = StopBag()
        var stopped: [Int] = []
        bag.add { stopped.append(1) }
        bag.stop()
        bag.add { stopped.append(2) }
        bag.stop()
        XCTAssertEqual(stopped, [1, 2])
    }

    // MARK: A badge on last week's photo

    func testWhereAPhotoIsPosted() {
        func record(_ id: String, _ crews: [String: String]?, shared: String? = nil) -> PhotoRecord {
            PhotoRecord(id: id, occurrenceID: "o", classID: "c", className: "Bio", takenAt: now, archiveBytes: 1,
                        shareBytes: 1, sharedPhotoID: shared, sharedCrewPhotoIDs: crews)
        }
        let records = [record("a", [:]), record("b", ["g1": "uidA_1", "g2": "uidA_2"], shared: "uidA_1"),
                       record("old", nil, shared: "uidA_0")]
        XCTAssertEqual(CrewPhotoSharing.copies(ofItem: "photo:uidA_2", records: records, legacyGroupID: "g1"),
                       ["g1": "uidA_1", "g2": "uidA_2"])
        XCTAssertEqual(CrewPhotoSharing.copies(ofItem: "photo:uidA_0", records: records, legacyGroupID: "g1"), ["g1": "uidA_0"])
        XCTAssertEqual(CrewPhotoSharing.copies(ofItem: "photo:nope", records: records, legacyGroupID: "g1"), [:])
    }
}

/// A photo the server refused for good no longer counts as posted.
@MainActor
final class RefusedPhotoTests: XCTestCase {
    func testAPhotoCanStopCountingAsShared() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ct-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PhotoStore(directory: dir)
        let start = Date(timeIntervalSince1970: 1_768_298_400)
        let meeting = ClassMeeting(id: "bio#r0#d3", className: "Bio 101", placeID: "sci", weekday: 3, startMinute: 600,
                                   endMinute: 650, termStart: .distantPast, termEnd: .distantFuture)
        let record = try store.add(ProcessedPhoto(archive: Data([1]), share: Data([2])),
                                   occurrence: ClassOccurrence(meeting: meeting, start: start, end: start.addingTimeInterval(3000)))
        store.markShared(record.id, photoID: "uidA_1", groupID: "g1")
        store.markShared(record.id, photoID: "uidA_2", groupID: "g2")

        store.markNotShared(photoID: "uidA_1", groupID: "g2")   // not that Crew's id
        XCTAssertEqual(store.record(id: record.id)?.sharedCrewPhotoIDs?.count, 2)
        store.markNotShared(photoID: "uidA_1", groupID: "g1")
        let after = try XCTUnwrap(PhotoStore(directory: dir).record(id: record.id))
        XCTAssertEqual(after.sharedCrewPhotoIDs, ["g2": "uidA_2"])
        XCTAssertEqual(after.sharedPhotoID, "uidA_2")
        // The Crew's summary then says "photo taken" and points at nothing.
        let mine = SessionSummary(id: "o", memberID: "uidA", classID: "bio", classLabel: "Bio", scheduledStart: start,
                                  scheduledEnd: start.addingTimeInterval(3000), minutesPresent: 0, status: .unverified, photoID: record.id)
        func inCrew(_ id: String) -> SessionSummary {
            CrewFanout.summaries([mine], photos: CrewPhotoSharing.photos(in: id, records: [after], legacyGroupID: nil))[0]
        }
        XCTAssertNil(inCrew("g1").photoID)
        XCTAssertTrue(inCrew("g1").hasClassPhoto)
        XCTAssertEqual(inCrew("g2").photoID, "uidA_2")

        store.markNotShared(photoID: "uidA_2", groupID: "g2")
        XCTAssertEqual(store.record(id: record.id)?.sharedCrewPhotoIDs, [:], "posted nowhere, not a photo from before Crews")
        XCTAssertNil(store.record(id: record.id)?.sharedPhotoID)
        XCTAssertEqual(store.data(for: after, variant: .archive), Data([1]), "my own copy stays")
        XCTAssertEqual(store.photos.map(\.id), [record.id])
    }

    /// A photo from before several Crews knows only its id.
    func testAPhotoFromBeforeSeveralCrewsCanStopCountingToo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ct-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = PhotoRecord(id: "old", occurrenceID: "o", classID: "c", className: "Bio", takenAt: Date(timeIntervalSince1970: 1_768_298_400),
                              archiveBytes: 1, shareBytes: 1, sharedPhotoID: "uidA_0")
        try JSONEncoder().encode(PhotoLibrary(photos: [old])).write(to: dir.appendingPathComponent("photos.json"))
        let store = PhotoStore(directory: dir)
        XCTAssertEqual(CrewPhotoSharing.copies(of: old, legacyGroupID: "g1"), ["g1": "uidA_0"])
        store.markNotShared(photoID: "uidA_0", groupID: "g1")
        let after = try XCTUnwrap(PhotoStore(directory: dir).record(id: "old"))
        XCTAssertNil(after.sharedPhotoID)
        XCTAssertEqual(CrewPhotoSharing.copies(of: after, legacyGroupID: "g1"), [:])
    }
}

/// Classes without a place, and marks undone after the class started.
final class NoPlaceAndLateUndoTests: XCTestCase {
    private let calendar = Calendar.current

    private func date(_ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: d, hour: h, minute: min))!
    }

    /// Thursdays 10:00 to 10:50 without a place, and 10:20 to 11:10 in Science (4 Jan to 30 Jan 2027).
    private func schedule() -> Schedule {
        let imported = TimetableEntry(id: "imp", name: "Imported", weekdays: [5], startMinute: 600, endMinute: 650,
                                      termStart: date(4), termEnd: date(30))
        let bio = TimetableEntry(id: "bio", name: "Bio 101", placeID: "sci", weekdays: [5], startMinute: 620, endMinute: 670,
                                 termStart: date(4), termEnd: date(30))
        let place = WatchedPlace(id: "sci", name: "Science", kind: .building, latitude: 42, longitude: -71, radius: 150)
        return TimetableConversion.schedule(entries: [imported, bio], places: [place], preserving: Schedule(),
                                            calendar: calendar, now: date(4))
    }

    func testAClassNeedsNoPlace() throws {
        let entry = TimetableEntry(id: "imp", name: "Imported", weekdays: [5], startMinute: 600, endMinute: 650,
                                   termStart: date(4), termEnd: date(30))
        XCTAssertFalse(entry.hasPlace)
        let s = schedule()
        XCTAssertEqual(s.places.map(\.id), ["sci"])
        let day = s.occurrences(on: date(7), calendar: calendar)
        XCTAssertEqual(day.map(\.meeting.className), ["Imported", "Bio 101"], "reminder, camera and backfill as any class")
        XCTAssertEqual(day.map(\.meeting.hasPlace), [false, true])
        XCTAssertEqual(day.map(s.canTrack), [false, true])
        let back = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.meetings, s.meetings)
        // A place that isn't known (any more) can't be compared with either.
        var lost = s
        lost.places = []
        XCTAssertEqual(day.map(lost.canTrack), [false, false])
    }

    func testTheTrackerLooksPastAClassWithoutAPlace() {
        let s = schedule()
        XCTAssertEqual(s.currentOccurrence(at: date(7, 10, 5))?.meeting.className, "Imported")
        XCTAssertNil(s.currentOccurrence(at: date(7, 10, 5), trackable: true))
        XCTAssertEqual(s.currentOccurrence(at: date(7, 10, 30), trackable: true)?.meeting.className, "Bio 101")
        XCTAssertEqual(s.upcomingOccurrence(within: 45 * 60, at: date(7, 9, 50))?.meeting.className, "Imported")
        XCTAssertEqual(s.upcomingOccurrence(within: 45 * 60, at: date(7, 9, 50), trackable: true)?.meeting.className, "Bio 101")
    }

    func testAPlaceGivenLaterKeepsThePast() {
        let old = TimetableEntry(id: "imp", name: "Imported", weekdays: [5], startMinute: 600, endMinute: 650,
                                 termStart: date(4), termEnd: date(30))
        var edited = old
        edited.placeID = "sci"
        let result = TimetableConversion.applyEdit(old: old, edited: edited, now: date(12, 12), calendar: calendar)
        XCTAssertEqual(result.retired.map(\.hasPlace), [false])
        XCTAssertEqual(TimetableConversion.currentMeetings(result, calendar: calendar).map(\.placeID), ["sci"])
    }

    // MARK: Undone late

    private func entry(_ s: Schedule) throws -> (occ: ClassOccurrence, entry: NotOnThisWeek.Entry) {
        var s = s
        let occ = try XCTUnwrap(s.occurrences(on: date(7), calendar: calendar).last)
        try s.markNotOn(occ, at: date(5))
        return (occ, try XCTUnwrap(s.notOn?.entry(occ.id)))
    }

    func testAnUndoAfterTheStartIsRemembered() throws {
        let (occ, marked) = try entry(schedule())
        let late = try XCTUnwrap(NotOnThisWeekStore.partUnwatchedRecord(marked, existing: nil, undoneAt: date(7, 10, 45)))
        XCTAssertEqual(late.occurrenceID, occ.id)
        XCTAssertEqual(late.status, .watching, "still the tracker's to finish")
        XCTAssertEqual(late.partUnwatched, true)
        XCTAssertNil(NotOnThisWeekStore.partUnwatchedRecord(marked, existing: nil, undoneAt: date(7, 10, 15)), "nothing missed yet")
        // What was measured before the mark is kept.
        var seen = VisitRecord(occurrenceID: occ.id, meetingID: occ.meeting.id, scheduledStart: occ.start, scheduledEnd: occ.end)
        seen.arrival = occ.start
        XCTAssertEqual(NotOnThisWeekStore.partUnwatchedRecord(marked, existing: seen, undoneAt: date(7, 10, 45))?.arrival, occ.start)
    }

    @MainActor
    func testTheBackfillFinishesItWhenTheTrackerDidNot() {
        var record = VisitRecord(occurrenceID: "o", meetingID: "m", scheduledStart: date(7, 10), scheduledEnd: date(7, 11))
        XCTAssertTrue(ResultBackfill.hasResult(record, locationOn: true), "being watched")
        XCTAssertFalse(ResultBackfill.hasResult(record, locationOn: false))
        record.partUnwatched = true
        XCTAssertFalse(ResultBackfill.hasResult(record, locationOn: true))
        record.status = .verified
        XCTAssertTrue(ResultBackfill.hasResult(record, locationOn: true))
    }

    func testRecordsSavedBeforeStillLoad() throws {
        let record = VisitRecord(occurrenceID: "o", meetingID: "m", scheduledStart: date(7, 10), scheduledEnd: date(7, 11))
        let data = try JSONEncoder().encode(record)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("partUnwatched"), "same shape as before")
        XCTAssertEqual(try JSONDecoder().decode(VisitRecord.self, from: data), record)
    }

    // MARK: My week, for the calendar

    @MainActor
    func testMyClassesInAWeek() throws {
        var s = schedule()
        let bio = try XCTUnwrap(s.occurrences(on: date(14), calendar: calendar).last)
        try s.markNotOn(bio, at: date(5))
        let week = Scoring.weekInterval(containing: date(14), calendar: calendar)
        let mine = NotOnThisWeekStore.classes(in: week, schedule: s, countTestClasses: false, calendar: calendar)
        XCTAssertEqual(mine.map(\.classLabel), ["Imported", "Bio 101"])
        XCTAssertEqual(mine.map(\.notOnThisWeek), [false, true])
        XCTAssertEqual(mine.last?.id, bio.id)
        XCTAssertEqual(mine.last?.classID, "bio")
        XCTAssertEqual(s.occurrence(id: bio.id, calendar: calendar), bio, "found by its id, marked or not")
        XCTAssertNil(s.occurrence(id: "bio#r0#d5:20270115", calendar: calendar))
        XCTAssertNil(s.occurrence(id: "nonsense", calendar: calendar))
    }
}

/// Overlapping reloads publish in order, and only the newest does.
@MainActor
final class ReloadQueueTests: XCTestCase {
    func testAnOlderReloadNeverPublishesAfterANewerOne() async {
        let queue = ReloadQueue()
        var log: [String] = []
        let old = queue.begin()
        let new = queue.begin()
        let newDone = await queue.run(new) { log.append("new") }
        let oldDone = await queue.run(old) { log.append("old") }
        XCTAssertEqual(log, ["new"], "it would bring back a mark the newer one withdrew")
        XCTAssertTrue(newDone)
        XCTAssertFalse(oldDone)
    }

    func testANewerReloadWaitsForTheOnePublishing() async {
        let queue = ReloadQueue()
        var log: [String] = []
        let old = queue.begin()
        let first = Task {
            await queue.run(old) {
                log.append("old starts")
                try? await Task.sleep(nanoseconds: 50_000_000)
                log.append("old ends")
            }
        }
        while log.isEmpty { await Task.yield() }
        let new = queue.begin()
        _ = await queue.run(new) { log.append("new") }
        XCTAssertEqual(log, ["old starts", "old ends", "new"], "so it can withdraw what the older one sent")
        let stillNewest = await first.value
        XCTAssertFalse(stillNewest)
    }

    func testSendingInTheBackgroundStopsNoReload() async {
        let queue = ReloadQueue()
        var log: [String] = []
        let reload = queue.begin()   // still signing in
        let sent = await queue.add { log.append("send"); return 1 }
        XCTAssertEqual(sent, 1)
        XCTAssertTrue(queue.isNewest(reload))
        let isNewest = await queue.run(reload) { log.append("reload") }
        XCTAssertTrue(isNewest, "it goes on to listen to the Crew")
        XCTAssertEqual(log, ["send", "reload"])
    }
}

/// Fake data mode through the same calls as real Crews (stage 4's "All").
@MainActor
final class FakeCrewsModelTests: XCTestCase {
    private var saved: (fake: Any?, count: Any?) = (nil, nil)

    override func setUp() async throws {
        let d = UserDefaults.standard
        saved = (d.object(forKey: DataFlags.useFakeDataKey), d.object(forKey: DataFlags.fakeCrewCountKey))
        DataFlags.useFakeData = true
        DataFlags.fakeCrewCount = 3
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(saved.fake, forKey: DataFlags.useFakeDataKey)
        UserDefaults.standard.set(saved.count, forKey: DataFlags.fakeCrewCountKey)
        SocialModel.shared.refresh()
    }

    private func model() async throws -> SocialModel {
        let social = SocialModel.shared
        social.refresh()
        try await wait { social.me != nil }
        return social
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done())
    }

    func testEveryFakeCrewIsReadableAndCanBeActedIn() async throws {
        let social = try await model()
        let ids = social.crewChoices.map(\.groupID)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(Set(social.crewSnapshots.keys), Set(ids), "the one on screen included")
        let shown = try XCTUnwrap(social.selectedCrewID)
        let other = try XCTUnwrap(ids.last { $0 != shown })
        XCTAssertEqual(social.crewSnapshots[other]?.loaded, .all)

        // Post to two Crews, then react, comment and put a badge on it in the one not on screen.
        let now = Date()
        let id = PhotoMetadata(takenAt: now)
        let message = await social.run(in: other) { _ = try await $0.publishPhoto(Data([1]), metadata: id) }
        XCTAssertNil(message)
        func mine() -> FeedItem? { social.crewSnapshots[other]?.posts.first { $0.memberID == "alex" && $0.createdAt == now } }
        try await wait { mine() != nil }
        let item = try XCTUnwrap(mine())
        let commented = await social.comment("nice one", on: item.id, in: other)
        XCTAssertNil(commented)
        let badged = await social.setPostBadge(.earlyBird, at: BadgePosition(x: 0.1, y: 0.9), on: item.id, in: other)
        XCTAssertNil(badged)
        let entry = try XCTUnwrap(social.crewSnapshots[other]?.feed(at: now, calendar: .current).first { $0.item.id == item.id })
        let reacted = await social.toggleReaction("🔥", on: entry, in: other)
        XCTAssertNil(reacted)
        try await wait { social.crewSnapshots[other]?.reactions.contains { $0.itemID == item.id && $0.memberID == "alex" } == true }
        let snap = try XCTUnwrap(social.crewSnapshots[other])
        XCTAssertNotNil(snap.myComment(on: item.id, by: "alex"))
        XCTAssertEqual(snap.posts.first { $0.id == item.id }?.badgePosition, BadgePosition(x: 0.1, y: 0.9))
        XCTAssertFalse(social.crewSnapshots[shown]?.posts.contains { $0.id == item.id } ?? true, "only there")
        let unknown = await social.vote("nope", keep: true, in: "not-my-crew")
        XCTAssertEqual(unknown, SocialErrorText.notInCircle)
    }

    func testMarkingAFakeClassReachesEveryFakeCrewAndHome() async throws {
        let social = try await model()
        let now = Date()
        let week = DateInterval(start: now, duration: 8 * 86_400)
        // Next week's classes are there too, so there is always one that isn't over.
        let planned = try XCTUnwrap(NotOnThisWeekStore.classes(in: week, now: now).last { !$0.notOnThisWeek && $0.canChangeNotOn(at: now) })
        let marked = await NotOnThisWeekStore.set(true, for: planned.id, now: now)
        XCTAssertNil(marked)
        XCTAssertEqual(NotOnThisWeekStore.classes(in: week, now: now).first { $0.id == planned.id }?.notOnThisWeek, true)
        for snap in social.crewSnapshots.values {
            XCTAssertTrue(snap.notOnIDs(of: "alex").contains(planned.id), snap.group.name)
        }
        XCTAssertEqual(AppDataModel.shared.session(id: planned.id)?.notOnThisWeek, true, "Home and Me")

        let undone = await NotOnThisWeekStore.set(false, for: planned.id, now: now)
        XCTAssertNil(undone)
        XCTAssertEqual(NotOnThisWeekStore.classes(in: week, now: now).first { $0.id == planned.id }?.notOnThisWeek, false)
        XCTAssertNil(AppDataModel.shared.session(id: planned.id))
        let gone = await NotOnThisWeekStore.set(true, for: "nope:20270101", now: now)
        XCTAssertEqual(gone, NotOnThisWeekStore.noSuchClass)
    }
}
