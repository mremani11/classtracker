import Foundation
import ClassDomain

/// Deterministic fake history for building screens: a few friends, a realistic timetable,
/// about six weeks of mixed statuses, and a social layer for the current week, plus what later
/// stages added (`SeedData+Stages.swift`). Several Crews: `crews` (`SeedData+Crews.swift`). Same `now`,
/// calendar, weeks and seed → same output. Never reads the clock.
public enum SeedData {
    public struct Output: Sendable, Hashable {
        public var group: FriendGroup
        public var members: [Member]
        public var summaries: [SessionSummary]
        public var terms: [TermRange]
        /// A sample season covering every seeded week (for screens when no season is set).
        /// Not the group season: that is `group.season` plus agreed `proposals`.
        public var season: Season
        /// Social layer for the current week (see `SeedData+Social.swift`).
        public var posts: [FeedItem]
        public var reactions: [Reaction]
        public var comments: [Comment]
        public var cancellations: [Cancellation]
        public var proposals: [SettingProposal]
        /// Who signed the Agreement (see `SeedData+Recap.swift`).
        public var signatures: [AgreementSignature]
        /// Selfie JPEGs by photo id, for photo posts that have one (`FakeSync.selfieData`).
        public var selfies: [String: Data]

        public init(group: FriendGroup, members: [Member], summaries: [SessionSummary], terms: [TermRange],
                    season: Season, posts: [FeedItem] = [], reactions: [Reaction] = [], comments: [Comment] = [],
                    cancellations: [Cancellation] = [], proposals: [SettingProposal] = [],
                    signatures: [AgreementSignature] = [], selfies: [String: Data] = [:]) {
            self.group = group
            self.members = members
            self.summaries = summaries
            self.terms = terms
            self.season = season
            self.posts = posts
            self.reactions = reactions
            self.comments = comments
            self.cancellations = cancellations
            self.proposals = proposals
            self.signatures = signatures
            self.selfies = selfies
        }

        /// The seed as the group stream delivers it (cancellations applied, sorted).
        public var snapshot: GroupSnapshot {
            var snap = GroupSnapshot(group: group, members: members, summaries: summaries, posts: posts,
                                     reactions: reactions, comments: comments, cancellations: cancellations,
                                     proposals: proposals, signatures: signatures)
            snap.normalise()
            return snap
        }
    }

    struct ClassDef {
        var id: String
        var label: String
        var weekdays: [Int] // Calendar weekday, 1 = Sunday
        var startMinute: Int
        var endMinute: Int
        var isTest = false
    }

    struct Profile {
        var member: Member
        var classIDs: [String]
        /// Probability of attending a given session.
        var reliability: Double
        /// A class this member never misses (gives the seed a ten-streak and a full term).
        var perfectClassID: String?
    }

    static let classes: [ClassDef] = [
        // An 8 a.m. class, for the early-class badges (8 a.m. Warrior, Sleep-in Specialist).
        ClassDef(id: "calc2", label: "Calculus II", weekdays: [2, 4, 6], startMinute: 8 * 60, endMinute: 8 * 60 + 50),
        ClassDef(id: "psych", label: "Intro Psych", weekdays: [3, 5], startMinute: 10 * 60, endMinute: 11 * 60 + 15),
        ClassDef(id: "span", label: "Spanish 201", weekdays: [2, 4, 6], startMinute: 11 * 60, endMinute: 11 * 60 + 50),
        ClassDef(id: "orgo", label: "Organic Chem", weekdays: [2, 4], startMinute: 13 * 60, endMinute: 14 * 60 + 15),
        ClassDef(id: "econ", label: "Econ 101", weekdays: [3, 5], startMinute: 14 * 60 + 30, endMinute: 15 * 60 + 45),
        ClassDef(id: "test-library", label: "Test: Library", weekdays: [7], startMinute: 15 * 60, endMinute: 15 * 60 + 30, isTest: true),
    ]

    static let profiles: [Profile] = [
        Profile(member: Member(id: "alex", displayName: "Alex"),
                classIDs: ["calc2", "psych", "orgo", "test-library"], reliability: 0.92, perfectClassID: "calc2"),
        Profile(member: Member(id: "sam", displayName: "Sam"),
                classIDs: ["calc2", "span", "econ"], reliability: 0.85),
        Profile(member: Member(id: "jordan", displayName: "Jordan"),
                classIDs: ["psych", "orgo", "econ"], reliability: 0.72),
        Profile(member: Member(id: "riley", displayName: "Riley"),
                classIDs: ["calc2", "psych", "span"], reliability: 0.9, perfectClassID: "psych"),
        Profile(member: Member(id: "casey", displayName: "Casey"),
                classIDs: ["span", "orgo", "econ"], reliability: 0.6),
    ]

