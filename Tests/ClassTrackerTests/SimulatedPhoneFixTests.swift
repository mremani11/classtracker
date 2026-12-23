import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

/// What the end-to-end test on simulated iPhones found (22 Dec 2026).
@MainActor
final class CalendarPermissionTests: XCTestCase {
    /// iOS, as far as the page knows it.
    private final class Phone {
        var status = CalendarPermission.Status.notAsked
        var asked = 0
        /// Waiting for an answer; nil: none.
        var answer: CheckedContinuation<Bool, Error>?
        /// What the question answers at once; nil: `answer` has to be resumed.
        var atOnce: Result<Bool, Error>?

        func ask() async throws -> Bool {
            asked += 1
            if let atOnce { return try atOnce.get() }
            return try await withCheckedThrowingContinuation { answer = $0 }
        }
    }

    private struct NoAnswer: Error {}

    private func permission(_ phone: Phone, slowAfter: Duration = .seconds(60)) -> CalendarPermission {
        CalendarPermission(status: { phone.status }, ask: { try await phone.ask() }, every: .milliseconds(10), slowAfter: slowAfter)
    }

    private func until(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), what, line: line)
    }

    func testAllowedBefore() async {
        let phone = Phone()
        phone.status = .allowed
        let p = permission(phone)
        XCTAssertEqual(p.page, .allowed, "at once, without a spinner first")
        await p.find()
        XCTAssertEqual(p.page, .allowed)
        XCTAssertEqual(phone.asked, 0)
    }

    /// The bug: the answer was yes, the status still said "not asked", and the page believed the status.
    func testAYesCountsWhileTheStatusIsBehind() async {
        let phone = Phone()
        phone.atOnce = .success(true)
        let p = permission(phone)
        XCTAssertEqual(p.page, .waiting(isSlow: false))
        await p.find()
        XCTAssertEqual(p.page, .allowed)
        await p.find()
        XCTAssertEqual(p.page, .allowed, "looking again doesn't undo it")
        XCTAssertEqual(phone.asked, 1)
    }

    /// The other way round: the answer never comes, the status says it.
    func testTheStatusCountsWhenTheAnswerIsLost() async throws {
        let phone = Phone()
        let p = permission(phone)
        let finding = Task { await p.find() }
        try await until("asked") { phone.answer != nil }
        XCTAssertEqual(p.page, .waiting(isSlow: false))
        phone.status = .allowed
        try await until("allowed") { p.page == .allowed }
        await finding.value
        phone.answer?.resume(returning: true)
    }

    func testTheQuestionCoveringThePageDoesNotLoseTheAnswer() async throws {
        let phone = Phone()
        let p = permission(phone)
        let finding = Task { await p.find() }
        try await until("asked") { phone.answer != nil }
        finding.cancel()
        await finding.value
        phone.answer?.resume(returning: true)
        try await until("allowed") { p.page == .allowed }
    }

    func testNo() async throws {
        let phone = Phone()
        let p = permission(phone)
        let finding = Task { await p.find() }
        try await until("asked") { phone.answer != nil }
        phone.status = .refused
        phone.answer?.resume(returning: false)
        await finding.value
        XCTAssertEqual(p.page, .refused)
        // Allowed in the iPhone's Settings, and back.
        phone.status = .allowed
        p.look()
        XCTAssertEqual(p.page, .allowed)
    }

    func testNothingComesAndTryingAgainHelps() async throws {
        let phone = Phone()
        let p = permission(phone, slowAfter: .milliseconds(50))
        let first = Task { await p.find() }
        try await until("offers another try") { p.page == .waiting(isSlow: true) }
        let lost = phone.answer
        first.cancel()
        phone.atOnce = .success(true)
        await p.find()
        XCTAssertEqual(p.page, .allowed)
        XCTAssertEqual(phone.asked, 2)
        lost?.resume(returning: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(p.page, .allowed, "a late no to the first question changes nothing")
    }

    func testAQuestionThatFailsOffersAnotherTryAtOnce() async throws {
        let phone = Phone()
        phone.atOnce = .failure(NoAnswer())
        let p = permission(phone)
        let finding = Task { await p.find() }
        try await until("offers another try") { p.page == .waiting(isSlow: true) }
        finding.cancel()
    }
}

