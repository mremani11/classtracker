import XCTest
@testable import ClassDomain

/// What real life does to the four tabs and tidy fake data hid (fix round 1 of stage 4).
final class Stage4FixTests: XCTestCase {
    private let now = at(2026, 1, 15, 12)   // a Thursday
    private var week: DateInterval { Scoring.weekInterval(containing: now, calendar: newYork) }

    private func post(_ member: String, _ date: Date, id: String, session: String? = "bio:1") -> FeedItem {
        FeedItem(id: FeedItem.photoID(id), memberID: member, createdAt: date, kind: .photo(photoID: id, sessionID: session, caption: "hi"))
    }

    private func line(_ id: String, _ attended: Int, _ counted: Int) -> ScoreLine {
        ScoreLine(memberID: id, attendedCount: attended, countedCount: counted)
    }

    private func planned(_ id: String, _ start: Date, notOn: Bool = false) -> PlannedClass {
        PlannedClass(id: id, classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                     scheduledEnd: start.adding(minutes: 50), notOnThisWeek: notOn)
    }

    private func result(_ id: String, _ start: Date, status: SessionStatus = .verified, photo: String? = nil, note: String? = nil,
                        cancelled: Bool = false, notOn: Bool = false) -> SessionSummary {
        SessionSummary(id: id, memberID: "me", classID: "bio", classLabel: "BIO 201", scheduledStart: start,
                       scheduledEnd: start.adding(minutes: 50), minutesPresent: status == .verified ? 50 : 0, status: status,
                       isCancelled: cancelled, photoID: photo, resolutionNote: note, notOnThisWeek: notOn)
    }

    // MARK: A photo in several Crews

    func testAPhotoKeepsEveryCrewItIsIn() throws {
        let taken = at(2026, 1, 15, 9)
        let feeds = [(crewID: "rats", items: [post("jo", taken, id: "in-rats")]),
                     (crewID: "roomies", items: [post("jo", taken, id: "in-roomies"), post("ria", taken, id: "ria")])]
        let all = Stories.photos(feeds)
        XCTAssertEqual(all.count, 2, "one story per photo")
        let jo = try XCTUnwrap(all.first { $0.memberID == "jo" })
        XCTAssertEqual(jo.copies.map(\.crewID), ["rats", "roomies"])
        let other = try XCTUnwrap(jo.shown(in: "roomies"))
        XCTAssertEqual(other.photoID, "in-roomies", "the conversation is on that Crew's post")
        XCTAssertEqual(other.item.id, FeedItem.photoID("in-roomies"))
        XCTAssertEqual(other.id, jo.id, "still the same photo")
        XCTAssertEqual(other.copies, jo.copies)
        XCTAssertNil(jo.shown(in: "band"))
    }

    func testOneCrewPickedStillKnowsTheOthers() throws {
        let taken = at(2026, 1, 15, 9)
        let rats = (crewID: "rats", items: [post("jo", taken, id: "in-rats")])
        let roomies = (crewID: "roomies", items: [post("jo", taken, id: "in-roomies"), post("ria", taken, id: "ria")])
        let picked = Stories.photos([roomies], copiesFrom: [rats, roomies])
        XCTAssertEqual(picked.map(\.crewID), ["roomies", "roomies"], "only the picked Crew's photos, as that Crew has them")
        XCTAssertEqual(try XCTUnwrap(picked.first { $0.memberID == "jo" }).copies.map(\.crewID), ["roomies", "rats"])
        XCTAssertEqual(try XCTUnwrap(picked.first { $0.memberID == "ria" }).copies.map(\.crewID), ["roomies"])
    }

    // MARK: Verified

    func testAPhotoTakenInClassIsVerifiedBeforeItsResultArrives() throws {
        let start = at(2026, 1, 15, 9)
        let fresh = try XCTUnwrap(StoryPhoto(crewID: "a", item: post("jo", start, id: "p")))
        XCTAssertTrue(fresh.isVerified(session: nil), "the camera only opens during class")
        XCTAssertTrue(fresh.isVerified(session: result("bio:1", start, status: .missed)), "a result from before the photo")
        XCTAssertFalse(fresh.isVerified(session: result("bio:1", start, photo: "p", cancelled: true)))
        XCTAssertFalse(fresh.isVerified(session: result("bio:1", start, photo: "p", notOn: true)))
        let loose = try XCTUnwrap(StoryPhoto(crewID: "a", item: post("jo", start, id: "p", session: nil)))
        XCTAssertFalse(loose.isVerified(session: nil), "not from a class: nothing to verify")
    }

