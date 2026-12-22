import SwiftUI
import Observation
import ClassDomain

/// Which tab is showing and what's open over it. Screens go to each other through this: a friend on
/// Home opens Stories, a Crew card opens its photos, "tap for the board" opens the Board.
@MainActor
@Observable
final class TabRouter {
    static let shared = TabRouter()

    enum Tab: Int, CaseIterable {
        case home, stories, board, me
    }

    /// Stories as opened from somewhere: whose photos, and where to start.
    struct StoriesRequest: Identifiable {
        let id = UUID()
        /// Nil: all my Crews.
        var crewID: String?
        var start: StoryRun.Start?
    }

    private(set) var tab: Tab = .home
    /// Stories cover the whole screen, without the tab bar, as drawn; closing goes back to the tab.
    var stories: StoriesRequest?
    /// The Crew picked on Home; nil: All.
    var homeCrewID: String?

    func select(_ tab: Tab) {
        if tab == .stories {
            openStories(crewID: self.tab == .home ? homeCrewID : nil)
        } else {
            self.tab = tab
        }
    }

    func openStories(crewID: String? = nil, start: StoryRun.Start? = nil) {
        stories = StoriesRequest(crewID: crewID, start: start)
    }

    func openBoard(crewID: String? = nil) {
        if let crewID, SocialModel.shared.selectedCrewID != crewID { SocialModel.shared.selectCrew(crewID) }
        stories = nil
        tab = .board
    }

    /// Picks a Crew on Home (nil: All). It becomes the Crew on screen, so its bet and history load.
    func pickOnHome(_ crewID: String?) {
        homeCrewID = crewID
        if let crewID, SocialModel.shared.selectedCrewID != crewID { SocialModel.shared.selectCrew(crewID) }
    }
}
