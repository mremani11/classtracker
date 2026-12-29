import Foundation
import Observation
import UIKit
import ClassDomain
import ClassSync

/// Makes a Crew's yearbook once a semester is over, and knows which ones there are to open.
///
/// When a semester is over is `Semesters`, what's in the book `Yearbooks` (both pure, tested). Everything
/// comes from what this phone has: the whole semester's classes of the Crew on screen, and my own classes
/// and photos. Another Crew has only this week here, so its book is made when it's opened.
///
/// It waits for the same quiet moment as the weekly page (`RecapCenter`): the first data after a start can be
/// last week's. For a week after that the book follows late changes; then it's printed.
@MainActor
@Observable
final class YearbookCenter {
    static let shared = YearbookCenter()

    /// A yearbook to open.
    struct Entry: Identifiable, Equatable {
        var crewID: String
        var crewName: String
        var semester: DateInterval
        /// Nil: not made yet.
        var book: Yearbook?

        var id: String { "\(crewID)|\(semester.start.timeIntervalSince1970)" }
    }

    /// Semesters without a single class that counted, by Crew: no book.
    private(set) var empty: [String: [DateInterval]] = [:]

    private let store: YearbookStore
    @ObservationIgnored private var settling = RecapSettling()
    @ObservationIgnored private var nextLook: Task<Void, Never>?
    @ObservationIgnored private let made = Memo<FakeKey, Yearbook?>()

