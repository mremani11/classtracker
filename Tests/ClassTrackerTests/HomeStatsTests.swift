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
                                      season: seed.season, seasonIsSample: true, now: now, calendar: calendar)

        XCTAssertEqual(stats.me, me)
        XCTAssertEqual(stats.memberCount, seed.members.count)
        XCTAssertEqual(stats.weekly.count, seed.members.count)
        // All three periods render in fake data mode.
        XCTAssertEqual(stats.monthly.count, seed.members.count)
        XCTAssertNotNil(stats.myMonthlyRank)
        XCTAssertFalse(stats.monthTitleHolders.isEmpty)
        XCTAssertEqual(stats.season, seed.season)
        XCTAssertTrue(stats.seasonIsSample)
        XCTAssertEqual(stats.seasonal.count, seed.members.count)
        XCTAssertNotNil(stats.mySeasonRank)
        XCTAssertFalse(stats.seasonTitleHolders.isEmpty)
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
        XCTAssertTrue(stats.monthInterval.contains(now))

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
        XCTAssertNil(stats.season, "default: no season")
        XCTAssertFalse(stats.seasonIsSample)
        XCTAssertTrue(stats.seasonal.isEmpty)
        XCTAssertNil(stats.mySeasonRank)
        XCTAssertEqual(stats.monthly.count, 1)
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

    func testMonthAndSeasonStandings() {
        // A user season "Second semester", 6 Jan – 30 Apr 2026; now is Friday 6 Feb.
        let now = calendar.date(from: DateComponents(year: 2026, month: 2, day: 6, hour: 18))!
        func at(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 10))! }
        func session(_ member: String, _ start: Date, attended: Bool) -> SessionSummary {
            SessionSummary(id: "c:\(member):\(Int(start.timeIntervalSince1970))", memberID: member, classID: "c",
                           classLabel: "C", scheduledStart: start, scheduledEnd: start.addingTimeInterval(50 * 60),
                           minutesPresent: attended ? 50 : 0, status: attended ? .verified : .missed)
        }
        let members = [Member(id: "me", displayName: "You"), Member(id: "a", displayName: "Ana")]
        let summaries = [
            session("a", at(1, 2), attended: true),     // before the season, January
            session("a", at(1, 7), attended: false),    // season, January
            session("a", at(2, 3), attended: true),     // season, February
            session("me", at(1, 8), attended: true),    // season, January
            session("me", at(2, 4), attended: false),   // season, February
            session("me", at(2, 5), attended: true),    // season, February
        ]
        let season = SeasonStore.season(name: "Second semester", firstDay: at(1, 6), lastDay: at(4, 30), calendar: calendar)!
        let stats = HomeStats.compute(me: members[0], members: members, summaries: summaries, terms: [],
                                      season: season, now: now, calendar: calendar)

        // February: Ana 1/1 = 100 %, me 1/2 = 50 %.
        XCTAssertEqual(stats.monthInterval.start, calendar.date(from: DateComponents(year: 2026, month: 2, day: 1))!)
        XCTAssertEqual(stats.monthly.map(\.memberID), ["a", "me"])
        XCTAssertEqual(stats.myMonthlyRank, 2)
        XCTAssertEqual(stats.monthTitleHolders, ["Ana"])
        // Season: Ana 1/2 = 50 % (2 Jan is outside), me 2/3 = 67 %.
        XCTAssertEqual(stats.season?.name, "Second semester")
        XCTAssertFalse(stats.seasonIsSample)
        XCTAssertEqual(stats.seasonal.map(\.memberID), ["me", "a"])
        XCTAssertEqual(stats.mySeasonRank, 1)
        XCTAssertEqual(stats.seasonTitleHolders, ["You"])
    }

    func testSeasonFromEditorDays() {
        let first = calendar.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 15))!
        let last = calendar.date(from: DateComponents(year: 2026, month: 4, day: 30, hour: 9))!
        let season = SeasonStore.season(name: "  Second semester ", firstDay: first, lastDay: last, calendar: calendar)
        XCTAssertEqual(season?.name, "Second semester")
        XCTAssertEqual(season?.start, calendar.date(from: DateComponents(year: 2026, month: 1, day: 6))!)
        XCTAssertEqual(season?.end, calendar.date(from: DateComponents(year: 2026, month: 5, day: 1))!, "exclusive end")
        XCTAssertEqual(season.map { SeasonStore.lastDay(of: $0, calendar: calendar) },
                       calendar.date(from: DateComponents(year: 2026, month: 4, day: 30))!)
        // The last day must be after the first day.
        XCTAssertNil(SeasonStore.season(name: "x", firstDay: last, lastDay: first, calendar: calendar))
        XCTAssertNil(SeasonStore.season(name: "x", firstDay: first, lastDay: first, calendar: calendar))
    }

    func testSeasonStoreRoundTripAndDefault() {
        let suite = "test.season.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SeasonStore(defaults: defaults)
        XCTAssertNil(store.get(), "default: no season")

        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 6))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 5, day: 1))!
        let season = Season(id: "s", name: "Second semester", start: start, end: end)
        XCTAssertTrue(store.set(season))
        XCTAssertEqual(store.get(), season)
        XCTAssertFalse(store.set(Season(id: "bad", name: "Bad", start: end, end: start)), "invalid seasons are refused")
        XCTAssertEqual(store.get(), season)
        store.clear()
        XCTAssertNil(store.get())
    }
}