    // MARK: What the next class does

    func testTheNextClassTiesOnlyWhenItReallyDoes() {
        XCTAssertNil(Standings.nextClass(for: line("me", 8, 9), against: line("jo", 9, 9)), "nothing catches someone who missed none")
        XCTAssertEqual(Standings.nextClass(for: line("me", 8, 9), against: line("jo", 9, 10)), .ties)
        XCTAssertEqual(Standings.nextClass(for: line("me", 3, 5), against: line("jo", 5, 8)), .passes, "4 of 6 is more than 5 of 8")
        XCTAssertEqual(Standings.nextClass(for: line("me", 0, 0), against: line("jo", 2, 2)), .ties)
        XCTAssertNil(Standings.nextClass(for: line("me", 7, 9), against: line("jo", 9, 11)), "two classes behind")
        XCTAssertNil(Standings.nextClass(for: line("me", 9, 9), against: line("jo", 8, 9)), "already ahead")
    }

    func testCountsOrPercentIsAboutTheTwoPeople() {
        XCTAssertTrue(Standings.readsInClasses(line("me", 8, 9), line("jo", 9, 10)))
        XCTAssertFalse(Standings.readsInClasses(line("me", 8, 9), line("priya", 10, 12)))
        XCTAssertFalse(Standings.readsInClasses(line("me", 8, 9), line("jo", 8, 8)))
    }

    // MARK: When a board has to be made again

    func testABoardStaysGoodUntilTheNextDeadlineOrMonday() {
        let settled = [result("a", at(2026, 1, 12, 9)), result("b", at(2026, 1, 14, 9), status: .missed)]
        XCTAssertEqual(Standings.goodUntil(settled, at: now, calendar: newYork), week.end)
        let unsure = result("c", at(2026, 1, 15, 9), status: .unverified)
        XCTAssertEqual(Standings.goodUntil(settled + [unsure], at: now, calendar: newYork), unsure.unverifiedDeadline)
        XCTAssertEqual(Standings.goodUntil([result("d", at(2026, 1, 13, 9), status: .unverified)], at: now, calendar: newYork), week.end,
                       "that deadline is over")
    }

    // MARK: The calendar

    func testAClassFromBeforeTheTimetableIsNeutralAndNotLeft() {
        let monday = at(2026, 1, 12, 9), today = at(2026, 1, 15, 11, 30), friday = at(2026, 1, 16, 9)
        let list = ClassCalendar.classes(sessions: [], planned: [planned("mon", monday), planned("now", today), planned("fri", friday)],
                                         predating: ["mon"], in: week, at: now)
        XCTAssertEqual(list.map(\.mark), [.noResult, .upcoming, .upcoming])
        XCTAssertEqual(ClassCalendar.left(list), 2)
        XCTAssertEqual(ClassCalendar.score(list).counted, 0)
        XCTAssertEqual(ClassCalendar.day(monday, classes: [list[0]]).mark, .noResult)
        let missed = ClassCalendar.classes(sessions: [result("m", monday.adding(hours: 2), status: .missed)], planned: [planned("mon", monday)],
                                           predating: ["mon"], in: week, at: now)
        XCTAssertEqual(ClassCalendar.day(monday, classes: missed).mark, .missed, "the one that counts decides the day")
    }

    /// The result comes when the camera closes, 5 minutes after class: until then nothing is said about it.
    func testTheMinutesAfterAClass() {
        let start = at(2026, 1, 15, 9)   // until 9:50
        func mark(_ minutes: Double, predating: Set<String> = [], sessions: [SessionSummary] = []) -> ClassMark? {
            ClassCalendar.classes(sessions: sessions, planned: [planned("bio", start)], predating: predating, in: week,
                                  at: start.adding(minutes: minutes)).first?.mark
        }
        XCTAssertEqual(mark(30), .upcoming)
        XCTAssertEqual(mark(51), .upcoming, "the camera is still open")
        XCTAssertEqual(mark(55), .upcoming, "a photo at that very moment still counts")
        XCTAssertEqual(mark(56), .unsure)
        // Location is still finishing its record: nothing is published yet, and it's no reason to say it doesn't count.
        XCTAssertEqual(mark(180), .unsure)
        XCTAssertEqual(mark(1_489), .unsure)
        XCTAssertEqual(mark(1_490), .missed, "too late to answer, so nothing is asked")
        XCTAssertEqual(mark(180, sessions: [result("bio", start)]), .went, "it finished")
        // Added to the timetable during the class: a photo counts it until the camera closes.
        XCTAssertEqual(mark(51, predating: ["bio"]), .upcoming)
        XCTAssertEqual(mark(56, predating: ["bio"]), .noResult)
    }

