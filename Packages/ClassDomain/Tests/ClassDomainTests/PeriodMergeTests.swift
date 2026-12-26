import XCTest
@testable import ClassDomain

/// The one rule of importing a class again (`PeriodMerge`).
final class PeriodMergeTests: XCTestCase {
    private typealias Period = ClassPeriod<Int>
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    /// 0…3: other weekdays for each. 9:00 and 10:00 on the same days are two of them.
    private let weekdays: [Set<Int>] = [[2], [2], [3, 5], [2, 4, 6]]

    /// From Friday 1 January 2027 on.
    private lazy var all: [CalendarDay] = {
        let first = CalendarDay(year: 2027, month: 1, day: 1).date(in: calendar)!
        return (0..<200).map { CalendarDay(calendar.date(byAdding: .day, value: $0, to: first)!, calendar: calendar) }
    }()
    private lazy var index: [CalendarDay: Int] = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1, $0) })

    /// Day 1 is Monday 4 January 2027.
    private func day(_ n: Int) -> CalendarDay { all[n + 2] }

    private func days(_ what: Int, _ from: CalendarDay, _ to: CalendarDay) -> [CalendarDay] {
        guard from <= to, let a = index[from], let b = index[to] else { return [] }
        return (a...b).filter { weekdays[what].contains(($0 + 5) % 7 + 1) }.map { all[$0] }
    }

    private func p(_ what: Int, _ from: Int, _ to: Int) -> Period { Period(from: day(from), to: day(to), what: what) }

    private func merged(_ saved: [Period], _ found: [(Period, Bool)], until: Int) -> [Period] {
        PeriodMerge.merge(saved: saved, found: found.map { .init($0.0, saysEnd: $0.1) }, lookedUntil: day(until), calendar: calendar, days: days)
    }

    func testAChangeThatIsPutOff() {
        // 9:00 for two weeks, then 10:00. Two weeks are looked at, and 9:00 says it goes on for three.
        XCTAssertEqual(merged([p(0, 1, 14), p(1, 15, 96)], [(p(0, 1, 21), true)], until: 14), [p(0, 1, 21), p(1, 22, 96)])
    }

    func testAChangeThatComesSoonerIsOnePeriod() {
        XCTAssertEqual(merged([p(0, 1, 28), p(1, 29, 96)], [(p(0, 1, 7), true), (p(1, 8, 96), false)], until: 14), [p(0, 1, 7), p(1, 8, 96)])
    }

    func testNothingAfterItInTheCalendar() {
        let saved = [p(0, 1, 28), p(1, 29, 96)]
        XCTAssertEqual(merged(saved, [(p(0, 1, 17), true)], until: 100), [p(0, 1, 17)])
        XCTAssertEqual(merged(saved, [(p(0, 1, 17), true)], until: 14), [p(0, 1, 17), p(1, 29, 96)], "not looked at that far")
        XCTAssertEqual(merged(saved, [(p(0, 1, 96), false)], until: 14), saved, "whether the change is off, nobody knows yet")
        XCTAssertEqual(merged(saved, [(p(0, 1, 96), false)], until: 35), [p(0, 1, 96)], "it is")
    }

    func testAChangeGoesOnAfterTheDaysThatWereLookedAt() {
        XCTAssertEqual(merged([p(0, 1, 96)], [(p(0, 1, 7), true), (p(1, 8, 96), false)], until: 14), [p(0, 1, 7), p(1, 8, 96)])
        XCTAssertEqual(merged([p(0, 1, 96)], [(p(1, 8, 96), false)], until: 14), [p(0, 1, 7), p(1, 8, 96)], "what comes before it is asked about")
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Any saved periods, anything found, any number of days looked at.
    func testTheRuleHoldsForAnything() {
        var random = Random(state: 7)
        for round in 0..<600 {
            func periods(_ count: Int, from start: Int, gaps: Bool) -> [Period] {
                var out: [Period] = [], next = start
                for _ in 0..<count {
                    let from = next + (gaps && Bool.random(using: &random) ? Int.random(in: 1...10, using: &random) : 0)
                    let to = from + Int.random(in: 3...30, using: &random)
                    out.append(p(Int.random(in: 0...3, using: &random), from, to))
                    next = to + 1
                }
                return out
            }
            let saved = periods(Int.random(in: 1...3, using: &random), from: 1, gaps: false)
            let looked = Int.random(in: 1...70, using: &random)
            var found = periods(Int.random(in: 1...3, using: &random), from: Int.random(in: 1...12, using: &random), gaps: true).map { ($0, true) }
            // Only what starts in the days that were looked at can be found.
            found = [found[0]] + found.dropFirst().filter { $0.0.from <= day(looked) }
            if Bool.random(using: &random) { found[found.count - 1] = (Period(from: found.last!.0.from, to: day(120), what: found.last!.0.what), false) }

            let after = merged(saved, found, until: looked), why = "round \(round): \(saved) + \(found), until \(looked) = \(after)"
            for (a, b) in zip(after, after.dropFirst()) {
                XCTAssertLessThan(a.to, b.from, "no day in two: \(why)")
                let isNext = a.what == b.what && days(a.what, a.to, b.from).allSatisfy { $0 == a.to || $0 == b.from }
                XCTAssertFalse(isNext, "the same twice: \(why)")
            }

            let window = max(day(looked), found.last!.0.from)
            let later = saved.filter { s in days(s.what, s.from, s.to).first.map { $0 > window } ?? false }
            func on(_ all: [Period], _ d: CalendarDay) -> Int? { all.first { $0.from <= d && d <= $0.to && days($0.what, d, d) == [d] }?.what }
            for n in 1...125 {
                let d = day(n), expected: Int?
                if d < found[0].0.from {
                    expected = on(saved, d)
                } else if let series = found.last(where: { $0.0.from <= d }), series.1 ? d <= series.0.to : (d <= window || !later.contains { $0.from <= d }) {
                    expected = on([series.0], d)   // the calendar, or what it said last
                } else {
                    expected = d <= window ? nil : on(later, d)
                }
                XCTAssertEqual(on(after, d), expected, "day \(n), \(why)")
            }
        }
    }
}
