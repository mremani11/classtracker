import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

final class HomeStatsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Smoke test: the seeded fake history computes every Home number without crashing.
    func testSeedDataHomeStatsCompute() {
        // A Thursday afternoon, so the current week has sessions.
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 17))!
        let seed = SeedData.generate(now: now, calendar: calendar)
        let me = seed.members[0]
        let stats = HomeStats.compute(me: me, members: seed.members, summaries: seed.summaries, terms: seed.terms,
                                      now: now, calendar: calendar)

        XCTAssertEqual(stats.me, me)
        XCTAssertEqual(stats.memberCount, seed.members.count)
        XCTAssertEqual(stats.weekly.count, seed.members.count)
        XCTAssertEqual(stats.yearly.count, seed.members.count)
        XCTAssertNotNil(stats.myWeeklyRank)
        XCTAssertGreaterThan(stats.week.countedCount, 0)
        XCTAssertNotNil(stats.week.attendancePercent)
        XCTAssertFalse(stats.classStreaks.isEmpty)
        XCTAssertGreaterThanOrEqual(stats.bestEverStreak, 10, "the seed gives the first member a perfect class")
        XCTAssertFalse(stats.badges.isEmpty, "the perfect class earns badges")
        XCTAssertFalse(stats.recent.isEmpty)
        XCTAssertTrue(stats.recent.allSatisfy { $0.memberID == me.id })
        XCTAssertEqual(stats.recent.map(\.scheduledStart), stats.recent.map(\.scheduledStart).sorted(by: >))
        XCTAssertEqual(stats.weekly.filter(\.isMe).count, 1)
        if let rank = stats.myWeeklyRank, rank > 1 {
            XCTAssertNotNil(stats.aboveName)
            XCTAssertNotNil(stats.gapToAbove)
        }
        XCTAssertTrue(stats.yearRange.contains(now))

        // Every session explains itself.
        for s in seed.summaries where s.memberID == me.id {
            XCTAssertFalse(SessionExplanation.text(for: s, at: now).isEmpty)
        }
    }

    func testEmptyLiveDataComputes() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 2, day: 4, hour: 12))!
        let me = Member(id: "me", displayName: "You")
        let stats = HomeStats.compute(me: me, members: [me], summaries: [], terms: [], now: now, calendar: calendar)
        XCTAssertEqual(stats.myWeeklyRank, 1)
        XCTAssertNil(stats.week.attendancePercent)
        XCTAssertNil(stats.bestCurrentStreak)
        XCTAssertTrue(stats.recent.isEmpty)
        XCTAssertTrue(stats.badges.isEmpty)
    }

    func testGapToPersonDirectlyAbove() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 2, day: 6, hour: 18))!   // Friday
        let day = calendar.date(from: DateComponents(year: 2026, month: 2, day: 4, hour: 10))!  // Wednesday
        func session(_ member: String, _ n: Int, attended: Bool) -> SessionSummary {
            let start = day.addingTimeInterval(Double(n) * 3600)
            return SessionSummary(id: "c\(n):\(member)", memberID: member, classID: "c", classLabel: "C",
                                  scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                                  minutesPresent: attended ? 50 : 0, status: attended ? .verified : .missed)
        }
        let members = [Member(id: "me", displayName: "You"), Member(id: "a", displayName: "Ana"), Member(id: "b", displayName: "Ben")]
        let summaries = [
            session("a", 0, attended: true), session("a", 1, attended: true),
            session("b", 0, attended: true), session("b", 1, attended: false),
            session("me", 0, attended: false), session("me", 1, attended: false),
        ]
        let stats = HomeStats.compute(me: members[0], members: members, summaries: summaries, terms: [],
                                      now: now, calendar: calendar)
        XCTAssertEqual(stats.myWeeklyRank, 3)
        XCTAssertEqual(stats.aboveName, "Ben", "directly above is Ben, not the leader")
        XCTAssertEqual(stats.gapToAbove?.percentPoints ?? -1, 50, accuracy: 0.001)
    }

    func testAcademicYear() {
        let oct = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let mar = calendar.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        let y1 = HomeStats.academicYear(containing: oct, calendar: calendar)
        let y2 = HomeStats.academicYear(containing: mar, calendar: calendar)
        XCTAssertEqual(y1, y2)
        XCTAssertEqual(y1.start, calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!)
    }
}
