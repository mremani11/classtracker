import XCTest
@testable import ClassDomain

final class StoriesTests: XCTestCase {
    private let monday = at(2026, 1, 12, 8)

    private func post(_ member: String, _ hours: Double, id: String? = nil, caption: String? = "hi") -> FeedItem {
        let photo = id ?? "\(member)-\(Int(hours))"
        return FeedItem(id: FeedItem.photoID(photo), memberID: member, createdAt: monday.adding(hours: hours),
                        kind: .photo(photoID: photo, sessionID: nil, caption: caption))
    }

    private func photos(_ items: [FeedItem]) -> [StoryPhoto] { Stories.photos([(crewID: "a", items: items)]) }
    private func key(_ member: String, _ hours: Double) -> String {
        StoryPhoto.id(memberID: member, takenAt: monday.adding(hours: hours))
    }

    func testOnlyPhotosNewestFirstAndOncePerPhoto() {
        let other = FeedItem(id: "cancellation:1", memberID: "sam", createdAt: monday, kind: .cancellation(cancellationID: "1"))
        let all = Stories.photos([(crewID: "a", items: [post("jo", 2, id: "in-a"), other]),
                                  (crewID: "b", items: [post("jo", 2, id: "in-b"), post("ria", 3)])])
        XCTAssertEqual(all.map(\.memberID), ["ria", "jo"])
        XCTAssertEqual(all.map(\.crewID), ["b", "a"], "the copy in the Crew I joined first")
        XCTAssertNil(StoryPhoto(crewID: "a", item: post("jo", 1, caption: "  "))?.caption)
    }

    func testPeopleUnseenFirstThenNewestAndMeLast() {
        let list = photos([post("jo", 1), post("jo", 5), post("sam", 6), post("ria", 4), post("me", 9)])
        let seen: Set<String> = [key("sam", 6), key("jo", 5)]
        let people = Stories.people(list, seen: seen, me: "me")
        XCTAssertEqual(people.map(\.memberID), ["ria", "jo", "sam", "me"], "Ria's unseen photo is newer than Jo's unseen one")
        XCTAssertEqual(people[1].photos.map(\.createdAt), [monday.adding(hours: 1), monday.adding(hours: 5)], "oldest first")
        XCTAssertFalse(people[3].hasUnseen, "my own photos are never new to me")
        XCTAssertEqual(Stories.unseen(list, seen: seen, me: "me").map(\.memberID), ["ria", "jo"])
    }

    func testRunGoesPersonByPersonFromTheFirstUnseen() {
        let list = photos([post("jo", 1), post("jo", 5), post("ria", 2), post("ria", 3)])
        var run = StoryRun(people: Stories.people(list, seen: [key("ria", 2)], me: nil))
        XCTAssertEqual(run.current?.photoID, "jo-1")
        run.back()
        XCTAssertEqual(run.current?.photoID, "jo-1", "nothing before the first")
        run.next()
        XCTAssertEqual(run.current?.photoID, "jo-5")
        run.next()
        XCTAssertEqual(run.current?.photoID, "ria-3", "Ria's first is already seen")
        run.back()
        XCTAssertEqual(run.current?.photoID, "ria-2")
        run.back()
        XCTAssertEqual(run.current?.photoID, "jo-5")
        run.next()
        run.next()
        XCTAssertTrue(run.isDone)
        XCTAssertNil(run.current)
        run.next()
        run.back()
        XCTAssertEqual(run.current?.photoID, "ria-3")
    }

    func testRunStartsWhereAsked() {
        let people = Stories.people(photos([post("jo", 1), post("jo", 5), post("ria", 6)]), seen: [], me: nil)
        XCTAssertEqual(StoryRun(people: people, start: .person("jo")).current?.photoID, "jo-1")
        XCTAssertEqual(StoryRun(people: people, start: .photo(key("jo", 5))).current?.photoID, "jo-5")
        XCTAssertEqual(StoryRun(people: people, start: .person("nobody")).current?.memberID, "ria")
        XCTAssertTrue(StoryRun(people: []).isDone)
        var empty = StoryRun(people: [])
        empty.next()
        empty.back()
        XCTAssertNil(empty.current)
    }

    // MARK: Deleted while watching

