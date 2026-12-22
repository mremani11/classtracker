import Foundation
import Observation
import UIKit
import ClassDomain
import ClassSync

/// Decides when last week's recap takes over the screen: on the first open after the week closed
/// (Sunday 11:59 pm), once per Crew and week, and only if somebody had a class counted. Home keeps a
/// way back to it. The rule itself is `RecapGate` (pure, tested).
///
/// The phone first hands over what it had saved, which can be Friday's classes. So the recap opens once
/// nothing newer has come in for a few seconds (`RecapSettling`, pure, tested), and until its winner card
/// is on screen it keeps following the Crew (`RecapScreen`).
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

    /// The recap to show full screen, or nil.
    private(set) var takeover: Recap?
    /// The Crew it is about (stage 4: it waits on top of Home, where I can go to another Crew).
    private(set) var takeoverCrewID: String?
    /// A recap is about to take over, as soon as its data is up to date. Other full-screen moments wait.
    private(set) var isComing = false

    private let defaults: UserDefaults
    private let pages: WeekPageStore
    @ObservationIgnored private var settling = RecapSettling()
    @ObservationIgnored private var nextLook: Task<Void, Never>?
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
        // Back after a weekend in the background, what's in memory is as old as the saved copy.
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settling.restart() }
        }
    }

    private func key(_ groupID: String) -> String { "recap.seenWeekStart.\(groupID)" }

    /// Call when the circle's snapshot changes or the app comes to the foreground.
    func check(now: Date = .now) {
        let social = SocialModel.shared
        // Without the reactions and the bet the recap would be wrong; both arrive a moment later.
        guard social.inGroup, let snapshot = social.snapshot, snapshot.loaded == .all else { return expect(false) }
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        guard let recap = social.recap(.week, containing: lastWeek.start, at: now), recap.hasActivity else { return expect(false) }
        let groupID = snapshot.group.id
        if takeoverCrewID != groupID { takeover = nil }   // another Crew is on screen now
        let seen = defaults.object(forKey: key(groupID)) as? Date
        let opens = takeover == nil && RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: seen,
                                                                    hasActivity: recap.hasActivity)
        // Before anything is saved or shown, also when this week's recap was already watched. Fake data is
        // never old.
        if !social.isFake, let seconds = settling.wait(crewID: groupID, version: social.revision, at: now) {
            expect(opens)
            nextLook?.cancel()
            nextLook = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds + 0.05))
                if !Task.isCancelled { self?.check() }
            }
            return
        }
        savePage(RecapStory(recap: recap, snapshot: snapshot, me: social.me?.id, now: now, calendar: social.calendar).page,
                 from: snapshot, fake: social.isFake, now: now)
        guard opens else { return expect(false) }
        // A badge is on screen: it checks again when it closes.
        if BadgeCenter.shared.showing.isEmpty {
            takeover = recap
            takeoverCrewID = groupID
        }
        expect(false)
    }

    private func expect(_ coming: Bool) {
        if isComing != coming { isComing = coming }
    }

    /// The takeover was closed: don't show this week's again.
    func dismissTakeover() {
        if let recap = takeover, let groupID = takeoverCrewID {
            defaults.set(recap.interval.start, forKey: key(groupID))
        }
        takeover = nil
        takeoverCrewID = nil
    }

    /// Saves the page now, unless the saved one is better, and its photo as soon as it's loaded.
    private func savePage(_ page: WeekPage?, from snapshot: GroupSnapshot, fake: Bool, now: Date) {
        guard var page else { return }
        let saved = pages.page(crewID: page.crewID, weekID: page.weekID, fake: fake)
        let hasPosts = snapshot.posts.contains { page.weekStart <= $0.createdAt && $0.createdAt < page.weekEnd }
        if let saved, !WeekPages.mayReplace(saved, with: page, memberIDs: snapshot.group.memberIDs, hasPosts: hasPosts) {
            page = saved   // its picture may still be missing
        } else {
            pages.save(page, fake: fake)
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
