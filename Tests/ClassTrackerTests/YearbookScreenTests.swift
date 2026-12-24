import XCTest
import SwiftUI
import UIKit
import ClassDomain
import ClassSync
@testable import ClassTracker

final class YearbookCopyTests: XCTestCase {
    private func mine(_ went: Int, _ missed: Int, weeks: Int = 0, with names: [String] = []) -> Yearbook.Mine {
        let classes = (0..<(went + missed)).map {
            Yearbook.Square(id: "\($0)", classID: "bio", label: "BIO 201", start: Date(timeIntervalSince1970: Double($0)), went: $0 < went)
        }
        return Yearbook.Mine(memberID: "me", weeksInARow: weeks, sameTime: names, countsFrom: nil, classes: classes)
    }

    func testMyFacts() {
        XCTAssertEqual(YearbookCopy.facts(mine(118, 10, weeks: 6, with: ["Jo"])).map { "\($0.value) \($0.label)" },
                       ["118 classes you showed up to", "10 you missed", "6 weeks in a row without missing one",
                        "Jo sat in class the same time as you most"])
        XCTAssertEqual(YearbookCopy.facts(mine(1, 0, weeks: 1)).map(\.label), ["class you showed up to", "you missed"])
        XCTAssertEqual(YearbookCopy.facts(mine(0, 3)).map(\.label), ["you missed"])
    }

    func testTheLineUnderAName() {
        func person(_ attended: Int, _ award: YearbookAward? = nil) -> Yearbook.Person {
            .init(memberID: "jo", name: "Jo", attended: attended, counted: 20, award: award)
        }
        XCTAssertEqual(YearbookCopy.line(person(12, YearbookAward(kind: .mostLikelyToBeEarly, count: 12))), "Most likely to be early")
        XCTAssertEqual(YearbookCopy.line(person(12)), "Made it to 12 classes")
        XCTAssertEqual(YearbookCopy.line(person(1)), "Made it to 1 class")
        XCTAssertEqual(YearbookCopy.line(person(0)), "Part of the crew")
    }

    func testATitleFits() {
        XCTAssertEqual(SlabFit("Lab Rats", size: 74, width: 318, maxLines: 3), SlabFit("Lab  Rats ", size: 74, width: 318, maxLines: 3))
        let drawn = SlabFit("Lab Rats", size: 74, width: 318, maxLines: 3)
        XCTAssertEqual(drawn.lines, ["Lab", "Rats"])
        XCTAssertEqual(drawn.size, 74)
        for name in ["Procrastinators", "The Very Early Morning Organic Chemistry", String(repeating: "W", count: 40)] {
            let fit = SlabFit(name, size: 74, width: 318, maxLines: 3)
            XCTAssertLessThanOrEqual(fit.lines.count, 3, name)
            for line in fit.lines { XCTAssertLessThanOrEqual(SlabFit.width(line, size: fit.size), 318, name) }
            XCTAssertEqual(fit.lines.joined(separator: " "), name)
        }
    }
}

/// The yearbook with fake data, as on the phone, and every page drawn once.
@MainActor
final class YearbookScreenTests: XCTestCase {
    private var saved: (fake: Any?, count: Any?, over: Any?) = (nil, nil, nil)

    override func setUp() async throws {
        let d = UserDefaults.standard
        saved = (d.object(forKey: DataFlags.useFakeDataKey), d.object(forKey: DataFlags.fakeCrewCountKey), d.object(forKey: FakePreview.semesterOverKey))
        DataFlags.useFakeData = true
        DataFlags.fakeCrewCount = 2
        d.set(true, forKey: FakePreview.semesterOverKey)
        AppDataModel.shared.reload()
        for _ in 0..<400 where SocialModel.shared.me == nil || AppDataModel.shared.stats == nil { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(saved.fake, forKey: DataFlags.useFakeDataKey)
        UserDefaults.standard.set(saved.count, forKey: DataFlags.fakeCrewCountKey)
        UserDefaults.standard.set(saved.over, forKey: FakePreview.semesterOverKey)
        SocialModel.shared.refresh()
    }

    func testEveryFakeCrewHasOneOnceTheSemesterIsOver() throws {
        let center = YearbookCenter()
        let entries = center.entries()
        XCTAssertEqual(entries.map(\.crewID), SocialModel.shared.crewChoices.map(\.groupID))
        XCTAssertTrue(entries.allSatisfy { $0.book != nil })
        // Last week's page leads to it.
        let lastWeek = Recaps.lastFinishedWeek(before: .now, calendar: .current)
        XCTAssertEqual(center.entry(crewID: entries[0].crewID, week: lastWeek)?.id, entries[0].id)
        UserDefaults.standard.set(false, forKey: FakePreview.semesterOverKey)
        XCTAssertEqual(center.entries(), [])
    }

    func testThePages() async throws {
        let entry = try XCTUnwrap(YearbookCenter.shared.entries().last)
        let book = try XCTUnwrap(entry.book)
        let pages: [(String, YearbookView.Page)] = [("cover", .cover), ("awards", .awards), ("you", .mine), ("every-class", .classes)]
        for (name, page) in pages {
            try await show("yearbook-\(name)", YearbookView(book: book, startAt: page) {})
            try await show("yearbook-\(name)-large", YearbookView(book: book, startAt: page) {}.dynamicTypeSize(.accessibility3))
        }
        // A big Crew with long names, and a small one with hardly anything in it.
        var big = book
        big.crewName = "The Very Early Morning Organic Chemistry"
        big.people = (0..<30).map { .init(memberID: "m\($0)", name: "Maximiliana-Josephine \($0)", attended: 30 - $0, counted: 30) }
        big.mine?.sameTime = ["Maximiliana-Josephine Alexandra"]
        big.mine?.memberID = "m0"
        big.mine?.countsFrom = .now
        for (name, page) in pages { try await show("yearbook-big-\(name)", YearbookView(book: big, startAt: page) {}) }
        var small = book
        small.crewName = "Us"
        small.people = Array(book.people.prefix(1))
        small.mine = nil
        try await show("yearbook-small-cover", YearbookView(book: small) {})
        try await show("yearbook-small-awards", YearbookView(book: small, startAt: .awards) {})
        try await show("me-with-yearbooks", MeTab())
    }

    private func show(_ name: String, _ view: some View) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view.tendanceTheme())
        window.windowLevel = .alert
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1.2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(image.size.width, 0)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
