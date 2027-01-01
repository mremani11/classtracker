import Foundation
import Observation
import UIKit
import ClassDomain
import ClassSync

/// Last week's recap: it waits on top of Home from the first open after the week closed (Sunday 11:59 pm)
/// until I've watched it, once per Crew and week, and only if somebody had a class counted. When it waits,
/// makes place for a newer one, and is really on screen is `RecapTurn` (pure, tested).
///
/// The phone first hands over what it had saved, which can be Friday's classes. So the recap starts to wait
/// once nothing newer has come in for a few seconds (`RecapSettling`, pure, tested). From then on it follows
/// the Crew: on Home with every newer version, and once open until its winner card is on screen
/// (`RecapScreen`).
///
/// It also saves last week's page on this phone (`WeekPageStore`), whether or not the recap is watched.
/// It waits for the same quiet moment: a page made from Friday's data that names somebody who has left
/// since could never be corrected. Until the next week ends the saved page follows late changes (an
/// "Unsure" class settled on Monday, a photo that arrives late), except to a worse one
/// (`WeekPages.mayReplace`); after that it stays as it is.
@MainActor
@Observable
final class RecapCenter {
    static let shared = RecapCenter()

    /// What waits on Home, and what is open.
    private(set) var turn = RecapTurn()

    private let defaults: UserDefaults
    private let pages: WeekPageStore
    @ObservationIgnored private var settling = RecapSettling()
    @ObservationIgnored private var nextLook: Task<Void, Never>?
    /// Last week is still coming in: a recap may start to wait in a moment.
    @ObservationIgnored private var isSettling = false
    /// The newest page of each week that may be saved: the store keeps the previous photo of the week
    /// until the new one's picture is here.
    @ObservationIgnored private var newest: [String: WeekPage] = [:]
    /// When each photo of the week was last asked for: a photo that can't be loaded is tried again
    /// later, not on every snapshot.
    @ObservationIgnored private var photoTries: [String: Date] = [:]
    private static let photoRetry: TimeInterval = 600

