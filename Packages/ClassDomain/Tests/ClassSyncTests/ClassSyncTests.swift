import XCTest
import ClassDomain
import ClassSync

private func newYorkCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar
}

final class SeedDataTests: XCTestCase {
    let calendar = newYorkCalendar()
    /// Thursday 17 Dec 2026, 16:00 New York.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    func testSameInputsGiveTheSameOutput() {
        let a = SeedData.generate(now: now, calendar: calendar)
        let b = SeedData.generate(now: now, calendar: calendar)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, SeedData.generate(now: now, calendar: calendar, seed: 7))
    }

    func testShape() {
        let seed = SeedData.generate(now: now, calendar: calendar)
        XCTAssertTrue((4...5).contains(seed.members.count))
        XCTAssertEqual(seed.group.memberIDs, seed.members.map(\.id))
        XCTAssertFalse(seed.group.agreement.isEmpty)

        // Nothing from the future (except this week's lab, marked "Not on this week"), roughly six
        // weeks back.
        XCTAssertTrue(seed.summaries.allSatisfy { $0.scheduledEnd <= now || $0.notOnThisWeek })
        let firstMonday = calendar.date(byAdding: .day, value: -35,
                                        to: Scoring.weekInterval(containing: now, calendar: calendar).start)!
        XCTAssertEqual(seed.summaries.map(\.scheduledStart).min().map { calendar.startOfDay(for: $0) }, firstMonday)

        // Unique per member, as the tracker's occurrence ids are.
        XCTAssertEqual(Set(seed.summaries.map(\.key)).count, seed.summaries.count)

        // Several classes, 2–3 meetings a week each.
        let realClasses = Set(seed.summaries.filter { !$0.isTest }.map(\.classID))
        XCTAssertGreaterThanOrEqual(realClasses.count, 4)
        for member in seed.members {
            let mine = seed.summaries.filter { $0.memberID == member.id && !$0.isTest }
            XCTAssertGreaterThan(mine.count, 6 * 5, member.id)
        }
    }

    func testMixedStatuses() {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let statuses = Set(seed.summaries.filter { !$0.isCancelled }.map(\.status))
        XCTAssertEqual(statuses, Set(SessionStatus.allCases))
        let verified = seed.summaries.filter { $0.status == .verified && !$0.isCancelled }.count
        XCTAssertGreaterThan(Double(verified) / Double(seed.summaries.count), 0.5, "mostly verified")
        XCTAssertGreaterThanOrEqual(Set(seed.summaries.filter(\.isCancelled).map(\.scheduledStart)).count, 2)
        XCTAssertTrue(seed.summaries.contains { $0.isTest })
        XCTAssertTrue(seed.summaries.contains { $0.isPending(at: now) }, "at least one pending Unverified")
        XCTAssertTrue(seed.summaries.contains { $0.status == .unverified && $0.isResolved })
        XCTAssertTrue(seed.summaries.contains { $0.photoID != nil })
    }

    func testScreensHaveSomethingToRender() {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let ids = seed.members.map(\.id)

        let weekly = Scoring.weeklyLeaderboard(memberIDs: ids, sessions: seed.summaries,
                                               weekContaining: now, calendar: calendar, at: now)
        XCTAssertEqual(weekly.count, ids.count)
        XCTAssertTrue(weekly.allSatisfy { $0.score.countedCount > 0 })

        let monthly = Scoring.monthlyLeaderboard(memberIDs: ids, sessions: seed.summaries,
                                                 monthContaining: now, calendar: calendar, at: now)
        XCTAssertTrue(monthly.allSatisfy { $0.score.countedCount > 0 })

        // The sample season covers every seeded session, so its standings match all-time ones.
        XCTAssertTrue(seed.season.isValid)
        XCTAssertTrue(seed.summaries.allSatisfy { seed.season.contains($0.scheduledStart) })
        let season = Scoring.seasonLeaderboard(memberIDs: ids, sessions: seed.summaries, season: seed.season, at: now)
        XCTAssertEqual(Scoring.titleHolders(season).count, 1)

        let all = Scoring.leaderboard(memberIDs: ids, sessions: seed.summaries,
                                      in: DateInterval(start: .distantPast, end: .distantFuture), at: now)
        let percents = Set(all.compactMap(\.score.attendancePercent))
        XCTAssertGreaterThan(percents.count, 1, "friends should not all tie")

        let badges = Badges.earned(by: "alex", sessions: seed.summaries, terms: seed.terms, calendar: calendar, at: now)
        XCTAssertTrue(badges.contains { $0.kind == .tenStreak })
        XCTAssertTrue(badges.contains { $0.kind == .perfectWeek })
        XCTAssertTrue(badges.contains { $0.kind == .fullTerm })

        let streaks = Streaks.classStreaks(for: "alex", sessions: seed.summaries, at: now)
        XCTAssertGreaterThanOrEqual(streaks["calc2"]?.current ?? 0, 10)
    }

    func testDifferentWeeksCount() {
        let two = SeedData.generate(now: now, calendar: calendar, weeks: 2)
        let earliest = two.summaries.map(\.scheduledStart).min()!
        XCTAssertGreaterThanOrEqual(earliest, calendar.date(byAdding: .day, value: -7,
                                                            to: Scoring.weekInterval(containing: now, calendar: calendar).start)!)
    }
}