    // MARK: Results that can't be read

    func testAClassWhoseResultIsLostIsNeverMissed() {
        let monday = at(2026, 1, 12, 9), tuesday = at(2026, 1, 13, 9), wednesday = at(2026, 1, 14, 9), lost = at(2026, 1, 13, 12)
        func classes(_ lostUntil: Date?) -> [CalendarClass] {
            ClassCalendar.classes(sessions: [], planned: [planned("mon", monday), planned("tue", tuesday), planned("wed", wednesday)],
                                  photos: [CalendarPhoto(id: "p", sessionID: "tue", label: "BIO 201", takenAt: tuesday)],
                                  results: ResultsState(loadedAt: now, lostUntil: lostUntil), in: week, at: now)
        }
        XCTAssertEqual(classes(lost).map(\.mark), [.noResult, .photo, .missed], "Wednesday was after it")
        XCTAssertEqual(classes(lost).map(\.missing), [.unreadable, nil, nil])
        XCTAssertEqual(classes(now).map(\.mark), [.noResult, .photo, .noResult], "still unreadable")
        XCTAssertEqual(ClassCalendar.score(classes(now)).counted, 1, "only the photo")
        XCTAssertEqual(classes(nil).map(\.mark), [.missed, .photo, .missed], "readable: the 24-hour rule")
        // Within the 24 hours I can still say: Crews may have it as Unsure.
        let today = ClassCalendar.classes(sessions: [], planned: [planned("a", at(2026, 1, 15, 9)), planned("b", at(2026, 1, 15, 11, 30))],
                                          results: ResultsState(loadedAt: now, lostUntil: now), in: week, at: now)
        XCTAssertEqual(today.map(\.mark), [.unsure, .upcoming])
        XCTAssertEqual(today.map(\.missing), [.unreadable, nil])
        XCTAssertEqual(ClassCalendar.score(today).counted, 0)
    }

    func testNothingIsMissedBeforeMyResultsAreLoaded() {
        let monday = at(2026, 1, 12, 9), today = at(2026, 1, 15, 9)
        func classes(_ results: ResultsState, notOn: Bool = false) -> [CalendarClass] {
            ClassCalendar.classes(sessions: [], planned: [planned("mon", monday, notOn: notOn), planned("today", today)],
                                  results: results, in: week, at: now)
        }
        XCTAssertEqual(classes(.notLoaded).map(\.mark), [.noResult, .unsure])
        XCTAssertEqual(classes(.notLoaded).first?.missing, .notLoaded)
        XCTAssertEqual(ClassCalendar.score(classes(.notLoaded)).counted, 0)
        XCTAssertNil(classes(.notLoaded, notOn: true).first?.missing, "off says enough")
        // Loaded, but while it could still be answered: what happened since isn't here yet.
        XCTAssertEqual(classes(ResultsState(loadedAt: at(2026, 1, 12, 12))).first?.missing, .notLoaded)
        XCTAssertEqual(classes(ResultsState(loadedAt: at(2026, 1, 13, 12))).map(\.mark), [.missed, .unsure])
    }

    func testARecordTheTrackerNeverFinishedIsNotAMiss() {
        let monday = at(2026, 1, 12, 9), tuesday = at(2026, 1, 13, 9), today = at(2026, 1, 15, 9)
        let state = ResultsState(loadedAt: now, unfinished: ["mon", "today"])
        let classes = ClassCalendar.classes(sessions: [], planned: [planned("mon", monday), planned("tue", tuesday), planned("today", today)],
                                            results: state, in: week, at: now)
        XCTAssertEqual(classes.map(\.mark), [.noResult, .missed, .unsure])
        XCTAssertEqual(classes.map(\.missing), [.unfinished, nil, nil])
        XCTAssertEqual(ClassCalendar.score(classes).counted, 1)
    }

