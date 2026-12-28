import Foundation
import Observation
import SwiftData
import SwiftUI
import ClassDomain
import ClassSync

/// The first day: what this phone knows, for the rules in `FirstStep`, `TimetableState` and `Unlocks`.
@MainActor
enum FirstDay {
    /// - Parameter lookingAhead: also find the next class (a walk through the term when none is near).
    static func timetable(now: Date, lookingAhead: Bool = true) -> TimetableState {
        let next = lookingAhead ? nextClass(now: now) : nil
        if DataFlags.useFakeData { return FakePreview.home == .firstClasses ? .none : .has(next: next) }
        let schedule = TrackingEngine.shared.schedule
        let counts = DataFlags.countTestClasses
        return .decide(canBeRead: canBeRead(schedule),
                       lastDays: schedule.meetings.filter { counts || !$0.isTest }.map(\.termEnd),
                       today: Calendar.current.startOfDay(for: now), next: next)
    }

    /// My next class that will be on, up to four months ahead: a timetable can be brought in long before the term.
    private static func nextClass(now: Date) -> PlannedClass? {
        let cancelled = CrewScreens.myCancelledClasses
        let near = now.addingTimeInterval(8 * 86_400), far = now.addingTimeInterval(120 * 86_400)
        for part in [DateInterval(start: now, end: near), DateInterval(start: near, end: far)] {
            let next = NotOnThisWeekStore.classes(in: part, now: now)
                .filter { $0.scheduledStart > now && !$0.notOnThisWeek && !cancelled.contains($0.id) }
                .min { $0.scheduledStart < $1.scheduledStart }
            if let next { return next }
        }
        return nil
    }

    /// False as well when the classes are there but the tracker, whose copy all screens read, hasn't got them.
    private static func canBeRead(_ schedule: Schedule) -> Bool {
        let store = TimetableStore.shared
        guard !TrackingEngine.shared.isSavedDataUnread, !store.cannotReadDayTimes, let container = store.container else { return false }
        guard schedule.meetings.isEmpty else { return true }
        // Empty, or there and not readable.
        guard AppGroup.defaults.data(forKey: "schedule.v1") == nil
                || SavedJSON.read(Schedule.self, key: "schedule.v1", from: AppGroup.defaults) != nil else { return false }
        let saved = try? container.mainContext.fetchCount(FetchDescriptor<TimetableClass>(predicate: #Predicate { $0.archivedAt == nil }))
        return saved == 0
    }

    /// The step for an empty Home. `crews`: those on screen, all loaded.
    static func step(crews: [CrewLook], now: Date) -> FirstStep {
        let isFake = SocialModel.shared.isFake
        return FirstStep.decide(timetable: timetable(now: now), classOn: CheckInStatus.current(now: now).occurrence?.meeting.className,
                                crews: crews.map {
                                    FirstStep.Crew(id: $0.id, memberCount: $0.memberIDs.count,
                                                   isInviteSent: !isFake && InvitesSent.shared.crewIDs.contains($0.id))
                                })
    }

    // MARK: Me

    /// My percentage and streaks are worth showing. False while they load: then they fade in.
    static func showsNumbers(crew: CrewLook?, now: Date) -> Bool {
        guard !FakePreview.home.isFirstDay, let me = CrewScreens.myID ?? AppDataModel.shared.stats?.me.id else { return false }
        return Unlocks.numbers(memberID: me, sessions: crew?.sessions ?? [], at: now)
            || Unlocks.numbers(memberID: AppDataModel.shared.stats?.me.id ?? me, sessions: Array(AppDataModel.shared.mySessions.values), at: now)
    }

    /// The badges on Me. Nil while they load.
    static func badges(now: Date, calendar: Calendar) -> Unlocks.BadgeEntry? {
        let model = AppDataModel.shared
        guard !FakePreview.home.isFirstDay, let stats = model.stats else { return nil }
        let known = model.mySessions
        let month = Scoring.monthInterval(containing: now, calendar: calendar)
        let week = Scoring.weekInterval(containing: now, calendar: calendar)
        func coming(_ interval: DateInterval) -> Int {
            NotOnThisWeekStore.classes(in: interval, now: now, calendar: calendar)
                .filter { $0.scheduledEnd > now && !$0.notOnThisWeek && !$0.isTest && known[$0.id] == nil }.count
        }
        return Unlocks.badges(stats.badges, worn: SocialModel.shared.wornBadges(stats.me.id), memberID: stats.me.id,
                              sessions: Array(known.values), coming: (coming(week), coming(month)), calendar: calendar, at: now)
    }
}

/// The Crews I sent an invite for or copied the code of, so an empty Home doesn't keep asking. Only on this phone.
@MainActor
@Observable
final class InvitesSent {
    static let shared = InvitesSent()
    static let key = "home.invitesSent"

    private(set) var crewIDs: Set<String>
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        crewIDs = Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    func mark(_ crewID: String) {
        guard crewIDs.insert(crewID).inserted else { return }
        defaults.set(crewIDs.sorted(), forKey: Self.key)
    }
}

/// The words on an empty Home and an empty week on Me.
struct FirstStepWords: Equatable {
    var kicker = ""
    var title: String
    var sub: String
    var button: String?

    static let noCrew = FirstStepWords(title: "You’re not in a Crew yet", sub: "Your friends’ photos and the board live there.",
                                       button: "Join or start a Crew")

    /// - Parameter crews: those on screen, by id.
    static func make(_ step: FirstStep, crews: [(id: String, name: String)], now: Date, calendar: Calendar) -> FirstStepWords {
        switch step {
        case .classIsOn(let label):
            return FirstStepWords(kicker: "Happening now", title: "\(label) is on", sub: "Nobody has posted yet this week. Be the first.")
        case .addClasses(newTerm: false):
            return FirstStepWords(kicker: "First things first", title: "When are you in class?",
                                  sub: crews.count == 1 ? "So \(crews[0].name) knows when to look for you."
                                      : "So your Crews know when to look for you.",
                                  button: "Add my classes")
        case .addClasses(newTerm: true):
            return FirstStepWords(kicker: "New term", title: "Your old classes are over",
                                  sub: "Bring in the new ones and you’re back in it.", button: "Add my classes")
        case .invite(let id):
            let name = crews.first { $0.id == id }?.name ?? "your Crew"
            return FirstStepWords(kicker: "Just you in \(name)", title: "It’s quiet in here", sub: "A race needs two. Save your friends a seat.",
                                  button: "Invite friends to \(name)")
        case .nextClass(let next):
            let isThisWeek = Scoring.weekInterval(containing: now, calendar: calendar).contains(next.scheduledStart)
            return FirstStepWords(kicker: "Next up", title: "\(next.classLabel), \(when(next.scheduledStart, now: now, calendar: calendar))",
                                  sub: isThisWeek ? "The first photo of the week goes right here. Make it yours."
                                      : "Until then, enjoy the quiet. Your first photo goes right here.")
        case .wait:
            return FirstStepWords(kicker: "This week", title: "No photos yet this week", sub: "The first one from class shows up here.")
        }
    }

    /// "today at 13:00", "tomorrow at 9:00", "on Monday at 9:00", or the day when it's a week or more away.
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ..<1: return "today at \(CrewCopy.time(date))"
        case 1: return "tomorrow at \(CrewCopy.time(date))"
        case 2..<7: return "on \(CrewCopy.weekday(date)) at \(CrewCopy.time(date))"
        default: return "on \(date.formatted(.dateTime.day().month(.wide)))"
        }
    }

