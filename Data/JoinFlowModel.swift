import Foundation
import Observation
import UserNotifications
import ClassDomain
import ClassSync

/// The joining pages' state: which one is up (`JoinFlow` decides), and what the server said.
@MainActor
@Observable
final class JoinFlowModel {
    /// Where the first time got to, so closing the app halfway goes on there.
    static let progressKey = "welcome.progress"

    private(set) var flow: JoinFlow
    /// Something is on its way to the server: the buttons wait.
    private(set) var isBusy = false
    /// What went wrong, in words, on the screen where it can be fixed.
    private(set) var problem: String?
    /// Goes up with every problem, also when it's the same one again: the phone buzzes.
    private(set) var failures = 0
    /// I'm in a Crew with the name I typed: perhaps the one an earlier screen sent, found meanwhile. Nothing is
    /// sent until I say whether I want another.
    private(set) var twin: CrewMembership?
    /// It didn't work out, but sending the same again can help. Until another screen is up.
    private(set) var canTryAgain = false
    /// The name on page 1. Filled in already for somebody who has one.
    var me = "" {
        didSet { if me != oldValue { problem = nil } }
    }
    /// Somebody who already has a name doesn't get asked. Stays as it was when the page opened.
    let asksMyName: Bool
    /// Goes up when a button was tapped without my name: the cursor goes to its field.
    private(set) var nameRequests = 0

    let actions: CrewActions
    /// This screen asked the server for a Crew. One that turns up later is then the one being made here.
    @ObservationIgnored private var hasSentCrew = false
    @ObservationIgnored private var typed: String?
    /// I do want another Crew with this name.
    @ObservationIgnored private var nameForAnother: String?
    /// Found before this screen opened: not the one being made here.
    @ObservationIgnored private let foundEarlier: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let hasClassesNow: @MainActor () -> Bool

    /// `way`: from inside the app; nil the first time.
    init(_ way: JoinFlow.Way?, crews: CrewList? = nil, actions: CrewActions? = nil, defaults: UserDefaults = .standard,
         hasClasses: @escaping @MainActor () -> Bool = { Reminders.hasClasses() }) {
        let actions = actions ?? CrewActions.make()
        self.actions = actions
        foundEarlier = actions.finished()?.groupID
        self.defaults = defaults
        self.hasClassesNow = hasClasses
        let start: JoinFlow
        if let way {
            start = JoinFlow(way)
        } else {
            let saved = SavedJSON.read(JoinFlow.self, key: Self.progressKey, from: defaults)
            start = JoinFlow.resuming(saved, crews: crews ?? SyncProvider.shared.crews, hasClasses: hasClasses())
        }
        flow = start
        let known = actions.myName()
        asksMyName = CircleNames.displayName(known) == nil
        me = asksMyName ? start.myName ?? known : known
    }

    var hasClasses: Bool { hasClassesNow() }
    /// The app is in front again: perhaps the Crew whose answer was lost got there after all.
    func goOn() async {
        guard isWaitingForCrew, !isBusy, twin == nil else { return }
        let found = await actions.finishStarted()
        if let crew = found ?? foundCrew { goOn(with: crew) }
    }

    /// Somebody else found it (`RootView` looks too): this screen goes on with it.
    func pickUpFinished() {
        if let crew = foundCrew { goOn(with: crew) }
    }

    /// By itself, so not while something is on its way or a question is open: `enter` picks the Crew up then.
    private func goOn(with crew: CrewMembership) {
        guard isWaitingForCrew, !isBusy, twin == nil, !hasUnsentName(for: crew) else { return }
        change { $0.entered(crew, hasClasses: hasClasses) }
    }

    /// Something else was typed than what was sent. Then nothing moves by itself: the button does, and takes it
    /// along. The Crew found has the name sent last (`SyncProvider.finishStartedCrew`); `flow.crewName` can be
    /// one that never got past the question about a second Crew with that name.
    private func hasUnsentName(for crew: CrewMembership) -> Bool {
        let field = flow.step == .nameCrew ? typed.map { CircleNames.groupName($0) ?? "" } : nil
        let name = field ?? flow.crewName
        if name != crew.groupName, !(name.isEmpty && flow.crewName.isEmpty) { return true }
        return asksMyName && CircleNames.displayName(me) ?? "" != actions.myName()
    }

    private var foundCrew: CrewMembership? {
        actions.finished().flatMap { $0.groupID == foundEarlier ? nil : $0 }
    }

    /// In the first time a Crew that turns up is always the one being made; in a screen opened later only when
    /// that screen sent one, as it could be from an earlier screen that was closed.
    private var isWaitingForCrew: Bool { flow.crew == nil && flow.way == .start && (flow.isFirstTime || hasSentCrew) }

    // MARK: Buttons

    func choose(_ way: JoinFlow.Way) {
        guard knowsMe() else { return }
        change { $0.choose(way, me: me) }
    }

    func back() {
        guard !isBusy else { return }
        change { $0.back() }
    }

    func name(_ raw: String) {
        guard !isBusy, knowsMe() else { return }
        var same = flow
        if hasNewName, same.name(raw, me: me, hasClasses: hasClasses) == .moved {
            return send {
                try await self.saveMyName()
                self.change { $0.name(raw, me: self.me, hasClasses: self.hasClasses) }
            }
        }
        switch change({ $0.name(raw, me: me, hasClasses: hasClasses) }) {
        case .invalid:
            fail(Self.isEmpty(raw) ? "Give your crew a name first." : "Crew names have up to \(CircleNames.maxGroupName) characters.")
        case .moved: break
        case .enter:
            send {
                try await self.saveMyName()
                try await self.enter()
            }
        }
    }

