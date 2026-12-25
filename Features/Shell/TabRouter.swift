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

        /// The ones side by side, to swipe between. Stories opens over them instead.
        static let pages: [Tab] = [.home, .board, .me]
        var page: Int { Self.pages.firstIndex(of: self) ?? 0 }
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
            openStories(crewID: self.tab == .home ? homeCrewID : nil)
        } else {
            self.tab = tab
        }
    }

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
