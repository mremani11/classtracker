import XCTest
import FirebaseFirestore
import ClassDomain
import ClassSync
@testable import ClassTracker

/// How my timetable becomes a number per day, and how that travels (D41).
final class DueClassesAdapterTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    /// Weekly from Mon 4 Jan to Fri 29 Jan 2027. Weekday 2 is Monday.
    private func meeting(_ id: String, weekday: Int, hour: Int = 10, isTest: Bool = false) -> ClassMeeting {
        ClassMeeting(id: id, className: id, placeID: ClassMeeting.noPlaceID, weekday: weekday, startMinute: hour * 60, endMinute: hour * 60 + 50,
                     termStart: at(1, 4), termEnd: at(1, 29), isTest: isTest)
    }

    private func result(_ id: String, _ day: Date, isTest: Bool = false, notOn: Bool = false) -> SessionSummary {
        SessionSummary(id: id, memberID: "me", classID: "bio", classLabel: "Bio", scheduledStart: day, scheduledEnd: day.addingTimeInterval(3000),
                       minutesPresent: 0, status: .unverified, isTest: isTest, notOnThisWeek: notOn)
    }

    /// Counted on Mon 11 Jan 2027 at noon.
    private func count(_ schedule: Schedule, mine: [SessionSummary] = [], addedAt: [String: Date] = [:], tests: Bool = false,
                       lastRun: Date? = nil) -> DueClasses {
        DueClasses.count(schedule, mine: mine, addedAt: addedAt, lastRun: lastRun ?? at(1, 11, 12), countTestClasses: tests, calendar: calendar)
    }

    func testANumberForEachDayUntilTheTermEnds() {
        let d = count(Schedule(meetings: [meeting("chem", weekday: 2, hour: 14), meeting("bio", weekday: 3), meeting("art", weekday: 3, hour: 15)]))
        XCTAssertEqual(d.from, CalendarDay(year: 2027, month: 1, day: 11))
        XCTAssertEqual(d.zone, "America/New_York")
        XCTAssertEqual(d.days.count, 35)
        XCTAssertEqual(Array(d.days.prefix(8)), [1, 2, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(d.days.reduce(0, +), 9, "three weeks of it, then the term is over")
    }

    func testAClassThatIsOverCountsOnlyWithAResult() {
        let schedule = Schedule(meetings: [meeting("bio", weekday: 2)])   // 10:00, over at noon
        XCTAssertEqual(count(schedule).days.first, 0, "the phone knows that nobody can tell")
        XCTAssertEqual(count(schedule, mine: [result("bio:20270111", at(1, 11, 10))]).days.first, 1)
        XCTAssertEqual(count(Schedule(), mine: [result("bio:20270111", at(1, 11, 10))]).days.first, 1, "deleted since")
        XCTAssertEqual(count(schedule, mine: [result("bio:20270111", at(1, 11, 10), notOn: true)]).days.first, 0)
        XCTAssertEqual(count(schedule, mine: [result("bio:20270104", at(1, 4, 10))]).days.first, 0, "another day's")
    }

    /// The app is opened just after a class I skipped, and never again.
    func testAClassCountsUntilItsResultCanBeMade() {
        let schedule = Schedule(meetings: [meeting("bio", weekday: 2)]), end = at(1, 11, 10).addingTimeInterval(50 * 60)
        let resultDue = end.addingTimeInterval(Attendance.photoWindowAfter)
        for (lastRun, number) in [(end, 1), (resultDue.addingTimeInterval(-1), 1), (resultDue, 0)] {
            let d = count(schedule, lastRun: lastRun)
            XCTAssertEqual(d.days.first, number, "\(lastRun)")
            XCTAssertEqual(d.from, CalendarDay(year: 2027, month: 1, day: 11))
        }
    }

    func testAlsoWhenThatIsAfterMidnight() {
        let monday = CalendarDay(year: 2027, month: 1, day: 11), tuesday = CalendarDay(year: 2027, month: 1, day: 12)
        var late = meeting("late", weekday: 2, hour: 23)
        // Over at 23:58, and at 0:30 the next day.
        for endMinute in [23 * 60 + 58, 24 * 60 + 30] {
            late.endMinute = endMinute
            let schedule = Schedule(meetings: [meeting("bio", weekday: 2), late, meeting("art", weekday: 3)])
            let resultDue = at(1, 11).addingTimeInterval(Double(endMinute) * 60 + Attendance.photoWindowAfter)
            let before = count(schedule, mine: [result("bio:20270111", at(1, 11, 10))], lastRun: resultDue.addingTimeInterval(-60))
            XCTAssertEqual(before.from, monday)
            XCTAssertEqual(Array(before.days.prefix(3)), [2, 1, 0], "with the one that has its result")
            XCTAssertEqual(before.days.count, DueClasses.daysAhead)
            let after = count(schedule, lastRun: resultDue)
            XCTAssertEqual(after.from, tuesday)
            XCTAssertEqual(Array(after.days.prefix(3)), [1, 0, 0])
        }
    }

    func testAClassWithAResultIsNotCountedTwice() {
        let schedule = Schedule(meetings: [meeting("chem", weekday: 2, hour: 14)])
        XCTAssertEqual(count(schedule, mine: [result("chem:20270111", at(1, 11, 14))]).days.first, 1, "a photo before it's over")
    }

    func testOffAndTestClassesAndOnesAddedLate() {
        var schedule = Schedule(meetings: [meeting("bio", weekday: 3), meeting("home", weekday: 3, hour: 9, isTest: true)])
        XCTAssertEqual(count(schedule).days[1], 1)
        XCTAssertEqual(count(schedule, tests: true).days[1], 2)
        XCTAssertEqual(count(schedule, addedAt: ["bio": at(1, 12, 11)]).days[1], 0, "added an hour after it started")
        XCTAssertEqual(count(schedule, addedAt: ["bio": at(1, 12, 11)]).days[8], 1, "the next one counts")
        schedule.notOn = NotOnThisWeek(entries: [.init(id: "bio:20270112", meetingID: "bio", scheduledStart: at(1, 12, 10),
                                                       scheduledEnd: at(1, 12, 11), markedAt: at(1, 11))])
        XCTAssertEqual(count(schedule).days[1], 0)
        XCTAssertEqual(count(schedule).days[8], 1)
    }

    func testTheFieldRoundTrips() throws {
        let day = CalendarDay(year: 2027, month: 1, day: 11)
        let due = DueClasses(from: day, zone: "America/New_York", days: [0, 2, 3], absences: [.init(first: day.adding(days: -9), back: day)])
        let f = FirestoreLayout.dueFields(due)
        XCTAssertEqual(f["from"] as? String, "20270111")
        XCTAssertEqual(f["days"] as? String, "023")
        XCTAssertEqual(f["away"] as? [String], ["20270102-20270111"])
        XCTAssertEqual(FirestoreLayout.due(f), due)
        XCTAssertEqual(FirestoreLayout.member(id: "a", fields: ["displayName": "A", "due": f]).due, due)
        XCTAssertNil(FirestoreLayout.dueFields(.unknown(now: at(1, 11), calendar: calendar))["away"])
    }

    func testAnUnreadableFieldIsNoNumber() {
        let good: [String: Any] = ["from": "20270111", "zone": "America/New_York", "days": "1"]
        XCTAssertNotNil(FirestoreLayout.due(good))
        for (key, value) in [("from", "x"), ("from", 5), ("zone", "nowhere at all"), ("days", "1a"), ("days", 1)] as [(String, Any)] {
            XCTAssertNil(FirestoreLayout.due(good.merging([key: value]) { $1 }), "\(key): \(value)")
        }
        XCTAssertNil(FirestoreLayout.due(nil))
        XCTAssertNil(FirestoreLayout.member(id: "a", fields: ["displayName": "A"]).due, "an app from before this")
    }

    func testTheRulesKnowTheSameLimits() throws {
        let rules = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/firestore.rules"), encoding: .utf8)
        XCTAssertTrue(rules.contains("'\(FirestoreLayout.dueField)'"))
        XCTAssertTrue(rules.contains("^[0-9]{0,\(DueClasses.daysAhead)}$"))
        XCTAssertTrue(rules.contains("d.away.size() <= \(DueClasses.maxAbsences)"))
        XCTAssertTrue(rules.contains("duration.value(\(Int(PhotoCleanup.anyonesAge / 86_400)), 'd')"))
    }

    func testACopyFromThisPhoneSaysUpToWhenItsRight() {
        let heard = at(1, 11)
        let a = SnapshotAssembler(groupID: "g", calendar: calendar, set: .light, lastHeard: { heard })
        _ = a.update(groupFields: ["name": "Flat 4"])
        _ = a.update(posts: [])
        _ = a.update(cancellations: [])
        _ = a.update(members: [Member(id: "me", displayName: "Me")], isLive: false)
        XCTAssertEqual(a.update(summaries: [], isLive: false)?.heardUntil, heard)
        XCTAssertEqual(a.update(members: [Member(id: "me", displayName: "Me")], isLive: true)?.heardUntil, heard, "the classes aren't confirmed yet")
        XCTAssertFalse(a.isLive)
        let live = a.update(summaries: [], isLive: true)
        XCTAssertNotNil(live)
        XCTAssertNil(live?.heardUntil)
        XCTAssertTrue(a.isLive)
        XCTAssertEqual(a.update(summaries: [], isLive: false)?.heardUntil, heard, "the connection is lost")
    }

    @MainActor
    func testWhoElseIsThereIsUnknownUntilTheServerSaysSo() {
        func look(_ knows: Bool) -> CrewLook {
            CrewLook(id: "g", name: "Flat 4",
                     snapshot: GroupSnapshot(group: FriendGroup(id: "g", name: "Flat 4", memberIDs: ["me"], agreement: ""),
                                             members: [Member(id: "me", displayName: "Me")], summaries: [], knowsMembers: knows),
                     sessions: [], board: [], standing: nil, photos: [], unseen: 0)
        }
        XCTAssertEqual(look(false).knownMemberCount, 0)
        XCTAssertEqual(look(true).knownMemberCount, 1)
    }
}

/// `FirebaseSync+Upkeep`, leaving and being removed, on the real Firebase SDK, offline.
final class CrewUpkeepTests: XCTestCase {
    private let me = "uidA"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)   // Fri 15 Jan 2027, 08:00 UTC
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private var db: Firestore!
    private var groupID = ""
    private var store: CircleStore!

    override func setUp() async throws {
        db = try await FirestoreSelfTest.offlineFirestore()
        groupID = "selftest-\(UUID().uuidString)"
        let suite = "ct-tests-\(UUID().uuidString)"
        store = CircleStore(defaults: UserDefaults(suiteName: suite)!)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        write("members/\(me)", ["displayName": "Alex", "joinCode": "ABCDEF"])
    }

    private func ref(_ path: String) -> DocumentReference {
        let parts = path.split(separator: "/").map(String.init)
        return db.collection(FirestoreLayout.groups).document(groupID).collection(parts[0]).document(parts[1])
    }

    private func write(_ path: String, _ fields: [String: Any]) { ref(path).setData(fields, completion: { _ in }) }

    private func read(_ path: String) async -> [String: Any]? {
        (try? await ref(path).getDocument(source: .cache))?.data().map(FirebaseSync.plain)
    }

    private struct Offline: Error {}

    /// - Parameters:
    ///   - phone: the phone's clock, `server`: the server's (nil: not known).
    ///   - fields: what the server has at a path like "photos/uidA_old". Throws: it can't be read.
    private func launch(phone: Date? = nil, server: Date?? = .none,
                        fields: @escaping @Sendable (String) throws -> [String: Any]? = { _ in ["displayName": "Alex"] }) -> FirebaseSync {
        let now = phone ?? self.now, me = self.me, time = server ?? self.now
        return FirebaseSync(groupID: groupID, fallbackDisplayName: "Alex", db: db, store: store, calendar: calendar, identity: { me },
                            server: ServerLookup(waitForQueue: { _ in }, fields: { ref in
                                try fields("\(ref.parent.collectionID)/\(ref.documentID)")
                            }, time: { time }), now: { now })
    }

    private func due(_ day: Int, _ days: [Int] = [1]) -> DueClasses {
        DueClasses(from: CalendarDay(year: 2027, month: 1, day: day), zone: "UTC", days: days)
    }

    func testTheNumberIsSentOnceAndAgainWhenItChanges() async throws {
        let sync = launch()
        await sync.shareDue(due(15))
        let first = await read("members/\(me)")
        XCTAssertEqual(FirestoreLayout.due(first?["due"]), due(15))
        XCTAssertEqual(first?["displayName"] as? String, "Alex", "nothing else changes")

        write("members/\(me)", ["displayName": "Alex"])   // to see whether it's written again
        await launch().shareDue(due(15))
        let same = await read("members/\(me)")
        XCTAssertNil(same?["due"])
        await launch().shareDue(due(16))
        let next = await read("members/\(me)")
        XCTAssertEqual(FirestoreLayout.due(next?["due"]), due(16))
    }

    func testAnAbsenceIsRememberedAlsoByAPhoneThatForgot() async throws {
        await launch(fields: { _ in
            ["displayName": "Alex", "due": FirestoreLayout.dueFields(DueClasses(from: CalendarDay(year: 2026, month: 12, day: 1), zone: "UTC", days: [1]))]
        }).shareDue(due(15))
        let member = await read("members/\(me)")
        XCTAssertEqual(FirestoreLayout.due(member?["due"])?.absences,
                       [.init(first: CalendarDay(year: 2027, month: 1, day: 5), back: CalendarDay(year: 2027, month: 1, day: 15))])
    }

    func testNothingIsSharedWhenWhatWasThereCantBeRead() async throws {
        await launch(fields: { _ in throw Offline() }).shareDue(due(15))   // it could be there
        await launch(fields: { _ in nil }).shareDue(due(15))    // something I sent hasn't arrived
        await launch(fields: { _ in [:] }).shareDue(due(15))    // I'm not in the list there
        let member = await read("members/\(me)")
        XCTAssertNil(member?["due"])
        XCTAssertNil(store.due(groupID: groupID, memberID: me))
        await launch().shareDue(due(15))
        XCTAssertEqual(store.due(groupID: groupID, memberID: me), due(15))
    }

    func testAWrongClockSharesNothing() async throws {
        await launch().shareDue(due(15))
        await launch(phone: now.addingTimeInterval(60 * 86_400)).shareDue(DueClasses(from: CalendarDay(year: 2027, month: 3, day: 16), zone: "UTC", days: []))
        await launch(phone: now.addingTimeInterval(-60 * 86_400)).shareDue(DueClasses(from: CalendarDay(year: 2026, month: 11, day: 16), zone: "UTC", days: []))
        await launch(server: .some(nil)).shareDue(due(16))
        XCTAssertEqual(store.due(groupID: groupID, memberID: me), due(15))
        await launch().shareDue(due(16))
        let member = await read("members/\(me)")
        XCTAssertEqual(FirestoreLayout.due(member?["due"]), due(16))
    }

    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date?
        private var asked = 0
        var time: Date? {
            get { lock.withLock { asked += 1; return value } }
            set { lock.withLock { value = newValue } }
        }
        var count: Int { lock.withLock { asked } }
    }

    private func launch(_ server: Server, phone: @escaping @Sendable () -> Date) -> FirebaseSync {
        let me = self.me
        return FirebaseSync(groupID: groupID, fallbackDisplayName: "Alex", db: db, store: store, calendar: calendar, identity: { me },
                            server: ServerLookup(waitForQueue: { _ in }, fields: { _ in ["displayName": "Alex"] }, time: { server.time }),
                            now: phone)
    }

    func testWhatWaitedForTheConnectionGoesOutWhenItsBack() async {
        let server = Server(), now = self.now
        let sync = launch(server, phone: { now })
        await sync.shareDue(due(14))
        await sync.shareDue(due(15))
        XCTAssertNil(store.due(groupID: groupID, memberID: me))
        server.time = now
        await sync.shareWantedDue()   // what `listenLive` does
        XCTAssertEqual(store.due(groupID: groupID, memberID: me), due(15), "the latest")
        let asked = server.count
        await sync.shareWantedDue()
        XCTAssertEqual(server.count, asked, "nothing waits any more")
    }

    func testACountMadeWithAWrongClockIsntSharedOnceTheClockIsRight() async {
        let server = Server(), phone = Server(), now = self.now
        phone.time = now.addingTimeInterval(-60 * 86_400)
        let sync = launch(server, phone: { phone.time ?? now })
        await sync.shareDue(DueClasses(from: CalendarDay(year: 2026, month: 11, day: 16), zone: "UTC", days: [1]))   // offline
        phone.time = now
        server.time = now
        await sync.shareWantedDue()
        XCTAssertNil(store.due(groupID: groupID, memberID: me))
        await sync.shareDue(due(15))
        XCTAssertEqual(store.due(groupID: groupID, memberID: me), due(15))
    }

    private func photo(_ id: String, takenDaysAgo days: Double) -> CrewPhoto {
        CrewPhoto(archiveID: id, sessionID: "bio", takenAt: now.addingTimeInterval(-days * 86_400), sharedID: "\(me)_\(id)")
    }

    func testNothingIsDeletedOnThePhonesWordAlone() async throws {
        let now = self.now
        write("photos/\(me)_p", ["memberId": me])
        let recent: @Sendable (String) throws -> [String: Any]? = { _ in ["createdAt": now.addingTimeInterval(-86_400)] }
        let old: @Sendable (String) throws -> [String: Any]? = { _ in ["createdAt": now.addingTimeInterval(-20 * 86_400)] }
        // The phone's clock is two months ahead, so yesterday's photo looks old.
        await launch(phone: now.addingTimeInterval(60 * 86_400), fields: recent).deleteOldPhotos(mine: [photo("p", takenDaysAgo: 1)])
        // It was behind when the photo was taken, or the photo was sent late.
        await launch(fields: recent).deleteOldPhotos(mine: [photo("p", takenDaysAgo: 40)])
        // The server's time isn't known, or the photo can't be looked up.
        await launch(server: .some(nil), fields: old).deleteOldPhotos(mine: [photo("p", takenDaysAgo: 20)])
        await launch(fields: { _ in throw Offline() }).deleteOldPhotos(mine: [photo("p", takenDaysAgo: 20)])
        let kept = await read("photos/\(me)_p")
        XCTAssertNotNil(kept)
        XCTAssertEqual(store.cleanup(groupID: groupID, memberID: me).done, [])

        await launch(fields: old).deleteOldPhotos(mine: [photo("p", takenDaysAgo: 20)])
        let gone = await read("photos/\(me)_p")
        XCTAssertNil(gone)
    }

    func testAPhotoThatIsGoneIsntAskedForAgain() async throws {
        await launch(fields: { _ in [:] }).deleteOldPhotos(mine: [photo("p", takenDaysAgo: 20)])
        XCTAssertEqual(store.cleanup(groupID: groupID, memberID: me).done, ["\(me)_p"])
    }

    func testOnlyMyOldPhotosGoAndTheirPostsStay() async throws {
        let now = self.now
        let old = now.addingTimeInterval(-20 * 86_400), recent = now.addingTimeInterval(-2 * 86_400)
        for id in ["\(me)_old", "\(me)_new", "uidB_old"] {
            write("photos/\(id)", ["memberId": String(id.prefix(4))])
            write("feed/\(id)", ["authorId": String(id.prefix(4))])
        }
        await launch(fields: { _ in ["createdAt": now.addingTimeInterval(-20 * 86_400)] }).deleteOldPhotos(mine: [
            CrewPhoto(archiveID: "1", sessionID: "bio", takenAt: old, sharedID: "\(me)_old"),
            CrewPhoto(archiveID: "2", sessionID: "bio", takenAt: recent, sharedID: "\(me)_new"),
            CrewPhoto(archiveID: "3", sessionID: "bio", takenAt: old, sharedID: "uidB_old"),
        ])
        let gone = await read("photos/\(me)_old"), post = await read("feed/\(me)_old")
        let new = await read("photos/\(me)_new"), friends = await read("photos/uidB_old")
        XCTAssertNil(gone)
        XCTAssertNotNil(post)
        XCTAssertNotNil(new)
        XCTAssertNotNil(friends)
    }

    func testAnInstanceThatLeftDoesNothing() async throws {
        let sync = launch()
        sync.markLeft()
        await sync.shareDue(due(15))
        let member = await read("members/\(me)")
        XCTAssertNil(member?["due"])
        XCTAssertNil(store.due(groupID: groupID, memberID: me))
    }

    // MARK: Leaving and being removed

    private actor Exits { var all: [CrewExit] = []; func add(_ e: CrewExit) { all.append(e) } }

    @MainActor
    private func provider(_ exits: Exits, isDone: Bool) -> SyncProvider {
        let db = self.db!, calendar = self.calendar, me = self.me
        return SyncProvider(isFirebaseConfigured: true, store: store, currentUID: { me }, makeSync: { id, name, store in
            FirebaseSync(groupID: id, fallbackDisplayName: name, db: db, store: store, calendar: calendar, identity: { me })
        }, deleteMyThings: { exit, isWanted in
            guard await isWanted() else { return false }
            await exits.add(exit)
            return isDone
        })
    }

    @MainActor
    func testAnUnfinishedDeletionIsFinishedLater() async throws {
        let wasFake = DataFlags.useFakeData
        DataFlags.useFakeData = false
        defer { DataFlags.useFakeData = wasFake }
        let exit = CrewExit(groupID: groupID, memberID: me, inviteCode: "ABCDEF", leftAt: now)
        store.exits = [exit]
        let exits = Exits()
        provider(exits, isDone: false).settlePendingWrites()   // offline
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(store.exits, [exit])
        provider(exits, isDone: true).settlePendingWrites()   // the next launch
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(store.exits, [])
        let asked = await exits.all
        XCTAssertEqual(asked, [exit, exit])
    }

    @MainActor
    func testBeingRemovedTakesTheCrewAwayAndSaysSoOnce() async throws {
        store.membership = CircleMembership(groupID: groupID, groupName: "Flat 4", inviteCode: "ABCDEF")
        store.saveDue(due(15), groupID: groupID, memberID: me)
        let provider = self.provider(Exits(), isDone: true)
        await provider.wasRemoved(from: groupID)
        await provider.wasRemoved(from: groupID)
        XCTAssertNil(provider.crews.crew(groupID))
        XCTAssertNil(store.crews.crew(groupID))
        XCTAssertNil(store.due(groupID: groupID, memberID: me))
        XCTAssertEqual(provider.removedFrom.map(\.groupName), ["Flat 4"])
        XCTAssertEqual(self.provider(Exits(), isDone: true).removedFrom.map(\.groupName), ["Flat 4"], "said at the next launch too, until I've read it")
        provider.readRemoval()
        XCTAssertEqual(store.removedFrom, [])
        XCTAssertEqual(store.exits, [], "nothing is deleted unasked")
    }

    @MainActor
    func testTheCrewsNewInviteCodeIsKept() {
        store.membership = CircleMembership(groupID: groupID, groupName: "Flat 4", inviteCode: "ABCDEF")
        let provider = self.provider(Exits(), isDone: true)
        provider.tookCode("K7M4QX", for: groupID)
        XCTAssertEqual(provider.crews.crew(groupID)?.inviteCode, "K7M4QX")
        XCTAssertEqual(store.crews.crew(groupID)?.inviteCode, "K7M4QX", "at the next launch too")
        XCTAssertEqual(store.crews.crew(groupID)?.groupName, "Flat 4")
        provider.tookCode("no code", for: groupID)
        provider.tookCode("R4T9WZ", for: "another")
        XCTAssertEqual(provider.crews.crews.map(\.inviteCode), ["K7M4QX"])
    }

    @MainActor
    func testAfterBeingRemovedICanDeleteMyThings() async throws {
        store.membership = CircleMembership(groupID: groupID, groupName: "Flat 4", inviteCode: "ABCDEF")
        let exits = Exits(), provider = self.provider(exits, isDone: false)
        await provider.wasRemoved(from: groupID)
        let removal = try XCTUnwrap(provider.removedFrom.first)
        provider.readRemoval()   // the notice closes first
        provider.deleteThings(after: removal)
        XCTAssertEqual(store.exits, [removal.exit])
        try await Task.sleep(nanoseconds: 300_000_000)
        let asked = await exits.all
        XCTAssertEqual(asked, [removal.exit])
        XCTAssertEqual(store.exits, [removal.exit], "not done: it stays on the list")
    }

    @MainActor
    func testNothingGoesFromACrewIveJoinedAgain() async throws {
        store.membership = CircleMembership(groupID: groupID, groupName: "Flat 4", inviteCode: "ABCDEF")
        let exit = CrewExit(groupID: groupID, memberID: me, inviteCode: "ABCDEF", leftAt: now)
        provider(Exits(), isDone: true).deleteThings(after: CrewRemoval(groupName: "Flat 4", exit: exit))
        XCTAssertEqual(store.exits, [])
    }
}