    func find(_ code: String) {
        guard !isBusy, knowsMe() else { return }
        var same = flow
        if same.isIn(code, hasClasses: hasClasses) {
            guard hasNewName else {
                change { $0.isIn(code, hasClasses: hasClasses) }
                return
            }
            return send {
                try await self.saveMyName()
                self.change { $0.isIn(code, hasClasses: self.hasClasses) }
            }
        }
        send {
            if let mine = try await self.actions.find(code) {
                try await self.saveMyName()
                self.change { $0.entered(mine, wasIn: true, hasClasses: self.hasClasses) }
            } else if self.change({ $0.found(code, me: self.me) }) == .enter {
                try await self.saveMyName()
                try await self.enter()
            }
        }
    }

    func say(_ words: String?) {
        if let words { fail(words) } else { problem = nil }
    }

    /// Goes on with the Crew I have.
    func open(_ crew: CrewMembership) {
        twin = nil
        actions.show(crew)
        change { $0.entered(crew, wasIn: true, hasClasses: hasClasses) }
    }

    /// A second Crew with the same name.
    func startAnother() {
        twin = nil
        nameForAnother = flow.crewName
        send { try await self.enter() }
    }

    func forgetTwin() { twin = nil }

    /// The Crew's name in its field changed.
    func typing(_ name: String) {
        typed = name
        problem = nil
    }

    /// The import or the class editor closed.
    func timetableClosed() { change { $0.afterTimetable(hasClasses: hasClasses) } }

    /// On from "You're already in".
    func goOnFromMyCrew() { change { $0.goOn(hasClasses: hasClasses) } }

    func finish() { change { $0.finish() } }

    // MARK: Inside

    private func fail(_ words: String) {
        problem = words
        failures += 1
    }

    /// My name can be used. Without one the cursor goes to its field.
    private func knowsMe() -> Bool {
        if CircleNames.displayName(me) != nil { return true }
        if Self.isEmpty(me) {
            problem = nil
            nameRequests += 1
        } else {
            fail("Names have up to \(CircleNames.maxDisplayName) characters.")
        }
        return false
    }

    /// Typed here, and my Crews don't have it yet.
    private var hasNewName: Bool { CircleNames.displayName(me) != actions.myName() }

    /// Before the Crew gets me, so nobody is in it without a name. Also before going on with one I'm in.
    private func saveMyName() async throws {
        if hasNewName { try await actions.saveName(me) }
    }

    private func enter() async throws {
        if let mine = flow.crewToRename {
            // Another Crew of mine can have that name.
            if nameForAnother != flow.crewName, let other = actions.named(flow.crewName, mine.groupID) {
                twin = other
                return
            }
            let named = actions.rename(mine, flow.crewName)
            change { $0.entered(named, hasClasses: hasClasses) }
        } else if flow.way == .code {
            let crew = try await actions.join(flow.inviteCode)
            change { $0.entered(crew, hasClasses: hasClasses) }
        } else {
            // It got there between the last try and this one: never a second Crew.
            let found = isWaitingForCrew ? foundCrew : nil
            if let found, found.groupName == flow.crewName {
                change { $0.entered(found, hasClasses: hasClasses) }
                return
            }
            if nameForAnother != flow.crewName, let mine = actions.named(flow.crewName, found?.groupID) {
                twin = mine
                return
            }
            if let found {
                let named = actions.rename(found, flow.crewName)
                change { $0.entered(named, hasClasses: hasClasses) }
                return
            }
            hasSentCrew = true
            let crew = try await actions.create(flow.crewName)
            change { $0.entered(crew, hasClasses: hasClasses) }
        }
    }

    private func send(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        problem = nil
        canTryAgain = false
        isBusy = true
        Task {
            do {
                try await work()
            } catch {
                fail(SyncTrouble.message(for: error, what: flow.way == .code ? "join" : "create", defaults: defaults))
                canTryAgain = SyncTrouble.canTryAgain(after: error)
                TrackingLog.write("circle.error", ["err": "\(error)"])
            }
            isBusy = false
        }
    }

    @discardableResult
    private func change<T>(_ edit: (inout JoinFlow) -> T) -> T {
        var next = flow
        let answer = edit(&next)
        if next.step != flow.step {
            problem = nil
            canTryAgain = false
            typed = nil
        }
        flow = next
        save()
        return answer
    }

    private func save() {
        guard flow.isFirstTime else { return }
        if flow.step == .finished {
            defaults.removeObject(forKey: Self.progressKey)
        } else if let data = try? JSONEncoder().encode(flow) {
            defaults.set(data, forKey: Self.progressKey)
        }
    }

    private static func isEmpty(_ raw: String) -> Bool { raw.allSatisfy(\.isWhitespace) }
}

/// The iPhone's question about notifications.
enum Reminders {
    /// A class that still meets is in the timetable. Read from the tracker, which gets every change.
    @MainActor
    static func hasClasses(now: Date = .now) -> Bool {
        let today = Calendar.current.startOfDay(for: now)
        return TrackingEngine.shared.schedule.meetings.contains { !$0.isTest && $0.termEnd >= today }
    }

    /// Nobody answered it yet. iOS asks only once.
    static func canAsk() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }

    @MainActor
    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        ClassReminders.reschedule()   // the classes are in already
    }
}