    init(store: YearbookStore? = nil) {
        self.store = store ?? .shared
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settling.restart() }
        }
    }

    // MARK: Which there are

    /// Newest semester first. Books of Crews I've left are still mine.
    func entries(now: Date = .now) -> [Entry] {
        let social = SocialModel.shared
        if social.isFake { return fakeEntries(now: now) }
        var out = Yearbooks.shelf(store.books).map {
            Entry(crewID: $0.crewID, crewName: $0.crewName, semester: DateInterval(start: $0.start, end: max($0.start, $0.end)), book: $0)
        }
        let terms = myTerms
        guard !terms.isEmpty, let me = CrewScreens.myID else { return out }
        let snapshots = social.crewSnapshots
        for crew in social.crewChoices {
            guard let snapshot = snapshots[crew.groupID], let mine = snapshot.member(me) else { continue }
            let all = Semesters.find(seasons: seasons(snapshot, now: now), terms: terms, sessions: [], calendar: social.calendar, at: now)
            for semester in all where semester.isOver(at: now) && wasIn(mine, semester) {
                let isKnown = out.contains { $0.crewID == crew.groupID && Self.overlap($0.semester, semester.interval) }
                    || (empty[crew.groupID] ?? []).contains { Self.overlap($0, semester.interval) }
                if !isKnown { out.append(Entry(crewID: crew.groupID, crewName: crew.groupName, semester: semester.interval, book: nil)) }
            }
        }
        return out.sorted { a, b in
            a.semester.start != b.semester.start ? a.semester.start > b.semester.start : (a.crewName, a.id) < (b.crewName, b.id)
        }
    }

    /// The finished yearbook a week belongs to, for its weekly page.
    func entry(crewID: String, week: DateInterval, now: Date = .now) -> Entry? {
        entries(now: now).first { $0.crewID == crewID && Self.overlap($0.semester, week) }
    }

    /// The book of an entry as it is now: it may have been made since.
    func book(_ entry: Entry, now: Date = .now) -> Yearbook? {
        entries(now: now).first { $0.crewID == entry.crewID && Self.overlap($0.semester, entry.semester) }?.book ?? entry.book
    }

    func isEmpty(_ entry: Entry) -> Bool {
        (empty[entry.crewID] ?? []).contains { Self.overlap($0, entry.semester) }
    }

    private static func overlap(_ a: DateInterval, _ b: DateInterval) -> Bool { a.start < b.end && b.start < a.end }

    private func wasIn(_ me: Member, _ semester: Semester) -> Bool { (me.joinedAt ?? .distantPast) < semester.end }

    // MARK: Making them

    /// First day to midnight after the last day of every class I have or had in my timetable.
    private var myTerms: [DateInterval] {
        let calendar = SocialModel.shared.calendar
        return TrackingEngine.shared.schedule.meetings.filter { !$0.isTest }.compactMap { m in
            let start = calendar.startOfDay(for: m.termStart), last = calendar.startOfDay(for: m.termEnd)
            guard let end = calendar.date(byAdding: .day, value: 1, to: last), start < end else { return nil }
            return DateInterval(start: start, end: end)
        }
    }

    /// The Crew's season in force, then the earlier ones that still were when they ended (not one that was
    /// changed or taken back before). None for a Crew that isn't on screen: it hasn't loaded them.
    private func seasons(_ snapshot: GroupSnapshot, now: Date) -> [Season] {
        let current = snapshot.settings(at: now).season
        let changes = snapshot.proposals.compactMap(\.effectiveFrom).filter { $0 <= now }.sorted(by: >)
        let earlier = (changes + [Date.distantPast]).compactMap { snapshot.settings(at: $0).season }.filter { season in
            season.end <= now && snapshot.settings(at: season.end.addingTimeInterval(-1)).season == season
        }
        return [current].compactMap { $0 } + earlier
    }

    private func semesters(_ snapshot: GroupSnapshot, sessions: [SessionSummary], me: String, now: Date) -> [Semester] {
        let mine = sessions.filter { $0.memberID == me }
        return Semesters.find(seasons: seasons(snapshot, now: now), terms: myTerms, sessions: mine.isEmpty ? sessions : mine,
                              calendar: SocialModel.shared.calendar, at: now)
    }

    /// Everyone's classes, mine from this phone with my own photos. The Crew's copy fills in what this phone
    /// doesn't have (any more). Which of mine nobody reported, this phone knows better.
    private func sessions(_ snapshot: GroupSnapshot, me: String) -> [SessionSummary] {
        let model = AppDataModel.shared
        let mine = model.group?.id == snapshot.group.id ? model.mySessions : [:]
        return snapshot.summaries.filter { $0.memberID != me || (mine[$0.id] == nil && !$0.isUnreported) } + mine.values
    }

    private func members(_ snapshot: GroupSnapshot, me: String) -> [Member] {
        snapshot.members.map { m in
            var m = m
            if m.id == me { m.profilePicture = ProfilePictureStore.shared.data ?? m.profilePicture }
            return m
        }
    }

    /// The Crew on screen, with everything loaded.
    private var ready: (snapshot: GroupSnapshot, me: String)? {
        let social = SocialModel.shared
        guard !DataFlags.useFakeData, !social.isFake, social.inGroup, let snapshot = social.snapshot, let me = social.me?.id,
              snapshot.loaded == .all, snapshot.group.id == social.selectedCrewID else { return nil }
        return (snapshot, me)
    }

    /// Makes and saves what's due. Call when the Crew's data changes or the app comes to the front
    /// (`RecapCenter.check` does).
    func check(now: Date = .now) {
        guard let (snapshot, me) = ready else { return }
        let crewID = snapshot.group.id, all = sessions(snapshot, me: me)
        guard let mine = snapshot.member(me) else { return }
        func saved(_ semester: Semester) -> Yearbook? {
            store.books.first { $0.crewID == crewID && $0.semesterID == semester.id }
        }
        let due = semesters(snapshot, sessions: all, me: me, now: now)
            .filter { wasIn(mine, $0) && Yearbooks.isDue($0, saved: saved($0), at: now) }
        guard !due.isEmpty else { return }
        if let wait = settling.wait(crewID: crewID, version: SocialModel.shared.revision, at: now) {
            nextLook?.cancel()
            nextLook = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait + 0.05))
                if !Task.isCancelled { self?.check() }
            }
            return
        }
        let people = members(snapshot, me: me)
        for semester in due {
            guard let book = Yearbooks.make(semester, crewID: crewID, crewName: snapshot.group.name, members: people, me: me,
                                            sessions: all, calendar: SocialModel.shared.calendar, at: now) else {
                if !(empty[crewID] ?? []).contains(semester.interval) { empty[crewID, default: []].append(semester.interval) }
                continue
            }
            empty[crewID]?.removeAll { Self.overlap($0, semester.interval) }
            store.save(Yearbooks.keep(saved(semester), or: book))
        }
    }

    /// Debug: the running semester of the Crew on screen as if it ended now. Not saved.
    func soFar(now: Date = .now) -> Entry? {
        guard let (snapshot, me) = ready else { return nil }
        let all = sessions(snapshot, me: me)
        guard let semester = semesters(snapshot, sessions: all, me: me, now: now).last(where: { $0.start <= now }),
              let book = Yearbooks.make(semester, crewID: snapshot.group.id, crewName: snapshot.group.name,
                                        members: members(snapshot, me: me), me: me, sessions: all,
                                        calendar: SocialModel.shared.calendar, at: now) else { return nil }
        return Entry(crewID: book.crewID, crewName: book.crewName, semester: semester.interval, book: book)
    }

    // MARK: Fake data

    private struct FakeKey: Equatable {
        var members: [Member]
        var name: String
        var day: Date
    }

    /// "The semester is over" in the Debug settings: a made-up semester for every fake Crew.
    private func fakeEntries(now: Date) -> [Entry] {
        guard FakePreview.semesterOver else { return [] }
        let social = SocialModel.shared, calendar = social.calendar
        return social.crewChoices.compactMap { crew -> Entry? in
            guard let snapshot = social.crewSnapshots[crew.groupID] else { return nil }
            let key = FakeKey(members: snapshot.members, name: snapshot.group.name, day: calendar.startOfDay(for: now))
            let book = made.value(crew.groupID, key: key, now: now, until: { .distantFuture }) {
                Self.fakeBook(snapshot, calendar: calendar, now: now)
            }
            return book.map { Entry(crewID: crew.groupID, crewName: crew.groupName, semester: DateInterval(start: $0.start, end: $0.end), book: $0) }
        }
    }

    static func fakeBook(_ snapshot: GroupSnapshot, calendar: Calendar, now: Date) -> Yearbook? {
        let sessions = SeedData.finishedSemesterSessions(memberIDs: snapshot.group.memberIDs, me: SeedData.meID, now: now, calendar: calendar)
        return Yearbooks.make(SeedData.finishedSemester(now: now, calendar: calendar), crewID: snapshot.group.id,
                              crewName: snapshot.group.name, members: snapshot.members, me: SeedData.meID, sessions: sessions,
                              calendar: calendar, at: now)
    }
}

