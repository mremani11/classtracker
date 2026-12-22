import Foundation
import ClassDomain

/// What stages 5, 7 and 8 added to the first fake Crew (stage 4's screens show it): selfies, a lab
/// every two weeks that is "Not on this week", finger signatures, worn badges and a badge on a photo.
/// Derived from the seeded history without randomness, so the rest of the seed doesn't move.
extension SeedData {
    // MARK: Classes

    /// Alex's lab, on Fridays every two weeks; this week is one of its weeks.
    static let lab = ClassDef(id: "chemlab", label: "Chem Lab", weekdays: [6], startMinute: 14 * 60 + 30,
                              endMinute: 16 * 60 + 20)
    static let labMemberID = "alex"
    /// Me in the fake data: the first member of every fake Crew.
    public static let meID = "alex"

    static func labRecurrence(now: Date, calendar: Calendar) -> MeetingRecurrence {
        .everyTwoWeeks(anchor: CalendarDay(Scoring.weekInterval(containing: now, calendar: calendar).start,
                                           calendar: calendar))
    }

    /// One class in the fake timetable: the same type as my real ones.
    public typealias ScheduledClass = PlannedClass

    /// A first-Crew member's classes starting in `interval`, past and upcoming, in order (test
    /// classes left out): the week calendar and "what's next" in fake data mode. Alex's lab is there on
    /// its weeks, also this week's, which the seed marks "Not on this week". In the app call
    /// `NotOnThisWeekStore.classes(in:)`: it also knows the marks made since.
    ///
    /// None before the history starts (`weeks` as given to `generate`): they'd be over without a result.
    public static func scheduledClasses(memberID: String, in interval: DateInterval, now: Date,
                                        calendar: Calendar, weeks: Int = defaultWeeks) -> [ScheduledClass] {
        guard let profile = profiles.first(where: { $0.member.id == memberID }) else { return [] }
        let labWeeks = labRecurrence(now: now, calendar: calendar)
        let thisWeek = Scoring.weekInterval(containing: now, calendar: calendar)
        var out: [ScheduledClass] = []
        var day = max(calendar.startOfDay(for: interval.start), firstMonday(now: now, calendar: calendar, weeks: weeks))
        while day < interval.end {
            let weekday = calendar.component(.weekday, from: day)
            var defs = classes.filter { !$0.isTest && profile.classIDs.contains($0.id) }
            if memberID == labMemberID, labWeeks.includes(day, calendar: calendar) { defs.append(lab) }
            for def in defs where def.weekdays.contains(weekday) {
                guard let start = calendar.date(byAdding: .minute, value: def.startMinute, to: day),
                      let end = calendar.date(byAdding: .minute, value: def.endMinute, to: day),
                      interval.start <= start, start < interval.end else { continue }
                out.append(ScheduledClass(id: "\(def.id)-\(memberID):\(dayKey(start, calendar))", classID: def.id,
                                          classLabel: def.label, scheduledStart: start, scheduledEnd: end,
                                          notOnThisWeek: def.id == lab.id && thisWeek.start <= start && start < thisWeek.end))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out.sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
    }

    /// How many of `memberID`'s seeded classes haven't ended yet this week: "3 left this week" in fake
    /// data mode. `notOn`: the classes marked "Not on this week" now (nil: as seeded, the lab).
    public static func classesLeftThisWeek(memberID: String, now: Date, calendar: Calendar,
                                           notOn: Set<String>? = nil) -> Int {
        scheduledClasses(memberID: memberID, in: Scoring.weekInterval(containing: now, calendar: calendar),
                         now: now, calendar: calendar)
            .filter { $0.scheduledEnd > now && !(notOn?.contains($0.id) ?? $0.notOnThisWeek) }
            .count
    }

    /// `summaries` (a seed made just now) with `memberID`'s "Not on this week" marks as they are in the
    /// fake Crew's `snapshot`: made or undone since that Crew was seeded.
    public static func applyingNotOn(of memberID: String, from snapshot: GroupSnapshot,
                                     to summaries: [SessionSummary]) -> [SessionSummary] {
        let marked = snapshot.summaries.filter { $0.memberID == memberID && $0.notOnThisWeek }
        let keys = Set(marked.map(\.key))
        return summaries.filter { !($0.memberID == memberID && $0.notOnThisWeek) && !keys.contains($0.key) } + marked
    }

    /// Alex's labs since the history starts: attended, except this week's, marked "Not on this week" (also
    /// ahead of the class, as the app publishes it).
    static func labSummaries(weeks: Int, now: Date, calendar: Calendar) -> [SessionSummary] {
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        return scheduledClasses(memberID: labMemberID, in: DateInterval(start: firstMonday(now: now, calendar: calendar, weeks: weeks), end: week.end),
                                now: now, calendar: calendar, weeks: weeks)
            .filter { $0.classID == lab.id }
            .map { c in
                let off = c.notOnThisWeek
                var s = SessionSummary(id: c.id, memberID: labMemberID, classID: c.classID, classLabel: c.classLabel,
                                       scheduledStart: c.scheduledStart, scheduledEnd: c.scheduledEnd,
                                       minutesPresent: 0, status: off ? .unverified : .verified, notOnThisWeek: off)
                if !off { s.minutesPresent = s.scheduledMinutes }
                return s
            }
    }

    /// Alex missed the first class of the week that isn't Calculus (never missed), so somebody can be
    /// ahead of Alex on the board (nobody passes 100 %).
    static func shapeMyWeek(_ summaries: inout [SessionSummary], now: Date, calendar: Calendar) {
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        let me = profiles[0]
        let mine = summaries.indices.filter {
            let s = summaries[$0]
            return s.memberID == me.member.id && s.classID != me.perfectClassID && !s.isCancelled && !s.isTest
                && week.start <= s.scheduledStart
        }
        guard let i = mine.min(by: { summaries[$0].scheduledStart < summaries[$1].scheduledStart }) else { return }
        summaries[i].status = .missed
        summaries[i].minutesPresent = 0
        summaries[i].photoID = nil
        summaries[i].resolutionNote = nil
    }

    // MARK: Badges

    /// What each member would like to wear; only what they've earned is worn.
    static let badgeWishes: [String: [BadgeKind]] = [
        "alex": [.perfectWeek, .tenStreak, .fullTerm],
        "sam": [.comeback, .gettingBetter],
        "riley": [.tenStreak, .perfectWeek, .earlyBird],
        "jordan": [.fullHouse, .perfectWeek],
    ]

    static func wearBadges(_ members: inout [Member], summaries: [SessionSummary], terms: [TermRange], now: Date,
                           calendar: Calendar) {
        let crew = members.map(\.id)
        for i in members.indices {
            guard let wishes = badgeWishes[members[i].id] else { continue }
            let earned = Set(Badges.earned(by: members[i].id, sessions: summaries, terms: terms, calendar: calendar,
                                           at: now, crew: crew).map(\.kind))
            members[i].wornBadges = Array(wishes.filter(earned.contains).prefix(WornBadges.maxWorn))
        }
    }

    /// The latest photo by a friend who wears a badge shows that badge.
    static func badgeOnAPhoto(_ posts: inout [FeedItem], members: [Member]) {
        let worn = Dictionary(members.dropFirst().compactMap { m in m.wornBadges.first.map { (m.id, $0) } },
                              uniquingKeysWith: { a, _ in a })
        guard let i = posts.indices.filter({ worn[posts[$0].memberID] != nil })
            .max(by: { posts[$0].createdAt < posts[$1].createdAt }) else { return }
        posts[i].badge = worn[posts[i].memberID]
        posts[i].badgePosition = BadgePosition(x: 0.78, y: 0.53)   // as drawn, 10-badge-on-photo
    }

    // MARK: Selfies and signatures

    /// Every other photo has a selfie, the newest one first.
    static func selfies(for posts: [FeedItem]) -> [String: Data] {
        var out: [String: Data] = [:]
        for (i, post) in posts.sorted(by: { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }).enumerated() where i % 2 == 0 {
            if case .photo(let photoID, _, _) = post.kind { out[photoID] = selfieJPEG }
        }
        return out
    }

    /// A made-up scribble, different per person: a wavy line and an underline.
    static func scribble(_ memberID: String) -> SignatureStrokes {
        let n = Double(memberID.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 17)
        let waves = 2.5 + n / 6, tilt = (n - 8) / 60
        let name = (0...48).map { i -> SignatureStrokes.Point in
            let t = Double(i) / 48
            let height = (0.26 - 0.16 * t) * sin(t * waves * 2 * Double.pi)
            return .init(x: 0.08 + 0.8 * t, y: 0.48 + tilt * t + height)
        }
        let underline = (0...8).map { i -> SignatureStrokes.Point in
            let t = Double(i) / 8
            return .init(x: 0.2 + 0.65 * t, y: 0.84 - tilt * t)
        }
        return SignatureStrokes(strokes: [name, underline])
    }

    /// A drawn head and shoulders, 90 × 120 (made for this seed; nobody's picture).
    static let selfieJPEG = Data(base64Encoded: """
        /9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABQODxIPDRQSEBIXFRQYHjIhHhwcHj0sLiQySUBMS0dARkVQWnNiUFVtVkVGZIhlbXd7
        gYKBTmCNl4x9lnN+gXz/2wBDARUXFx4aHjshITt8U0ZTfHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8
        fHx8fHx8fHz/wAARCAB4AFoDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQFAQMGAv/EADIQAAIBAwICBgoCAwAAAAAA
        AAABAgMEEQUhEjETIkFRUoEGFCMyQmFxkbHBodEk4fD/xAAYAQEAAwEAAAAAAAAAAAAAAAAAAQIDBP/EAB0RAQEBAQACAwEAAAAA
        AAAAAAABAhEDQRIhUTH/2gAMAwEAAhEDEQA/AJQAOR2gAAAAAAAAAAAAAAAABX6pfO3iqVJ+1kt34V/ZMnUW8nW+5v6Fs+GcuKfh
        juyE9cWdrd4+cioby8vdswazEYXyVf0NWt6rUZ5pN+Ll9yfzWUciWOl37ozjRqvNKTwm/hf9Eax+LZ8nqr0AGTYAAAAAG0ll8kcr
        cVXXrzqv4nny7DpbptWtZrnwP8Ff6O2Kr1pXNRZhS2in2y/0aY+pay8n3yPVh6PzrRVS7k6UXuoL3n9e4s46Fp6jjoZP5ubyWQF1
        Uciju/RylKLlaVJQl4ZvKfn2HP1qNShVlSqxcJx2aZ3hVa9Yq5tHWiva0VlPvj2r9ls6/Vbn8adOrOvZ05N5klwv6oklbob/AMWo
        uxT/AEiyM9fVbZvYAAqsAADE4qcJRfKSaPWhUuh0yEWsS4pcX1zj9GCVaYVNxXfn7lpfSmp7SAASqGHFSTi+TWGZPM5cMJN9iAo9
        Ko9DZrPxSb8uS/BMCSikksJLAK29rSTk4AAhIAAB7pzdOfEvNHgBCwhOM1mLyeiui3F5i2n8jZ6xUW3F90W6r8UxvCy9kRK9bjfD
        H3V/JrlOc/ebZ5I6mTgACFgAAAAAK+81WnQbhSSqVFz7kadV1Bxbt6EsPlOS/CKc1zj3WO98+okVr+5rvr1ZJd0dkR22+bf3ANOc
        ZW2ttK5r0XmnVnHzLG11l5UbqO3jivyipBFzKmasdbGUZxUoNSi9012mTndPvpWlTEsulJ9Zd3zR0MZKUVKLTTWU12mOs8b518mQ
        AVXCNqFz6rbOUffl1Y/XvJJQ61W47tU09qax5v8A5FsztU3eRXvd5YAOhzAAAAAAXGi3WU7ab5daH7RTmy3quhXhVXwvJXU7Fs3l
        66oBNNJrk90DndTJylzPpLmrPxTb/kA18bHy+msAGrEAAAAAAAB02nz6SxoyfPhw/LYkAHNf66p/H//Z
        """, options: .ignoreUnknownCharacters) ?? Data()
}