    /// The posts Crew "a" has after these were deleted.
    private func posts(_ items: [FeedItem], without gone: [String]) -> [String: Set<String>] {
        ["a": Set(items.map(\.id)).subtracting(gone.map(FeedItem.photoID))]
    }

    func testAPhotoDeletedOnScreenMakesWayForTheNext() {
        let items = [post("jo", 1), post("jo", 5), post("ria", 2), post("sam", 0)]
        let start = StoryRun(people: Stories.people(photos(items), seen: [], me: nil))
        XCTAssertEqual(start.people.map(\.memberID), ["jo", "ria", "sam"])

        var run = start
        run.keep(in: posts(items, without: []))
        XCTAssertEqual(run, start)
        run.keep(in: posts(items, without: ["jo-1"]))
        XCTAssertEqual(run.current?.photoID, "jo-5", "the next one of the same person")
        run.keep(in: posts(items, without: ["jo-1", "jo-5"]))
        XCTAssertEqual(run.current?.photoID, "ria-2", "none left: the next person")
        run.back()
        XCTAssertEqual(run.current?.photoID, "ria-2", "Jo isn't in it any more")
        run.next()
        run.keep(in: posts(items, without: ["jo-1", "jo-5", "sam-0"]))
        XCTAssertTrue(run.isDone, "the last one went")
        XCTAssertNil(run.current)
        run.back()
        XCTAssertEqual(run.current?.photoID, "ria-2")
        run.keep(in: ["a": []])
        XCTAssertTrue(run.isDone)
        XCTAssertTrue(run.people.isEmpty)
        run.back()
        XCTAssertNil(run.current)

        // Their last photo, with an earlier one left.
        run = start
        run.next()
        XCTAssertEqual(run.current?.photoID, "jo-5")
        run.keep(in: posts(items, without: ["jo-5"]))
        XCTAssertEqual(run.current?.photoID, "ria-2")
        run.back()
        XCTAssertEqual(run.current?.photoID, "jo-1")
    }

    func testAPhotoDeletedElsewhereDoesntMoveMe() {
        let items = [post("jo", 1), post("jo", 5), post("ria", 2), post("sam", 0)]
        var run = StoryRun(people: Stories.people(photos(items), seen: [], me: nil), start: .photo(key("ria", 2)))
        run.keep(in: posts(items, without: ["jo-1", "jo-5", "sam-0"]))
        XCTAssertEqual(run.current?.photoID, "ria-2")
        XCTAssertFalse(run.isDone)
        XCTAssertEqual(run.people.map(\.memberID), ["ria"])
        XCTAssertNotNil(run.photo(key("ria", 2)))
        XCTAssertNil(run.photo(key("jo", 1)))
        run.next()
        XCTAssertTrue(run.isDone)
        run.keep(in: posts(items, without: ["jo-1", "jo-5", "sam-0"]))
        XCTAssertTrue(run.isDone, "being at the end stays")
    }

    func testAPhotoGoneFromOneCrewIsShownFromAnother() throws {
        let inA = post("jo", 2, id: "in-a"), inB = post("jo", 2, id: "in-b")
        let photo = try XCTUnwrap(Stories.photos([(crewID: "a", items: [inA]), (crewID: "b", items: [inB])]).first)
        XCTAssertEqual(photo.kept(in: [:]), photo, "no Crew has loaded: nothing is known to be gone")
        XCTAssertEqual(photo.kept(in: ["a": [inA.id], "b": [inB.id]]), photo)
        let left = try XCTUnwrap(photo.kept(in: ["a": [], "b": [inB.id]]))
        XCTAssertEqual(left.crewID, "b")
        XCTAssertEqual(left.photoID, "in-b")
        XCTAssertEqual(left.copies.map(\.crewID), ["b"])
        XCTAssertEqual(left.id, photo.id, "still the same story")
        XCTAssertEqual(photo.kept(in: ["b": []])?.copies.map(\.crewID), ["a"], "Crew a hasn't loaded")
        XCTAssertNil(photo.kept(in: ["a": [], "b": []]))
    }