final class FakeSyncTests: XCTestCase {
    let calendar = newYorkCalendar()
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 16))! }

    private func mySession(_ id: String, start: Date, present: Int, member: String = "alex") -> SessionSummary {
        SessionSummary(id: id, memberID: member, classID: "calc2", classLabel: "Calculus II",
                       scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                       minutesPresent: present, status: .verified)
    }

    func testPublishAndObserveRoundTrip() async throws {
        let seed = SeedData.generate(now: now, calendar: calendar)
        let sync = FakeSync(seed: seed, calendar: calendar, now: { [now] in now })
        let me = try await sync.currentMember()
        XCTAssertEqual(me.id, "alex")

        let stream = await sync.observeGroup()
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first?.summaries.count, seed.summaries.count)
        XCTAssertEqual(first?.members, seed.members)
        XCTAssertEqual(first?.group, seed.group)

        let new = mySession("calc2-alex:20261218", start: now.addingTimeInterval(3600), present: 45)
        try await sync.publish([new])
        let second = await iterator.next()
        XCTAssertEqual(second?.summaries.count, seed.summaries.count + 1)
        XCTAssertEqual(second?.summaries.first { $0.key == new.key }, new)

        // Republishing the same occurrence replaces it.
        var updated = new
        updated.minutesPresent = 20
        try await sync.publish([updated])
        let third = await iterator.next()
        XCTAssertEqual(third?.summaries.count, seed.summaries.count + 1)
        XCTAssertEqual(third?.summaries.first { $0.key == new.key }?.minutesPresent, 20)
    }

    func testSnapshotIsSortedAndSameOccurrenceIDFromTwoMembersDoesNotCollide() async throws {
        let group = FriendGroup(id: "g", name: "G", memberIDs: ["alex", "sam"], agreement: "")
        let sync = FakeSync(currentMember: Member(id: "alex", displayName: "Alex"), group: group,
                            members: [Member(id: "alex", displayName: "Alex"), Member(id: "sam", displayName: "Sam")],
                            calendar: calendar, now: { [now] in now })
        try await sync.publish([mySession("m1:20261217", start: now, present: 50)])
        await sync.simulateRemotePublish([mySession("m1:20261217", start: now.addingTimeInterval(-3600), present: 10, member: "sam")])
        let snap = await sync.snapshot()
        XCTAssertEqual(snap.summaries.map(\.memberID), ["sam", "alex"])
    }

    func testCannotPublishSomeoneElsesSummaries() async {
        let sync = FakeSync(seed: SeedData.generate(now: now, calendar: calendar), calendar: calendar, now: { [now] in now })
        do {
            try await sync.publish([mySession("x", start: now, present: 50, member: "sam")])
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? SyncError, .notCurrentMember("sam"))
        }
    }

    func testRemotePublishReachesObservers() async {
        let sync = FakeSync(seed: SeedData.generate(now: now, calendar: calendar), currentMemberID: "sam",
                            calendar: calendar, now: { [now] in now })
        let me = try? await sync.currentMember()
        XCTAssertEqual(me?.id, "sam")
        var iterator = await sync.observeGroup().makeAsyncIterator()
        _ = await iterator.next()
        await sync.simulateRemotePublish([mySession("late", start: now, present: 30, member: "riley")])
        let snap = await iterator.next()
        XCTAssertTrue(snap?.summaries.contains { $0.id == "late" && $0.memberID == "riley" } ?? false)
    }

    func testPhotoPublish() async throws {
        let sync = FakeSync(seed: SeedData.generate(now: now, calendar: calendar), calendar: calendar, now: { [now] in now })
        let meta = PhotoMetadata(sessionID: "calc2-alex:20261217", classID: "calc2", takenAt: now)
        let id1 = try await sync.publishPhoto(Data([1, 2, 3]), metadata: meta)
        let id2 = try await sync.publishPhoto(Data([4]), metadata: meta)
        XCTAssertNotEqual(id1, id2)
        let stored = await sync.photo(id: id1)
        XCTAssertEqual(stored, Data([1, 2, 3]))
        let storedMeta = await sync.photoMetadata(id: id1)
        XCTAssertEqual(storedMeta, meta)
        do {
            _ = try await sync.publishPhoto(Data(), metadata: meta)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? SyncError, .emptyPhoto)
        }
    }

    func testSnapshotsAreCodable() async throws {
        let sync = FakeSync(seed: SeedData.generate(now: now, calendar: calendar), calendar: calendar, now: { [now] in now })
        let snap = await sync.snapshot()
        let decoded = try JSONDecoder().decode(GroupSnapshot.self, from: JSONEncoder().encode(snap))
        XCTAssertEqual(decoded, snap)
    }

    func testCancelledObserverIsRemoved() async throws {
        let sync = FakeSync(seed: SeedData.generate(now: now, calendar: calendar), calendar: calendar, now: { [now] in now })
        let task = Task {
            for await _ in await sync.observeGroup() {}
        }
        // Wait for the observer to register.
        var count = 0
        for _ in 0..<200 {
            count = await sync.observerCount
            if count == 1 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(count, 1)
        task.cancel()
        for _ in 0..<200 {
            count = await sync.observerCount
            if count == 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(count, 0)
    }
}