/// The server's time, which a phone's clock can't change.
final class ServerClockTests: XCTestCase {
    private actor Asked { var count = 0; func add() -> Int { count += 1; return count } }

    func testTheHeader() {
        XCTAssertEqual(ServerClock.date(fromHeader: "Tue, 29 Dec 2026 00:28:27 GMT"), Date(timeIntervalSince1970: 1_798_504_107))
        XCTAssertNil(ServerClock.date(fromHeader: "yesterday"))
    }

    func testItsAskedUntilThereIsAnAnswerAndThenNotAgain() async throws {
        let asked = Asked(), then = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = ServerClock(ask: { await asked.add() == 1 ? nil : then })
        let offline = await clock.now()
        XCTAssertNil(offline)
        let first = await clock.now()
        XCTAssertEqual(try XCTUnwrap(first).timeIntervalSince(then), 0, accuracy: 5)
        let second = await clock.now()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(second), try XCTUnwrap(first))
        let count = await asked.count
        XCTAssertEqual(count, 2)
    }

    private final class Instants: @unchecked Sendable {
        private let lock = NSLock()
        private let start = ContinuousClock.now
        private var seconds: [Int]
        init(_ seconds: [Int]) { self.seconds = seconds }
        /// The next one; the last stays.
        func next() -> ContinuousClock.Instant {
            lock.withLock { start.advanced(by: .seconds(seconds.count > 1 ? seconds.removeFirst() : seconds[0])) }
        }
    }

    func testAnAnswerFromBeforeTheAppWasFrozenIsAskedAgain() async throws {
        let asked = Asked(), then = Date(timeIntervalSince1970: 1_800_000_000)
        // Asked at 0, noted an hour later. Asked again at 3600, noted a second later. Looked at after ten more.
        let instants = Instants([0, 3600, 3600, 3601, 3611])
        let clock = ServerClock(instant: { instants.next() }, ask: { then.addingTimeInterval(await asked.add() == 1 ? 0 : 3601) })
        let now = await clock.now()
        XCTAssertEqual(try XCTUnwrap(now).timeIntervalSince(then), 3611, accuracy: 0.01)
        let count = await asked.count
        XCTAssertEqual(count, 2)
    }
}