    static let notes = [
        "Phone died, I was there. Ask Sam.",
        "Forgot to reopen the app after the update.",
        "Sat in the back row, GPS must have missed it.",
    ]

    /// Mon–Sun weeks of history unless asked otherwise, the current week included.
    public static let defaultWeeks = 6

    /// Where the history starts. The made-up timetable starts there too.
    static func firstMonday(now: Date, calendar: Calendar, weeks: Int) -> Date {
        calendar.date(byAdding: .day, value: -7 * max(0, weeks - 1),
                      to: Scoring.weekInterval(containing: now, calendar: calendar).start)!
    }

    /// - Parameters:
    ///   - now: the end of the history; only sessions that ended by `now` are produced.
    ///   - calendar: local calendar and time zone of the timetable.
    ///   - weeks: Mon–Sun weeks of history, the current week included.
    ///   - seed: RNG seed.
    public static func generate(now: Date, calendar: Calendar, weeks: Int = defaultWeeks, seed: UInt64 = 2026) -> Output {
        var rng = SplitMix64(seed: seed)
        let firstMonday = firstMonday(now: now, calendar: calendar, weeks: weeks)
        let today = calendar.startOfDay(for: now)

        // Every scheduled occurrence in range, in a fixed order: day, then class.
        var occurrences: [(def: ClassDef, start: Date, end: Date)] = []
        var day = firstMonday
        while day <= today {
            let weekday = calendar.component(.weekday, from: day)
            for def in classes where def.weekdays.contains(weekday) {
                guard let start = calendar.date(byAdding: .minute, value: def.startMinute, to: day),
                      let end = calendar.date(byAdding: .minute, value: def.endMinute, to: day),
                      end <= now else { continue }
                occurrences.append((def, start, end))
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }

        // A couple of whole-class cancellations (everyone enrolled sees them).
        let real = occurrences.indices.filter { !occurrences[$0].def.isTest }
        var cancelled = Set<Int>()
        while cancelled.count < min(2, real.count) {
            cancelled.insert(real[rng.int(below: real.count)])
        }

        var summaries: [SessionSummary] = []
        var photoNumber = 1
        for profile in profiles {
            let memberID = profile.member.id
            for (index, occ) in occurrences.enumerated() where profile.classIDs.contains(occ.def.id) {
                var s = SessionSummary(
                    id: "\(occ.def.id)-\(memberID):\(dayKey(occ.start, calendar))",
                    memberID: memberID, classID: occ.def.id, classLabel: occ.def.label,
                    scheduledStart: occ.start, scheduledEnd: occ.end,
                    minutesPresent: 0, status: .verified, isTest: occ.def.isTest)
                let scheduled = s.scheduledMinutes

                if cancelled.contains(index) {
                    s.isCancelled = true
                    s.status = .unverified
                    summaries.append(s)
                    continue
                }

                let perfect = profile.perfectClassID == occ.def.id
                let attends = perfect || rng.double() < profile.reliability
                let roll = rng.double()
                if attends {
                    if perfect || roll < 0.78 {
                        s.status = .verified
                        let arrive = occ.start.addingTimeInterval(Double(rng.int(in: -9...8)) * 60)
                        let leave = occ.end.addingTimeInterval(Double(rng.int(in: -6...6)) * 60)
                        s.minutesPresent = minutes([PresenceInterval(start: arrive, end: leave)], nil, occ)
                        if rng.double() < 0.2 {
                            s.photoID = "seed-photo-\(photoNumber)"
                            photoNumber += 1
                        }
                    } else if roll < 0.88 {
                        s.status = .estimated
                        let arrive = occ.start.addingTimeInterval(Double(rng.int(in: -5...6)) * 60)
                        s.minutesPresent = minutes([], arrive, occ)
                    } else if roll < 0.96 {
                        s.status = .lateCheckIn
                        let arrive = occ.start.addingTimeInterval(Double(rng.int(in: 10...20)) * 60)
                        let leave = occ.end.addingTimeInterval(Double(rng.int(in: -3...3)) * 60)
                        s.minutesPresent = minutes([PresenceInterval(start: arrive, end: leave)], nil, occ)
                    } else {
                        // Resolved Unverified: attended, but the tracker measured nothing.
                        s.status = .unverified
                        s.minutesPresent = 0
                        s.resolutionNote = notes[rng.int(below: notes.count)]
                    }
                } else if roll < 0.6 {
                    s.status = .missed
                    s.minutesPresent = rng.double() < 0.5 ? 0 : rng.int(in: 5...(scheduled / 2 - 1))
                } else {
                    s.status = .unverified
                }
                summaries.append(s)
            }
        }

        // Jordan's latest real session is unresolved Unverified: pending if it ended < 24 h ago.
        if let i = summaries.lastIndex(where: { $0.memberID == "jordan" && !$0.isCancelled && !$0.isTest }) {
            summaries[i].status = .unverified
            summaries[i].minutesPresent = 0
            summaries[i].resolutionNote = nil
            summaries[i].photoID = nil
        }

        shapeHistory(&summaries, firstMonday: firstMonday, now: now, calendar: calendar)
        shapeMyWeek(&summaries, now: now, calendar: calendar)
        let social = social(summaries: &summaries, now: now, calendar: calendar, firstPhotoNumber: photoNumber)
        let lastWeek = lastWeekSocial(summaries: &summaries, now: now, calendar: calendar)
        summaries += labSummaries(weeks: weeks, now: now, calendar: calendar)

        let blockBStart = calendar.date(byAdding: .day, value: 21, to: firstMonday)!
        let terms = [
            TermRange(id: "block-a", name: "Block A", start: firstMonday, end: blockBStart),
            TermRange(id: "block-b", name: "Block B", start: blockBStart,
                      end: calendar.date(byAdding: .day, value: 12 * 7, to: blockBStart)!),
        ]
        var members = profiles.map { p in
            var m = p.member
            m.pinnedPhotos = seededPins(for: m.id, summaries: summaries, now: now, calendar: calendar)
            return m
        }
        wearBadges(&members, summaries: summaries, terms: terms, now: now, calendar: calendar)
        var posts = lastWeek.posts + social.posts
        badgeOnAPhoto(&posts, members: members)
        let group = FriendGroup(
            id: "circle-1", name: "Front Row Club", memberIDs: members.map(\.id),
            agreement: "Lowest weekly % buys the group coffee on Monday. Last place of the season hosts the end-of-season dinner.")
        // Same span as the two seeded blocks: from the first seeded week to the end of Block B.
        let season = Season(id: "sample-season", name: "Sample season", start: firstMonday,
                            end: calendar.date(byAdding: .day, value: 12 * 7, to: blockBStart)!)
        return Output(group: group, members: members,
                      summaries: summaries.sorted { ($0.scheduledStart, $0.memberID) < ($1.scheduledStart, $1.memberID) },
                      terms: terms, season: season, posts: posts,
                      reactions: lastWeek.reactions + social.reactions,
                      comments: lastWeek.comments + social.comments, cancellations: social.cancellations,
                      proposals: social.proposals, signatures: signatures(now: now, calendar: calendar),
                      selfies: selfies(for: posts))
    }

    /// Profile pins: up to two photos a week (the week's first ones), pinned two hours after
    /// the class ended (never after `now`). Under the 3-a-week cap, so they pass `PinPolicy`.
    static func seededPins(for memberID: String, summaries: [SessionSummary], now: Date,
                           calendar: Calendar) -> [PinnedPhoto] {
        let photos = summaries
            .filter { $0.memberID == memberID && $0.photoID != nil && !$0.isCancelled }
            .sorted { ($0.scheduledStart, $0.id) < ($1.scheduledStart, $1.id) }
        var perWeek: [Date: Int] = [:]
        var pins: [PinnedPhoto] = []
        for s in photos {
            let week = Scoring.weekInterval(containing: s.scheduledStart, calendar: calendar).start
            guard perWeek[week, default: 0] < 2 else { continue }
            perWeek[week, default: 0] += 1
            let takenAt = s.scheduledStart.addingTimeInterval(17 * 60)
            pins.append(PinnedPhoto(photoID: s.photoID!, classLabel: s.classLabel, takenAt: takenAt,
                                    pinnedAt: max(takenAt, min(now, s.scheduledEnd.addingTimeInterval(2 * 3600)))))
        }
        return ProfilePins.normalised(pins)
    }

    static func minutes(_ intervals: [PresenceInterval], _ openSince: Date?,
                        _ occ: (def: ClassDef, start: Date, end: Date)) -> Int {
        Attendance.minutesPresent(intervals: intervals, openSince: openSince,
                                  scheduledStart: occ.start, scheduledEnd: occ.end)
    }

    static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        func pad(_ n: Int?) -> String { let v = n ?? 0; return v < 10 ? "0\(v)" : "\(v)" }
        return "\(c.year ?? 0)\(pad(c.month))\(pad(c.day))"
    }
}

/// SplitMix64: tiny, fast, and identical on every platform. Uses its own range helpers
/// (not the standard library's `random(in:using:)`, whose algorithm may change between
/// Swift versions) so seeds stay stable.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func double() -> Double { Double(next() >> 11) / Double(1 << 53) }

    /// Uniform in [0, n).
    mutating func int(below n: Int) -> Int { Int(next() % UInt64(n)) }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + int(below: range.upperBound - range.lowerBound + 1)
    }
}
