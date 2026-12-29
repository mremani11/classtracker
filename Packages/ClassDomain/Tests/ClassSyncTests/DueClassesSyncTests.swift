import XCTest
import ClassDomain
import ClassSync

/// The number of classes per day in a Crew's snapshot: every phone works out the same result from the same data.
final class DueClassesSyncTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    private func went(_ who: String, _ day: Int) -> SessionSummary {
        SessionSummary(id: "\(who)-bio:202701\(day)", memberID: who, classID: "bio", classLabel: "Bio", scheduledStart: at(1, day, 10),
                       scheduledEnd: at(1, day, 11), minutesPresent: 60, status: .verified)
    }

    /// Jo went to Monday's and Tuesday's class. Sam's phone last ran on Sunday 10 January.
    private func crew(samRan: CalendarDay? = CalendarDay(year: 2027, month: 1, day: 10), samsClasses: [SessionSummary] = []) -> GroupSnapshot {
        let due = samRan.map { DueClasses(from: $0, zone: "America/New_York", days: [0, 1, 1]) }
        let long = Date(timeIntervalSince1970: 0)
        var snap = GroupSnapshot(
            group: FriendGroup(id: "g", name: "Flat 4", memberIDs: ["jo", "sam"], agreement: "buys coffee"),
            members: [Member(id: "jo", displayName: "Jo", joinedAt: long), Member(id: "sam", displayName: "Sam", joinedAt: long, due: due)],
            summaries: [went("jo", 11), went("jo", 12)] + samsClasses,
            signatures: ["jo", "sam"].map { AgreementSignature(memberID: $0, signedAt: long, effectiveFrom: long) })
        snap.normalise()
        return snap
    }

    private func recap(_ snap: GroupSnapshot, now: Date) -> Recap? { snap.recap(.week, containing: at(1, 13), at: now, calendar: calendar) }

    func testSkippingTheAppHidesNothing() {
        let snap = crew(samsClasses: [went("sam", 11)])
        XCTAssertEqual(recap(snap, now: at(1, 20))?.stake?.onTheHook, ["sam"])
        XCTAssertEqual(recap(crew(samRan: nil, samsClasses: [went("sam", 11)]), now: at(1, 20))?.stake?.onTheHook, [],
                       "an app from before this: as it was")
    }

    func testALateUploadSetsItRight() {
        let late = crew(samRan: CalendarDay(year: 2027, month: 1, day: 20), samsClasses: [went("sam", 11), went("sam", 12)])
        XCTAssertEqual(late.summaries.filter { $0.isUnreported && $0.scheduledStart < at(1, 18) }, [])
        XCTAssertEqual(recap(late, now: at(1, 20, 12))?.stake?.isPerfect, true)
    }

    func testWorkingItOutTwiceChangesNothing() {
        var snap = crew()
        let once = snap
        snap.normalise()
        XCTAssertEqual(snap, once)
        XCTAssertEqual(snap.summaries.filter(\.isUnreported).count, 2)
    }

    func testAPhoneThatHasntHeardChargesNobody() {
        var snap = crew(samsClasses: [went("sam", 11)])
        snap.heardUntil = at(1, 11, 20)   // offline since Monday evening: Tuesday's result may be on the server
        snap.normalise()
        XCTAssertEqual(snap.summaries.filter(\.isUnreported), [])
        XCTAssertEqual(recap(snap, now: at(1, 20))?.stake?.onTheHook, [])
        snap.heardUntil = at(1, 14)   // it was a miss by then
        snap.normalise()
        XCTAssertEqual(snap.summaries.filter(\.isUnreported).count, 1)
        var silent = crew(samRan: CalendarDay(year: 2026, month: 12, day: 1), samsClasses: [went("sam", 11)])
        silent.heardUntil = at(1, 2)
        XCTAssertEqual(recap(silent, now: at(1, 20))?.stake?.sittingOut, [], "Sam's app may have run since")
    }

    func testAfterThirtyFiveDaysSamSitsOut() {
        let snap = crew(samRan: CalendarDay(year: 2026, month: 12, day: 1), samsClasses: [went("sam", 11)])
        XCTAssertEqual(recap(snap, now: at(1, 20))?.stake?.sittingOut, ["sam"])
        XCTAssertEqual(recap(snap, now: at(1, 20))?.stake?.away, ["sam"])
        XCTAssertEqual(snap.away(at: at(1, 20)), ["sam"])
        var offline = snap
        offline.heardUntil = at(1, 19)
        XCTAssertEqual(offline.away(at: at(1, 20)), [])
    }
}