    func testMostReactedOfTheDayElseTheWeek() {
        let list = photos([post("jo", 1), post("ria", 2), post("sam", 26)])
        let counts = [key("jo", 1): 5]
        let mondayEvening = Stories.mostReacted(Array(list.dropFirst()), reactions: counts, at: monday.adding(hours: 9),
                                                calendar: newYork)
        XCTAssertEqual(mondayEvening?.photo.memberID, "jo")
        XCTAssertEqual(mondayEvening?.isToday, true)
        XCTAssertEqual(Stories.mostReacted(list, reactions: counts, at: monday.adding(hours: 30), calendar: newYork)?.photo.memberID,
                       "sam", "only one today, whatever Monday's got")
        let wednesday = Stories.mostReacted(list, reactions: counts, at: monday.adding(hours: 50), calendar: newYork)
        XCTAssertEqual(wednesday?.photo.memberID, "jo")
        XCTAssertEqual(wednesday?.isToday, false)
        XCTAssertNil(Stories.mostReacted([], reactions: [:], at: monday, calendar: newYork))
    }

    private func crew(_ id: String, _ items: [FeedItem]?) -> Stories.CrewPhotos {
        Stories.CrewPhotos(crewID: id, photos: items.map { Stories.photos([(crewID: id, items: $0)]) })
    }

    /// The two-phone test, phase 7: Home remembers Roomies, and my photo is only in Lab Rats.
    func testMyPhotoInAnotherCrewIsOffered() {
        let crews = [crew("lab", [post("me", 1)]), crew("roomies", [])]
        let next = Stories.nextCrew(after: "roomies", crews: crews, seen: [], me: "me")
        XCTAssertEqual(next?.crewID, "lab")
        XCTAssertEqual(next?.reason, .mine(1))
        XCTAssertFalse(Stories.nobodyPosted(crews), "never \"no photos this week\" while a Crew has one")

        let busy = [crew("lab", [post("me", 1)]), crew("roomies", [post("jo", 2)])]
        XCTAssertEqual(Stories.nextCrew(after: "roomies", crews: busy, seen: [key("jo", 2)], me: "me")?.reason, .mine(1),
                       "also when the Crew I'm in has photos")
        let both = [crew("lab", [post("me", 1, id: "in-lab")]), crew("roomies", [post("me", 1, id: "in-roomies")])]
        XCTAssertNil(Stories.nextCrew(after: "roomies", crews: both, seen: [], me: "me"), "the same photo is here already")
        XCTAssertNil(Stories.nextCrew(after: nil, crews: crews, seen: [], me: "me"), "all Crews were shown")
    }

    func testSomethingNewIsOfferedFirst() {
        let crews = [crew("a", [post("me", 1)]), crew("b", [post("jo", 2), post("jo", 3)]), crew("c", [])]
        let next = Stories.nextCrew(after: "c", crews: crews, seen: [], me: "me")
        XCTAssertEqual(next?.crewID, "b")
        XCTAssertEqual(next?.reason, .new(2))
        XCTAssertEqual(next?.photo.photoID, "jo-3")
        XCTAssertEqual(Stories.nextCrew(after: "c", watched: [key("jo", 2), key("jo", 3)], crews: crews, seen: [], me: "me")?.reason, .new(2),
                       "new ones came in since")
    }

    func testAnEmptyCrewOffersOneWithPhotosAndNeverInCircles() {
        let seen: Set<String> = [key("jo", 2)]
        let crews = [crew("a", [post("jo", 2)]), crew("b", [])]
        XCTAssertEqual(Stories.nextCrew(after: "b", crews: crews, seen: seen, me: "me")?.reason, .photos(1))
        XCTAssertNil(Stories.nextCrew(after: "a", crews: crews, seen: seen, me: "me"), "seen, and nothing of mine")

        let mine = [crew("a", [post("me", 1)]), crew("b", [post("me", 2)])]
        XCTAssertEqual(Stories.nextCrew(after: "b", crews: mine, seen: [], me: "me")?.crewID, "a")
        XCTAssertNil(Stories.nextCrew(after: "a", watched: [key("me", 2)], crews: mine, seen: [], me: "me"))
    }

