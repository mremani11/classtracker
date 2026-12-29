import XCTest
import CoreLocation
import ClassDomain
@testable import ClassTracker

/// What the Location screen promises: no place in the log, and nothing read or watched that no class needs.
final class LocationTruthTests: XCTestCase {
    private let calendar = Calendar.current

    private func line(_ entry: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) + Data([0x0A])
    }

    private func events(_ log: Data) -> [String] {
        log.split(separator: 0x0A).compactMap { ((try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any])?["event"] as? String }
    }

    // MARK: The log

    /// Lines as earlier versions wrote them.
    private var oldLog: Data {
        let lines: [[String: Any]] = [
         ["event": "launch", "t": "2026-12-01T08:00:00Z", "auth": 3, "reason": "location"],
         ["event": "health", "regions": 2, "lastHeartbeat": 1_768_298_400],
         ["event": "camera.open", "occurrence": "bio:20261201", "gate": "open", "location": "confirmed"],
         ["event": "camera.saved", "occurrence": "bio:20261201", "location": "arrivalNotLogged"],
         ["event": "reading", "lat": 42.36012, "lon": -71.09415, "acc": 12],
         ["event": "visit", "lat": 42.36012, "lon": -71.09415, "arr": 0, "dep": 0],
         ["event": "region.enter", "id": "homeRing:1234"],
         ["event": "region.exit_result", "result": "used", "classes": 1],
         ["event": "regions", "count": 1, "ids": ["building:sci"]],
         ["event": "continuous.start", "reason": "approach:enter:building:sci"],
         ["event": "presence", "class": "BIO 201", "dist": 40, "inside": true],
         ["event": "arrival", "class": "BIO 201", "dist": 40],
         ["event": "clmonitor.add", "id": "ab:sci", "radius": 150],
         ["event": "push_reading", "class": "BIO 201", "acc": 10],
         ["event": "location.fail", "code": 0],
         ["event": "will_terminate", "tracking": true],
         ["event": "somethingElse", "latitude": 42.36012],
         ["event": "photo.saved", "class": "BIO 201"]]
        return lines.reduce(Data()) { $0 + line($1) }
    }

    func testNothingFromLocationStaysInAnOldLog() throws {
        let log = oldLog + Data("{\"event\":\"reading\",\"lat\":42.36".utf8)   // cut off halfway
        let kept = LogPrivacy.withoutLocation(log)
        XCTAssertEqual(events(kept), ["launch", "camera.open", "camera.saved", "will_terminate", "photo.saved"])
        let text = String(decoding: kept, as: UTF8.self)
        for secret in ["42.36", "-71.09", "sci", "homeRing", "location", "confirmed", "arrivalNotLogged", "lastHeartbeat", "tracking"] { XCTAssertFalse(text.contains(secret), secret) }
        XCTAssertEqual(LogPrivacy.withoutLocation(kept), kept, "nothing left to remove")
        XCTAssertEqual(LogPrivacy.withoutLocation(Data()), Data())
    }

    func testTheFileItselfIsCleaned() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(TrackingLog.removeLocation(at: url), "no log, nothing to clean")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try oldLog.write(to: url)
        XCTAssertTrue(TrackingLog.removeLocation(at: url))
        XCTAssertEqual(events(try Data(contentsOf: url)), ["launch", "camera.open", "camera.saved", "will_terminate", "photo.saved"])
    }

    /// A folder can't be read as a log: like one that is still locked. It must be tried again.
    func testALogThatCannotBeReadIsNotCalledClean() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(TrackingLog.removeLocation(at: url))
    }

    func testCoordinatesAreNeverWritten() {
        let fields: [String: Any] = ["lat": 1.0, "lon": 2.0, "latitude": 1.0, "longitude": 2.0, "dist": 3, "acc": 4, "radius": 5, "class": "BIO 201"]
        XCTAssertEqual(LogPrivacy.cleaned(fields).keys.sorted(), ["class"])
        TrackingLog.write("test.coordinates", ["lat": 12.3456, "ok": true])
        let written = TrackingLog.readAll().split(separator: "\n").last { $0.contains("test.coordinates") }
        XCTAssertEqual(written?.contains("12.3456"), false)
    }

    // MARK: What is read and watched

    private func meeting(_ id: String, place: String, until end: Date) -> ClassMeeting {
        ClassMeeting(id: id, className: id, placeID: place, weekday: 2, startMinute: 600, endMinute: 650, termStart: .distantPast, termEnd: end)
    }

    private func place(_ id: String, _ kind: WatchedPlace.Kind = .building) -> WatchedPlace {
        WatchedPlace(id: id, name: id, kind: kind, latitude: 42, longitude: -71, radius: 150)
    }

    func testAMovedPlaceIsWatchedWhereItIsNow() {
        let old = place("sci")
        let region = CLCircularRegion(center: old.center, radius: old.radius, identifier: old.regionIdentifier)
        func isFor(_ p: WatchedPlace, largest: Double = 1000) -> Bool { TrackingEngine.region(region, isFor: p, largest: largest) }
        XCTAssertTrue(isFor(old))
        var moved = old
        moved.latitude += 0.001
        XCTAssertFalse(isFor(moved))
        var resized = old
        resized.radius = 300
        XCTAssertFalse(isFor(resized))
        XCTAssertFalse(isFor(place("other")))
        let capped = CLCircularRegion(center: old.center, radius: 200, identifier: old.regionIdentifier)
        XCTAssertTrue(TrackingEngine.region(capped, isFor: resized, largest: 200), "as large as iOS allows")
    }

    func testOnlyPlacesOfClassesStillToComeAreWatched() throws {
        let now = Date(), today = calendar.startOfDay(for: now)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        var schedule = Schedule(places: [place("home", .homeRing), place("old"), place("now")],
                                meetings: [meeting("a", place: "old", until: yesterday), meeting("b", place: "now", until: today)])
        XCTAssertEqual(schedule.placesToWatch(now: now).map(\.id), ["home", "now"], "the last day still counts")
        schedule.meetings.removeLast()
        XCTAssertEqual(schedule.placesToWatch(now: now).map(\.id), [], "the term is over: not even home")
        schedule.meetings = [meeting("c", place: ClassMeeting.noPlaceID, until: .distantFuture)]
        XCTAssertEqual(schedule.placesToWatch(now: now).map(\.id), [], "no class has a place")
    }

    func testAReadingCountsOnlyInTheClassesOwnWindow() {
        let start = Date(timeIntervalSince1970: 1_768_298_400)
        let occ = ClassOccurrence(meeting: meeting("bio", place: "sci", until: .distantFuture), start: start, end: start.addingTimeInterval(3000))
        XCTAssertEqual(occ.checkStart, start.addingTimeInterval(-45 * 60))
        XCTAssertFalse(TrackingEngine.isUsable(start.addingTimeInterval(-11 * 60), for: occ))
        XCTAssertTrue(TrackingEngine.isUsable(start.addingTimeInterval(-10 * 60), for: occ))
        XCTAssertTrue(TrackingEngine.isUsable(occ.end.addingTimeInterval(5 * 60), for: occ))
        XCTAssertFalse(TrackingEngine.isUsable(occ.end.addingTimeInterval(6 * 60), for: occ))
    }

    func testTheScreenShowsOnlyClassesThatAreChecked() throws {
        let now = Date(), today = calendar.startOfDay(for: now)
        var schedule = Schedule(places: [place("sci")], meetings: [meeting("bio", place: "sci", until: .distantFuture),
                                                                   meeting("econ", place: ClassMeeting.noPlaceID, until: .distantFuture)])
        for i in schedule.meetings.indices { schedule.meetings[i].weekday = calendar.component(.weekday, from: today) }
        XCTAssertEqual(LocationTimeline.sampleDay(schedule, now: now, calendar: calendar).map(\.meeting.id), ["bio"])
        XCTAssertTrue(LocationTimeline.explanation.contains("from 45 minutes before class until 5 minutes after"))
    }
}