/// What the yearbook says. Pure, tested.
enum YearbookCopy {
    /// "Class of fall 2026".
    static func title(_ book: Yearbook) -> String {
        guard let term = book.term else { return "Class of \(book.year)" }
        switch term {
        case .spring: return "Class of spring \(book.year)"
        case .summer: return "Class of summer \(book.year)"
        case .fall: return "Class of fall \(book.year)"
        }
    }

    static func award(_ award: YearbookAward) -> String {
        switch award.kind {
        case .neverMissedAClass: return "Never missed a class"
        case .mostLikelyToBeEarly: return "Most likely to be early"
        case .bestComeback: return "Best comeback"
        case .neverMissedAFriday: return "Never missed a Friday"
        case .wonTheMostWeeks: return "Won the most weeks, \(award.count)"
        case .mostPhotos: return "Most photos, \(award.count)"
        case .longestStreak: return "Longest streak, \(award.count) classes"
        case .gettingBetter: return "Getting better, up \(award.count) points"
        case .fiveMoreMinutes: return "“5 more minutes”"
        case .mysteriousAbsence: return "Mysterious absence"
        }
    }

    /// The line under a name. Who earned no award gets what they did.
    static func line(_ person: Yearbook.Person) -> String {
        if let award = person.award { return Self.award(award) }
        switch person.attended {
        case 0: return "Part of the crew"
        case 1: return "Made it to 1 class"
        default: return "Made it to \(person.attended) classes"
        }
    }

    struct Fact: Equatable, Identifiable {
        /// A number, or a name.
        var value: String
        var label: String
        var id: String { label }
    }

    /// The rows on my page. One that would say nothing is left out.
    static func facts(_ mine: Yearbook.Mine) -> [Fact] {
        var out: [Fact] = []
        if mine.attended > 0 {
            out.append(Fact(value: "\(mine.attended)", label: mine.attended == 1 ? "class you showed up to" : "classes you showed up to"))
        }
        out.append(Fact(value: "\(mine.missed)", label: "you missed"))
        if mine.weeksInARow > 1 { out.append(Fact(value: "\(mine.weeksInARow)", label: "weeks in a row without missing one")) }
        if !mine.sameTime.isEmpty { out.append(Fact(value: ReelCopy.list(mine.sameTime), label: "sat in class the same time as you most")) }
        return out
    }

    static func countsFrom(_ date: Date) -> String { "Counted from \(date.formatted(.dateTime.day().month(.wide)))" }
}