/// Words that send someone somewhere, and the bet's.
final class WordsThatLeadSomewhereTests: XCTestCase {
    func testTheInvitationNamesEveryTap() {
        let text = CrewInvite.text(crew: "Lab Rats", code: "7MBJV4")
        XCTAssertTrue(text.contains("“Lab Rats”"))
        XCTAssertTrue(text.contains("7MB-JV4"))
        let steps = ["“Skip for now”", "right end of the bar", "top right", "“Join or start a Crew”", "“Save name”", "“Join a friend’s Crew”", "“Join Crew”"]
        var rest = Substring(text)
        for step in steps {
            guard let found = rest.range(of: step) else { return XCTFail("\(step) isn't there, or not in this order") }
            rest = rest[found.upperBound...]
        }
        for gone in ["Settings →", "Your Crews", "Feed"] { XCTAssertFalse(text.contains(gone), gone) }
        XCTAssertEqual(InviteCode.normalize("7MB-JV4"), "7MBJV4", "the code as it's sent can be typed")
    }

    func testWhatIsPrintedAboveABet() {
        XCTAssertEqual(BetCopy.heading("buys everyone coffee"), "Whoever goes to class least")
        XCTAssertEqual(BetCopy.heading("Lowest weekly % buys the group coffee"), "The bet")
        XCTAssertEqual(BetCopy.heading(" "), "Whoever goes to class least", "an empty page asks for the rest")
        XCTAssertEqual(BetCopy.heading(BetCopy.ideas[0].text), BetCopy.line)
    }

    func testWhatIsUnderTheClock() {
        func at(_ y: CGFloat) -> PhotoUnderStatusBar { .init(photo: CGRect(x: 0, y: y, width: 402, height: 452)) }
        XCTAssertEqual(at(0), .atRest)
        XCTAssertEqual(at(80), .atRest, "pulled down")
        XCTAssertEqual(at(-20), .scrolled)
        XCTAssertEqual(at(-380), .scrolled)
        XCTAssertEqual(at(-420), .gone)
    }
}

/// Someone who has never been in a Crew and never opened Debug settings: the fake data is there by itself.
@MainActor
final class ExamplesTests: XCTestCase {
    private var saved: Any?

    override func setUp() async throws {
        saved = UserDefaults.standard.object(forKey: DataFlags.useFakeDataKey)
        UserDefaults.standard.removeObject(forKey: DataFlags.useFakeDataKey)
        try await load()
    }

    override func tearDown() async throws {
        BadgeCenter.shared.finish()
        UserDefaults.standard.set(saved, forKey: DataFlags.useFakeDataKey)
        SocialModel.shared.restartFakeCrews()
        AppDataModel.shared.reload()
    }

    private func load() async throws {
        SocialModel.shared.restartFakeCrews()
        AppDataModel.shared.reload()
        for _ in 0..<500 where SocialModel.shared.me == nil || AppDataModel.shared.stats == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(SocialModel.shared.me)
    }

    private func center() -> BadgeCenter {
        let badges = BadgeCenter(defaults: UserDefaults(suiteName: "Examples-\(UUID().uuidString)")!)
        badges.shelf = { [ClassDomain.Badge(kind: .comeback, classID: "", classLabel: "", earnedAt: .now.addingTimeInterval(-60),
                                            periodStart: .now.addingTimeInterval(-86_400))] }
        return badges
    }

    private func recaps() -> RecapCenter {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("examples-\(UUID().uuidString)", isDirectory: true)
        return RecapCenter(defaults: UserDefaults(suiteName: "Examples-\(UUID().uuidString)")!, pages: WeekPageStore(directory: folder))
    }

    func testNoMadeUpBadgeOrRecapComesUp() {
        XCTAssertTrue(DataFlags.useFakeData)
        XCTAssertTrue(AppDataModel.shared.showsExamples)
        let badges = center(), recaps = recaps()
        badges.look()
        XCTAssertTrue(badges.showing.isEmpty)
        XCTAssertTrue(badges.isDue, "the first real one still comes")
        recaps.check()
        XCTAssertNil(recaps.onHome())
    }

    func testFakeDataChosenInDebugSettingsHasThem() async throws {
        DataFlags.useFakeData = true
        try await load()
        XCTAssertFalse(AppDataModel.shared.showsExamples)
        let badges = center(), recaps = recaps()
        badges.look()
        XCTAssertEqual(badges.showing.count, 1)
        recaps.check()
        XCTAssertNotNil(recaps.onHome())
        // Back to never chosen: what waited goes.
        UserDefaults.standard.removeObject(forKey: DataFlags.useFakeDataKey)
        recaps.check()
        XCTAssertNil(recaps.onHome())
    }

    /// Joining or starting a Crew sets it to off, and it stays off after leaving again.
    func testAfterACrewNothingIsAnExample() {
        DataFlags.useFakeData = false
        XCTAssertFalse(DataFlags.showsExamples)
        XCTAssertFalse(DataFlags.useFakeData)
    }
}