    func testOnlyProofCountsWhileSomethingIsLost() {
        let start = at(2026, 1, 13, 9), later = at(2026, 1, 14, 9)
        let mine = [result("went", start), result("photo", start, status: .missed, photo: "p"), result("note", start, status: .unverified, note: "there"),
                    result("off", start, status: .unverified, notOn: true), result("missed", start, status: .missed),
                    result("unsure", start, status: .unverified), result("after", later, status: .missed)]
        XCTAssertEqual(LostResults.known(mine, lostUntil: at(2026, 1, 13, 12), at: now).map(\.id), ["went", "photo", "note", "off", "after"])
        XCTAssertEqual(LostResults.known(mine, lostUntil: at(2026, 1, 13, 12), at: start.adding(hours: 2)).map(\.id),
                       ["went", "photo", "note", "off", "after"], "Unsure would be Missed a day later")
        XCTAssertEqual(LostResults.known(mine, lostUntil: nil, at: now), mine)
        let known = LostResults.known(mine, lostUntil: now, at: now)
        XCTAssertEqual(Scoring.score(for: "me", sessions: known, in: week, at: now).attendancePercent, 100)
        XCTAssertEqual(Streaks.classStreak(for: "me", classID: "bio", sessions: known, at: now).current, 3)
    }

    /// 12 to 16 January: bio every day, all attended but one that is lost.
    func testALostClassEarnsNoBadgeForItsPeriod() {
        let later = at(2026, 2, 3)
        let went: [SessionSummary] = [5, 6, 7, 8, 9, 12, 13, 15, 16, 19, 20].map { session(at(2026, 1, $0, 8)) }
        let lost = [session(at(2026, 1, 14, 8), present: 0, status: .unverified)]
        let terms = [TermRange(id: "t", name: "Term", start: at(2026, 1, 1), end: at(2026, 2, 1), classID: "bio")]
        let left = Badges.earned(by: "me", sessions: went, terms: terms, calendar: newYork, at: later)
        func badges(_ lost: [SessionSummary], had: Set<String> = [], from badges: [Badge]? = nil) -> [Badge] {
            Badges.afterLoss(badges ?? left, lost: lost, had: had, terms: terms, calendar: newYork, at: later)
        }
        func weeks(_ badges: [Badge]) -> [Date] { badges.filter { $0.kind == .perfectWeek }.map(\.periodStart) }

        XCTAssertEqual(badges([]), left)
        XCTAssertEqual(weeks(left).count, 3)
        XCTAssertEqual(weeks(badges(lost)), [at(2026, 1, 5), at(2026, 1, 19)], "only its own week")
        let forPeriods: Set<BadgeKind> = [.fullMonth, .fullTerm, .eightAMWarrior]
        XCTAssertTrue(forPeriods.isSubset(of: Set(left.map(\.kind))))
        XCTAssertTrue(forPeriods.isDisjoint(with: Set(badges(lost).map(\.kind))))
        XCTAssertEqual(badges(lost).filter { $0.kind == .tenStreak }, left.filter { $0.kind == .tenStreak })

        // Cancelled: it never counted.
        var off = lost
        off[0].isCancelled = true
        XCTAssertEqual(badges(off), left)
        // What I had stays, also when nothing is left of what earned it.
        XCTAssertEqual(badges(lost, had: Set(left.map(\.id))), left)
        let kept = badges(lost, had: Set(left.map(\.id)), from: [])
        XCTAssertEqual(weeks(kept), [at(2026, 1, 12)])
        XCTAssertEqual(kept.first { $0.kind == .fullTerm }, left.first { $0.kind == .fullTerm })
    }

    func testNoComebackAfterAWeekWithALostClass() {
        let before = [session(at(2026, 1, 5, 9), present: 0, status: .missed), session(at(2026, 1, 6, 9), present: 0, status: .missed)]
        let sessions = before + [session(at(2026, 1, 12, 9)), session(at(2026, 1, 13, 9))]
        let left = Badges.earned(by: "me", sessions: sessions, terms: [], calendar: newYork, at: now.adding(hours: 240))
        XCTAssertTrue(left.contains { $0.kind == .comeback })
        for day in [7, 14] {
            let lost = [session(at(2026, 1, day, 9), present: 0, status: .unverified)]
            let badges = Badges.afterLoss(left, lost: lost, had: [], terms: [], calendar: newYork, at: now.adding(hours: 240))
            XCTAssertFalse(badges.contains { $0.kind == .comeback }, "lost on the \(day)th")
        }
    }

