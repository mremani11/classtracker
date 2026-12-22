import Foundation
import Observation
import UIKit
import ClassDomain
import ClassSync

/// Decides when last week's recap takes over the screen: on the first open after the week closed
/// (Sunday 11:59 pm), once per Crew and week, and only if somebody had a class counted. Home keeps a
/// way back to it. The rule itself is `RecapGate` (pure, tested).
///
/// It also saves last week's page on this phone (`WeekPageStore`), whether or not the recap is watched.
/// Until the next week ends the saved page follows late changes (an "Unsure" class settled on Monday,
/// a photo that arrives late); after that it stays as it is.
@MainActor
@Observable
final class RecapCenter {
    static let shared = RecapCenter()

    /// The recap to show full screen, or nil.
    private(set) var takeover: Recap?

    private let defaults: UserDefaults
    private let pages: WeekPageStore
    /// When each photo of the week was last asked for: a photo that can't be loaded is tried again
    /// later, not on every snapshot.
    @ObservationIgnored private var photoTries: [String: Date] = [:]
    private static let photoRetry: TimeInterval = 600

    init(defaults: UserDefaults = .standard, pages: WeekPageStore? = nil) {
        self.defaults = defaults
        self.pages = pages ?? .shared
    }

    private func key(_ groupID: String) -> String { "recap.seenWeekStart.\(groupID)" }

    /// Call when the circle's snapshot changes or the app comes to the foreground.
    func check(now: Date = .now) {
        let social = SocialModel.shared
        // Without the reactions and the bet the recap would be wrong; both arrive a moment later.
        guard takeover == nil, social.inGroup, let snapshot = social.snapshot, snapshot.loaded == .all else { return }
        let lastWeek = Recaps.lastFinishedWeek(before: now, calendar: social.calendar)
        guard let recap = social.recap(.week, containing: lastWeek.start, at: now), recap.hasActivity else { return }
        savePage(RecapStory(recap: recap, snapshot: snapshot, me: social.me?.id, now: now, calendar: social.calendar).page,
                 fake: social.isFake, now: now)

        let groupID = snapshot.group.id
        let seen = defaults.object(forKey: key(groupID)) as? Date
        guard BadgeCenter.shared.showing.isEmpty,
              RecapGate.shouldShowTakeover(lastWeekStart: lastWeek.start, seenWeekStart: seen,
                                           hasActivity: recap.hasActivity) else { return }
        takeover = recap
    }

    /// The takeover was closed: don't show this week's again.
    func dismissTakeover() {
        if let recap = takeover, let groupID = SocialModel.shared.snapshot?.group.id {
            defaults.set(recap.interval.start, forKey: key(groupID))
        }
        takeover = nil
    }

    /// Saves the page now and its photo as soon as it's loaded.
    private func savePage(_ page: WeekPage?, fake: Bool, now: Date) {
        guard let page else { return }
        pages.save(page, fake: fake)
        guard let photoID = page.photo?.photoID, pages.needsPhoto(page, fake: fake) else { return }
        if let last = photoTries[photoID], now.timeIntervalSince(last) < Self.photoRetry { return }
        photoTries[photoID] = now
        Task {
            guard let data = await Self.photo(photoID, in: page.crewID) else { return }
            // Only if it's still the photo of the week.
            guard let current = pages.page(crewID: page.crewID, weekID: page.weekID, fake: fake),
                  current.photo?.photoID == photoID else { return }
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