    func testMyPhotoOpensAtMyPhotoAndTheOthersAsAlways() throws {
        let lab = [post("jo", 1), post("me", 2), post("me", 3)]
        let seen: Set<String> = [key("jo", 1)]
        let next = try XCTUnwrap(Stories.nextCrew(after: "b", crews: [crew("a", lab), crew("b", [])], seen: seen, me: "me"))
        XCTAssertEqual(next.reason, .mine(2))
        let people = Stories.people(photos(lab), seen: seen, me: "me")
        XCTAssertEqual(StoryRun(people: people, start: next.start).current?.id, next.photo.id, "the one on the card, not Jo's")
        XCTAssertEqual(next.photo.photoID, "me-3")

        let new = Stories.nextCrew(after: "b", crews: [crew("a", lab), crew("b", [])], seen: [], me: "me")
        XCTAssertEqual(new?.reason, .new(1))
        XCTAssertNil(new?.start)
        let friends = Stories.nextCrew(after: "b", crews: [crew("a", [post("jo", 1)]), crew("b", [])], seen: seen, me: "me")
        XCTAssertEqual(friends?.reason, .photos(1))
        XCTAssertNil(friends?.start)
    }

    /// Opened from the Board or Me, Stories are of all my Crews; then on to one with something new.
    func testWhatIWatchedAmongAllCrewsIsntOfferedAgain() {
        let all = StoryRun(people: Stories.people(photos([post("me", 1), post("jo", 2)]), seen: [], me: "me"))
        XCTAssertEqual(all.photoIDs, [key("me", 1), key("jo", 2)])
        let seen: Set<String> = [key("jo", 2), key("ria", 3)]
        var crews = [crew("a", [post("me", 1)]), crew("b", [post("jo", 2), post("ria", 3)])]
        XCTAssertNil(Stories.nextCrew(after: "b", watched: all.photoIDs, crews: crews, seen: seen, me: "me"))
        crews.append(crew("c", [post("me", 4)]))
        XCTAssertEqual(Stories.nextCrew(after: "b", watched: all.photoIDs, crews: crews, seen: seen, me: "me")?.crewID, "c",
                       "one that hadn't loaded then wasn't watched")
    }

    func testEmptyStoriesPickUpWhatComesInAndOthersStayAsTheyAre() {
        func run(_ items: [FeedItem]) -> StoryRun { StoryRun(people: Stories.people(photos(items), seen: [], me: "me")) }
        func posts(_ items: [FeedItem]) -> [String: Set<String>] { ["a": Set(items.map(\.id))] }
        let jo = post("jo", 1), ria = post("ria", 2)

        var empty = run([])
        empty.follow(posts([])) { run([]) }
        XCTAssertTrue(empty.isDone)
        empty.follow(posts([jo])) { run([jo]) }
        XCTAssertEqual(empty.current?.photoID, "jo-1")

        var watching = empty
        watching.follow(posts([jo, ria])) { run([jo, ria]) }
        XCTAssertEqual(watching, empty, "a new photo moves nothing")
        watching.next()
        let atTheEnd = watching
        watching.follow(posts([jo, ria])) { run([jo, ria]) }
        XCTAssertEqual(watching, atTheEnd, "nor at the end")
    }

    func testACrewThatHasntLoadedIsntEmpty() {
        XCTAssertTrue(Stories.nobodyPosted([crew("a", []), crew("b", [])]))
        XCTAssertFalse(Stories.nobodyPosted([crew("a", []), crew("b", nil)]))
        XCTAssertNil(Stories.nextCrew(after: "a", crews: [crew("a", nil), crew("b", [post("me", 1)])], seen: [], me: "me"),
                     "it may have the photo itself")
    }

    func testWindowKeepsTheCurrentPersonInside() {
        XCTAssertEqual(Stories.window(count: 4, around: 3, limit: 6), 0..<4)
        XCTAssertEqual(Stories.window(count: 20, around: 0, limit: 6), 0..<6)
        XCTAssertEqual(Stories.window(count: 20, around: 9, limit: 6), 8..<14)
        XCTAssertEqual(Stories.window(count: 20, around: 19, limit: 6), 14..<20)
        for i in 0..<20 { XCTAssertTrue(Stories.window(count: 20, around: i, limit: 6).contains(i)) }
    }

    func testOnlyWhatILookedAtIsSeen() {
        XCTAssertFalse(StoryLook.onScreen(0.3).counts, "swiped past, on the way to the Board")
        XCTAssertFalse(StoryLook.onScreen(StoryLook.enough - 0.01).counts)
        XCTAssertTrue(StoryLook.onScreen(StoryLook.enough).counts)
        XCTAssertTrue(StoryLook.acted.counts, "a quick tap on to the next one is a choice, not a swipe past")
    }
}