    func testNoResultIsMadeForAClassWhoseResultIsLost() {
        let start = at(2026, 1, 13, 9)
        let occurrences = [start, at(2026, 1, 14, 9)].map {
            TimetableOccurrence(id: "\($0.timeIntervalSince1970)", meetingID: "m", scheduledStart: $0, scheduledEnd: $0.adding(minutes: 50))
        }
        func due(_ lostUntil: Date?) -> [TimetableOccurrence] {
            Backfill.occurrencesNeedingResult(occurrences, lastRun: at(2026, 1, 12), now: now, addedAt: ["m": at(2026, 1, 1)], hasResult: [],
                                              lostUntil: lostUntil)
        }
        XCTAssertEqual(due(nil), occurrences)
        XCTAssertEqual(due(at(2026, 1, 13, 12)), [occurrences[1]])
    }

    func testOverlappingClassesEachHaveTheirOwnMinutes() {
        let first = at(2026, 1, 15, 9), second = at(2026, 1, 15, 9, 30)   // until 9:50 and 10:20
        func marks(_ minutes: Double, sessions: [SessionSummary] = []) -> [ClassMark] {
            ClassCalendar.classes(sessions: sessions, planned: [planned("a", first), planned("b", second)], in: week,
                                  at: first.adding(minutes: minutes)).map(\.mark)
        }
        XCTAssertEqual(marks(52), [.upcoming, .upcoming])
        XCTAssertEqual(marks(60), [.unsure, .upcoming], "the camera is open for the other one")
        XCTAssertEqual(marks(60, sessions: [result("a", first, photo: "p")]), [.photo, .upcoming])
        XCTAssertEqual(marks(90), [.unsure, .unsure])
    }

    func testEveryPhotoOfAClassCanBeReached() {
        let monday = at(2026, 1, 12, 9), wednesday = at(2026, 1, 14, 9), today = at(2026, 1, 15, 11)
        func photo(_ id: String, _ session: String, _ start: Date, _ minutes: Double) -> CalendarPhoto {
            CalendarPhoto(id: id, sessionID: session, label: "BIO 201", takenAt: start.adding(minutes: minutes))
        }
        let list = ClassCalendar.classes(
            sessions: [result("mon", monday, photo: "m1"), result("off", wednesday, status: .unverified, notOn: true),
                       result("gone", wednesday.adding(hours: 3), status: .unverified, photo: "c1", cancelled: true)],
            planned: [planned("thu", today)],
            photos: [photo("m2", "mon", monday, 20), photo("m1", "mon", monday, 5), photo("o1", "off", wednesday, 5),
                     photo("c1", "gone", wednesday.adding(hours: 3), 5), photo("x1", "deleted", monday, 120), photo("x2", "deleted", monday, 130),
                     photo("t1", "thu", today, 5), photo("t2", "thu", today, 6)],
            in: week, at: now)
        let byID = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        XCTAssertEqual(byID["mon"]?.photoIDs, ["m1", "m2"])
        XCTAssertEqual(byID["mon"]?.photoID, "m1")
        XCTAssertEqual(byID["off"]?.mark, .off, "a photo doesn't change what it counts as")
        XCTAssertEqual(byID["off"]?.photoIDs, ["o1"])
        XCTAssertNil(byID["off"]?.photoID, "nothing to draw on the square")
        XCTAssertEqual(byID["gone"]?.photoIDs, ["c1"])
        XCTAssertEqual(byID["deleted"]?.photoIDs, ["x1", "x2"])
        XCTAssertEqual(byID["thu"]?.mark, .photo)
        XCTAssertEqual(byID["thu"]?.photoIDs, ["t1", "t2"])
    }

    func testAPhotoShowsInTheMinutesBeforeTheResultIsMade() {
        let start = now.adding(minutes: -52)   // over since two minutes
        let list = ClassCalendar.classes(sessions: [], planned: [planned("bio", start)],
                                         photos: [CalendarPhoto(id: "p", sessionID: "bio", label: "BIO 201", takenAt: start)], in: week, at: now)
        XCTAssertEqual(list.map(\.mark), [.photo])
    }

    func testWhyAClassIsOff() {
        let monday = at(2026, 1, 12, 9), friday = at(2026, 1, 16, 9)
        let list = ClassCalendar.classes(
            sessions: [result("gone", monday, status: .unverified, cancelled: true),
                       result("changed", monday.adding(hours: 2), status: .unverified, notOn: true)],
            planned: [planned("ahead", friday), planned("marked", friday.adding(hours: 2), notOn: true)],
            cancelled: ["ahead"], in: week, at: now)
        XCTAssertEqual(list.map(\.mark), [.off, .off, .off, .off])
        XCTAssertEqual(list.map(\.isCancelled), [true, false, true, false])
        XCTAssertEqual(ClassCalendar.left(list), 0)
    }

