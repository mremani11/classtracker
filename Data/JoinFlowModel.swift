import Foundation
import Observation
import UIKit
import UserNotifications
import ClassDomain
import ClassSync

/// The joining screens' state: which one is up (`JoinFlow` decides), and what the server said.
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
    /// It didn't work out, but sending the same again can help. Until another screen is up.
    private(set) var canTryAgain = false
    /// My picture as taken just now, sharper than the small one that is saved.
    private(set) var largePicture: UIImage?
    /// Goes up with every new picture: the dot drops in again.
    private(set) var pictures = 0

    let actions: CrewActions
    /// This screen asked the server for a Crew. One that turns up later is then the one being made here.
    @ObservationIgnored private var hasSentCrew = false
    @ObservationIgnored private var typed: String?
    /// Found before this screen opened: not the one being made here.
    @ObservationIgnored private let foundEarlier: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let hasClassesNow: @MainActor () -> Bool
    @ObservationIgnored private let canAskForReminders: @MainActor () async -> Bool
    @ObservationIgnored private let picture: @MainActor () -> Data?

    /// `way`: from inside the app; nil the first time.
    init(_ way: JoinFlow.Way?, crews: CrewList? = nil, actions: CrewActions? = nil, defaults: UserDefaults = .standard,
         picture: @escaping @MainActor () -> Data? = { ProfilePictureStore.shared.data },
         hasClasses: @escaping @MainActor () -> Bool = { Reminders.hasClasses() },
         canAskForReminders: @escaping @MainActor () async -> Bool = { await Reminders.canAsk() }) {
        let actions = actions ?? CrewActions.make()
        self.actions = actions
        foundEarlier = actions.finished()?.groupID
        self.defaults = defaults
        self.picture = picture
        self.hasClassesNow = hasClasses
        self.canAskForReminders = canAskForReminders
        if let way {
            flow = JoinFlow(way)
        } else {
            let saved = SavedJSON.read(JoinFlow.self, key: Self.progressKey, from: defaults)
            flow = JoinFlow.resuming(saved, crews: crews ?? SyncProvider.shared.crews)
        }
    }

    var hasClasses: Bool { hasClassesNow() }
    var hasPicture: Bool { picture() != nil }
    /// Then the picture and name screen is skipped.
    private var knowsMe: Bool { hasPicture && CircleNames.displayName(actions.myName()) != nil }

    /// The app is in front again: perhaps the Crew whose answer was lost got there after all.
    func goOn() async {
        guard isWaitingForCrew, !isBusy else { return }
        let found = await actions.finishStarted()
        // Busy by now: `enter` picks it up.
        guard isWaitingForCrew, !isBusy, !hasUnsentName, let crew = found ?? foundCrew else { return }
        enter(found: crew)
    }

    /// Somebody else found it (`RootView` looks too): this screen goes on with it.
    func pickUpFinished() {
        guard isWaitingForCrew, !isBusy, !hasUnsentName, let crew = foundCrew else { return }
        enter(found: crew)
    }

    /// Under the name sent last, like `CircleService.create`: the one that arrived can be from an earlier try.
    private func enter(found crew: CrewMembership) {
        let name = flow.crewName
        let named = name.isEmpty || name == crew.groupName ? crew : actions.rename(crew, name)
        change { $0.entered(named) }
    }

    /// Something else is in the field than what was sent. Then nothing moves by itself: the button does, and
    /// takes it along.
    private var hasUnsentName: Bool {
        guard let typed else { return false }
        switch flow.step {
        case .nameCrew: return CircleNames.groupName(typed) ?? "" != flow.crewName
        case .you: return CircleNames.displayName(typed) ?? "" != actions.myName()
        default: return false
        }
    }

    private var foundCrew: CrewMembership? {
        actions.finished().flatMap { $0.groupID == foundEarlier ? nil : $0 }
    }

    /// In the first time a Crew that turns up is always the one being made; in a screen opened later only when
    /// that screen sent one, as it could be from an earlier screen that was closed.
    private var isWaitingForCrew: Bool { flow.crew == nil && flow.way == .start && (flow.isFirstTime || hasSentCrew) }

    // MARK: Buttons

    func choose(_ way: JoinFlow.Way) { change { $0.choose(way) } }

    func back() {
        guard !isBusy else { return }
        change { $0.back() }
    }

    func name(_ raw: String) {
        switch change({ $0.name(raw, knowsMe: knowsMe) }) {
        case .invalid:
            problem = Self.isEmpty(raw) ? "Give your crew a name first." : "Crew names have up to \(CircleNames.maxGroupName) characters."
        case .moved: break
        case .enter: send { try await self.enter() }
        }
    }

    func find(_ code: String) {
        send {
            if let mine = try await self.actions.find(code) {
                self.change { $0.entered(mine, wasIn: true) }
            } else if self.change({ $0.found(code, knowsMe: self.knowsMe) }) == .enter {
                try await self.enter()
            }
        }
    }

    func sitDown(as name: String) {
        guard flow.sitDown(as: name) == .enter else {
            problem = Self.isEmpty(name) ? "Type your name first." : "Names have up to \(CircleNames.maxDisplayName) characters."
            return
        }
        send {
            if CircleNames.displayName(name) != self.actions.myName() { try await self.actions.saveName(name) }
            try await self.enter()
        }
    }

    func use(_ image: UIImage?) {
        guard let image, let jpeg = ProfilePicture.make(from: image) else {
            problem = "That picture couldn’t be used. Try another one."
            return
        }
        problem = nil
        largePicture = ProfilePicture.large(from: image)
        SocialModel.shared.setProfilePicture(jpeg)
        pictures += 1
    }

    func say(_ words: String?) { problem = words }

    /// The name in this screen's field changed.
    func typing(_ name: String) {
        typed = name
        problem = nil
    }

    func inviteSent() { change { $0.inviteSent() } }

    /// The timetable screens closed; or "Done", when my classes are in already.
    func timetableClosed() async {
        let ask = await canAskForReminders()
        change { $0.afterTimetable(hasClasses: hasClasses, canAskForReminders: ask) }
    }

    func finish() { change { $0.finish() } }

    // MARK: Inside

    private func enter() async throws {
        if flow.way == .code {
            let crew = try await actions.join(flow.inviteCode)
            change { $0.entered(crew) }
        } else {
            // It got there between the last try and this one: never a second Crew.
            if isWaitingForCrew, let crew = foundCrew {
                enter(found: crew)
                return
            }
            hasSentCrew = true
            let crew = try await actions.create(flow.crewName)
            change { $0.entered(crew) }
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
                problem = SyncTrouble.message(for: error, what: flow.way == .code ? "join" : "create", defaults: defaults)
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

    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }
}
