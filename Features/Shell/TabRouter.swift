import SwiftUI
import Observation
import ClassDomain

/// Which tab is showing and what's open over it. Screens go to each other through this: a friend on
/// Home opens Stories, a Crew card opens its photos, "tap for the board" opens the Board.
@MainActor
@Observable
final class TabRouter {
    static let shared = TabRouter()

    /// Side by side in this order, on the bar and to swipe between.
    enum Tab: Int, CaseIterable {
        case home, stories, board, me

        /// The ones that stay as they were left. Stories start afresh each time.
        static let kept: [Tab] = [.home, .board, .me]
    }

    /// Stories as opened from somewhere: whose photos, and where to start.
    struct StoriesRequest: Identifiable {
        let id = UUID()
        /// Nil: all my Crews.
        var crewID: String?
        var start: StoryRun.Start?
    }

    /// The tab on screen; with Stories open, the one they were opened from: closing them goes back there.
    private(set) var tab: Tab = .home
    /// Stories, on the whole screen without the tab bar, as drawn. Nil: closed.
    var stories: StoriesRequest?
    /// The page on screen.
    var shown: Tab { stories == nil ? tab : .stories }
    /// The Crew picked on Home, as picked. It can be one I've left since, or a made-up one after fake data
    /// went off.
    private var pickedCrewID: String?
    /// The Crew picked on Home; nil: All, also when the picked one is no longer mine.
    var homeCrewID: String? { mine(pickedCrewID) }

    private let myCrewIDs: @MainActor () -> [String]

    init(myCrewIDs: @escaping @MainActor () -> [String] = { SocialModel.shared.crewChoices.map(\.groupID) }) {
        self.myCrewIDs = myCrewIDs
    }

    /// The one place that turns a remembered Crew into one that exists: unknown means All.
    private func mine(_ crewID: String?) -> String? {
        crewID.flatMap { myCrewIDs().contains($0) ? $0 : nil }
    }

    func select(_ tab: Tab) {
        if tab == .stories {
            if stories == nil { stories = newStories() }
        } else {
            stories = nil
            self.tab = tab
        }
    }

    /// Stories as they open from the bar, or with a swipe: Home's Crew, else all of mine.
    func newStories() -> StoriesRequest { StoriesRequest(crewID: tab == .home ? homeCrewID : nil) }

    func openStories(crewID: String? = nil, start: StoryRun.Start? = nil) {
        stories = StoriesRequest(crewID: mine(crewID), start: start)
    }

    func openBoard(crewID: String? = nil) {
        show(crewID)
        stories = nil
        tab = .board
    }

    /// Picks a Crew on Home (nil: All). It becomes the Crew on screen, so its bet and history load.
    func pickOnHome(_ crewID: String?) {
        pickedCrewID = crewID
        show(crewID)
    }

    private func show(_ crewID: String?) {
        guard let crewID = mine(crewID), SocialModel.shared.selectedCrewID != crewID else { return }
        SocialModel.shared.selectCrew(crewID)
    }
}