    func testANoteThatSettledAClassIsKept() {
        let monday = at(2026, 1, 12, 9)
        let list = ClassCalendar.classes(
            sessions: [result("a", monday, status: .unverified, note: " Phone died "), result("b", monday.adding(hours: 1), note: "irrelevant"),
                       result("c", monday.adding(hours: 2), status: .unverified, photo: "p", note: "with a photo")],
            planned: [], in: week, at: now)
        XCTAssertEqual(list.map(\.note), ["Phone died", nil, nil])
    }

    // MARK: Cancelling in every Crew

    func testACancellationGoesToEveryCrewThatDoesntHaveIt() throws {
        let c = try Cancellations.post(id: "1", sessionID: "bio:1", classID: "bio", classLabel: "BIO 201", scheduledStart: now,
                                       scheduledEnd: now.adding(minutes: 50), note: nil, by: "me", memberIDs: ["me", "jo"], existing: [], at: now)
        func missing(_ id: String, _ all: [String: [Cancellation]]) -> [String] {
            CancellationPosting.crewsWithout(sessionID: id, by: "me", crewIDs: ["rats", "roomies", "band"], cancellations: all)
        }
        XCTAssertEqual(missing("bio:1", [:]), ["rats", "roomies", "band"], "also Crews that haven't loaded")
        XCTAssertEqual(missing("bio:1", ["rats": [c], "roomies": []]), ["roomies", "band"], "after one failed, only the rest")
        var theirs = c
        theirs.posterID = "jo"
        XCTAssertEqual(missing("bio:1", ["rats": [theirs]]), ["rats", "roomies", "band"])
    }

    func testPostingWindow() {
        func canPost(startsIn hours: Double) -> Bool {
            let start = now.adding(hours: hours)
            return Cancellations.canPost(scheduledStart: start, scheduledEnd: start.adding(hours: 1), at: now)
        }
        XCTAssertTrue(canPost(startsIn: 20), "ahead of time")
        XCTAssertTrue(canPost(startsIn: -10))
        XCTAssertFalse(canPost(startsIn: -30))
        XCTAssertFalse(canPost(startsIn: 8 * 24))
    }

    func testOneFailedCrewIsNamed() {
        XCTAssertNil(CancellationPosting.problem(posted: ["Lab Rats"], failed: []))
        XCTAssertEqual(CancellationPosting.problem(posted: ["Lab Rats"], failed: [(name: "Roomies", reason: "No connection.")]),
                       "Posted to Lab Rats. Not posted to Roomies: No connection.")
        XCTAssertEqual(CancellationPosting.problem(posted: [], failed: [(name: "Roomies", reason: "No."), (name: "Band", reason: "No.")]),
                       "Not posted to Roomies and Band: No.")
        XCTAssertEqual(CancellationPosting.list(["A", "B", "C"]), "A, B and C")
    }

    // MARK: Text on photos

    func testWhiteTextOnAWhitePhoto() {
        XCTAssertEqual(PhotoContrast.ratio(textOpacity: 1, scrim: 0), 1, accuracy: 0.001)
        XCTAssertEqual(PhotoContrast.ratio(textOpacity: 1, scrim: 1), 21, accuracy: 0.001)
        XCTAssertLessThan(PhotoContrast.ratio(textOpacity: 1, scrim: 0.5), 4.5)
        XCTAssertGreaterThan(PhotoContrast.ratio(textOpacity: 1, scrim: 0.54), 4.5)
        XCTAssertGreaterThanOrEqual(PhotoContrast.ratio(textOpacity: PhotoContrast.softText, scrim: PhotoContrast.scrim), 4.5)
        XCTAssertLessThan(PhotoContrast.ratio(textOpacity: PhotoContrast.softText, scrim: PhotoContrast.scrim - 0.03), 4.5, "no darker than needed")
        XCTAssertGreaterThan(PhotoContrast.ratio(textOpacity: PhotoContrast.softText, scrim: PhotoContrast.scrim, photo: 0.4),
                             PhotoContrast.ratio(textOpacity: PhotoContrast.softText, scrim: PhotoContrast.scrim), "white is the worst case")
    }

    // MARK: Trying again

    func testDownloadsAreTriedAgainLessAndLessOften() {
        XCTAssertEqual((0..<7).map(RetryDelay.seconds), [2, 4, 8, 16, 32, 60, 60])
        XCTAssertEqual(RetryDelay.seconds(after: 5_000), 60)
    }
}