    init(defaults: UserDefaults = .standard, pages: WeekPageStore? = nil) {
        self.defaults = defaults
        self.pages = pages ?? .shared
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        }
    }

    /// Back from the background: what's in memory is as old as the saved copy.
    func cameBack() { settling.restart() }

    /// Real Crews' classes come in bit by bit; made-up ones are never old. Replaceable for tests.
    @ObservationIgnored var comesInBitByBit: @MainActor () -> Bool = RecapCenter.liveComesInBitByBit

    static func liveComesInBitByBit() -> Bool { !SocialModel.shared.isFake }

    private func key(_ groupID: String) -> String { "recap.seenWeekStart.\(groupID)" }

    /// Watched already, or a later one.
    func hasWatched(_ weekStart: Date, crewID: String) -> Bool {
        lastWatched(crewID: crewID).map { $0 >= weekStart } ?? false
    }

    /// The start of the latest week whose recap I watched there.
    func lastWatched(crewID: String) -> Date? { defaults.object(forKey: key(crewID)) as? Date }

    /// Call when the circle's snapshot changes or the app comes to the foreground.
    func check(now: Date = .now) {
        YearbookCenter.shared.check(now: now)
        isSettling = false
        nextLook?.cancel()   // this is that look, or a newer one
        let social = SocialModel.shared
        if DataFlags.showsExamples {   // nobody's week: nothing to celebrate
            change { $0.update(crewID: nil, lastWeek: Recaps.lastFinishedWeek(before: now, calendar: social.calendar), recap: nil, seen: nil,
                               isSettled: false) }
            return
        }
        let crewID = social.selectedCrewID
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        // Without the reactions and the bet the recap would be wrong; both arrive a moment later.
        let snapshot = social.snapshot.flatMap { social.inGroup && $0.group.id == crewID && $0.loaded == .all ? $0 : nil }
        let recap = snapshot == nil ? nil : social.recap(.week, containing: lastWeek.start, at: now)
        let hasActivity = recap?.hasActivity ?? false
        // Also when this week's recap was already watched: the page is saved after it.
        let wait = !comesInBitByBit() || !hasActivity ? nil
            : settling.wait(crewID: crewID ?? "", version: social.revision, at: now)
        change {
            $0.update(crewID: crewID, lastWeek: lastWeek, recap: recap,
                      seen: crewID.flatMap { lastWatched(crewID: $0) }, isSettled: wait == nil)
        }
        if let wait {
            isSettling = true
            nextLook = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait + 0.05))
                if !Task.isCancelled { self?.check() }
            }
            return
        }
        guard let snapshot, let recap, hasActivity else { return }
        savePage(RecapStory(recap: recap, snapshot: snapshot, me: social.me?.id, now: now, calendar: social.calendar).page,
                 from: snapshot, fake: social.isFake, now: now)
    }

    /// Redraws only when something is really different.
    private func change(_ edit: (inout RecapTurn) -> Void) {
        var next = turn
        edit(&next)
        if next != turn { turn = next }
    }

    // MARK: On Home

    /// The recap that waits on top of Home now. Only the Crew on screen's: the others have no last week here.
    func onHome(now: Date = .now) -> RecapTurn.Card? {
        let social = SocialModel.shared
        guard let card = turn.waiting, card.crewID == social.selectedCrewID, card.crewID == social.snapshot?.group.id,
              card.recap.interval.start == Recaps.lastFinishedWeek(before: now, calendar: social.calendar).start else { return nil }
        return card
    }

    /// On top of Home, as `HomeTab` shows it, or about to be: a new badge lets it go first (`OpeningTurn`).
    func goesFirst(at now: Date) -> Bool {
        isSettling || onHome(now: now).map { RecapTurn.isOnHome(weekEnd: $0.recap.interval.end, at: now) } ?? false
    }

    // MARK: Full screen

    /// I tapped it on Home, or at the end of Stories. Not while something else is just coming up: Stories over Home,
    /// or the camera.
    func open(_ card: RecapTurn.Card, fromStories: Bool = false, now: Date = .now) {
        let screen = ScreenTurn.current
        guard !screen.camera, !screen.other, fromStories == (TabRouter.shared.stories != nil) else { return }
        // One that was asked for and never came up: it comes after this.
        BadgeCenter.shared.standAside()
        change { $0.open(card, at: now) }
    }

    /// It was asked for and never came up.
    func giveUp() { change { $0.giveUp(at: .now) } }

    /// It's on screen.
    func cameUp() { change { $0.cameUp() } }

    /// I closed it: don't show this week's again.
    func close() { close(watched: true) }

    /// Something more urgent closed it: it goes on waiting on Home.
    func interrupted() { close(watched: false) }

    private func close(watched: Bool) {
        guard turn.open != nil else { return }
        var seen: RecapTurn.Card?
        change { seen = $0.close(watched: watched && FakePreview.home != .recap) }   // the made-up state stays
        if let seen {
            remember(seen)
            BadgeCenter.shared.sawAFullScreen()
        }
        BadgeCenter.shared.lookAgain()
    }

    /// I played it at the end of Stories.
    func watched(_ card: RecapTurn.Card) {
        guard FakePreview.home != .recap else { return }   // the made-up state stays
        change { $0.watched(card) }
        remember(card)
        BadgeCenter.shared.sawAFullScreen()
    }

    private func remember(_ card: RecapTurn.Card) { defaults.set(card.recap.interval.start, forKey: key(card.crewID)) }

    /// Saves the page now, unless the saved one is better, and its photo as soon as it's loaded.
    private func savePage(_ page: WeekPage?, from snapshot: GroupSnapshot, fake: Bool, now: Date) {
        guard var page else { return }
        let saved = pages.page(crewID: page.crewID, weekID: page.weekID, fake: fake)
        let hasPosts = snapshot.posts.contains { page.weekStart <= $0.createdAt && $0.createdAt < page.weekEnd }
        if let saved, !WeekPages.mayReplace(saved, with: page, memberIDs: snapshot.group.memberIDs, hasPosts: hasPosts) {
            page = saved   // its picture may still be missing
        } else {
            // The saved one is there but can't be read now: it may be the better one. Later.
            guard pages.save(page, fake: fake) else { return }
        }
        let id = "\(fake)|\(page.id)"
        newest[id] = page
        guard let photoID = page.photo?.photoID, pages.needsPhoto(page, fake: fake) else { return }
        if let last = photoTries[photoID], now.timeIntervalSince(last) < Self.photoRetry { return }
        photoTries[photoID] = now
        let crewID = page.crewID
        Task {
            guard let data = await Self.photo(photoID, in: crewID) else { return }
            // Only if it's still the photo of the week.
            guard let current = newest[id], current.photo?.photoID == photoID else { return }
            pages.save(current, photo: data, fake: fake)
        }
    }

    /// Mine in the archive's size, a friend's as shared.
    private static func photo(_ photoID: String, in crewID: String) async -> Data? {
        if let mine = PhotoStore.shared.record(sharedPhotoID: photoID),
           let data = PhotoStore.shared.data(for: mine, variant: .archive) { return data }
        return await SocialModel.shared.image(photoID, in: crewID)?.jpegData(compressionQuality: 0.9)
    }
}