    /// Me, in a week without a class: what to say, and the button if there's something to do.
    static func emptyWeek(_ timetable: TimetableState, now: Date, calendar: Calendar) -> (text: String, button: String?) {
        switch timetable {
        case .none: return ("Your week goes here: a square for every class, with the photo you took in it.", "Add my classes")
        case .over: return ("Your old classes are over. Bring in the new ones and you’re back in it.", "Add my classes")
        case .unknown: return ("Your timetable can’t be opened right now.", "Try again")
        case .has(let next?):
            return ("Nothing on this week. \(next.classLabel) is next, \(when(next.scheduledStart, now: now, calendar: calendar)).", nil)
        case .has(nil): return ("Nothing on this week. Enjoy it.", nil)
        }
    }
}

// MARK: - Adding classes from Home or Me

/// The timetable screens over everything, then once the question about reminders, as after joining.
private struct AddsClasses: ViewModifier {
    @Binding var isPresented: Bool
    @State private var askingForReminders = false

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.fullScreenCover(isPresented: $isPresented, onDismiss: closed) {
                    TimetableImportFlow { isPresented = false }
                }
            }
            .background {
                Color.clear.sheet(isPresented: $askingForReminders) {
                    RemindersPage { askingForReminders = false }.tendanceTheme()
                }
            }
    }

    private func closed() {
        AppDataModel.shared.reload()
        guard Reminders.hasClasses() else { return }
        Task { if await Reminders.canAsk() { askingForReminders = true } }
    }
}

extension View {
    func addsClasses(isPresented: Binding<Bool>) -> some View { modifier(AddsClasses(isPresented: isPresented)) }
}

// MARK: - Fake data

extension FakePreview.Home {
    /// Nobody has posted or been to class.
    var isFirstDay: Bool { self == .firstClasses || self == .firstInvite || self == .firstPhoto }
    /// In one Crew, with nobody else in it.
    var isAlone: Bool { self == .firstClasses || self == .firstInvite }
}

@MainActor
extension FakePreview {
    /// The made-up Crews on their first day; unchanged in every other state.
    static func firstDay(_ crews: [CrewLook]) -> [CrewLook] {
        guard home.isFirstDay else { return crews }
        return (home.isAlone ? Array(crews.prefix(1)) : crews).map { firstDay($0) }
    }

    static func firstDay(_ crew: CrewLook) -> CrewLook {
        guard home.isFirstDay, let old = crew.snapshot else { return crew }
        let me = CrewScreens.myID, calendar = SocialModel.shared.calendar
        var group = old.group
        if home.isAlone { group.memberIDs = group.memberIDs.filter { $0 == me } }
        let board = Scoring.weeklyLeaderboard(memberIDs: group.memberIDs, sessions: [], weekContaining: .now, calendar: calendar, at: .now)
        return CrewLook(id: crew.id, name: crew.name, snapshot: GroupSnapshot(group: group, members: old.members, summaries: []), sessions: [],
                        board: board, standing: me.flatMap { Standings.standing(of: $0, in: board) }, photos: [], unseen: 0)
    }
}
