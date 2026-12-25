import SwiftUI
import UIKit
import Observation

/// Moving sideways between Home, the Board and Me, and between Crews on the Board, with the pages under the
/// finger (`PageDrag`). Stories isn't a page next to the others: it opens over them, so a swipe goes past it.
@MainActor
@Observable
final class Swiping {
    static let shared = Swiping()

    /// How far the tabs, and the Crews on the Board, are moved while the finger is down, in pages.
    private(set) var tabShift: CGFloat = 0
    private(set) var crewShift: CGFloat = 0
    /// From the finger's first move until the pages have settled: the ones next to it are drawn too.
    private(set) var isMovingTabs = false
    private(set) var isMovingCrews = false
    var width: CGFloat = 0
    /// The tab a swipe leaves and the one it goes to, until the pages have settled.
    private var swiped: Set<TabRouter.Tab> = []
    /// The Stories that fill the screen and aren't being dragged: nothing shows behind them.
    private var fullStories: UUID?

    /// A swipe decided when the finger started; `isUnderWay` from its first move.
    private struct Drag {
        var page: PageDrag
        var target: SwipeTarget
        var zone: SwipeZone.Marker?
        var isUnderWay = false
    }

    /// The Crew a swipe brought up, while `over` is still the one that's loaded in full.
    private struct Passing {
        var crewID: String
        var over: String?
    }

    @ObservationIgnored private var drag: Drag?
    /// A new drag while the last one still settles: that one's end no longer counts.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private let zones = NSHashTable<SwipeZone.Marker>.weakObjects()
    @ObservationIgnored private let navigations = NSMapTable<NSNumber, UINavigationController>.strongToWeakObjects()
    private var passing: Passing?
    @ObservationIgnored private var waiting: Task<Void, Never>?

    private let router: TabRouter
    private let crewIDs: @MainActor () -> [String]
    private let selectedCrewID: @MainActor () -> String?
    private let selectCrew: @MainActor (String) -> Void
    private let pause: Duration

    /// - Parameter pause: how long a Crew stays on the Board before it's loaded in full (its bet, its history).
    ///   Passing by one Crew after another would start and stop that for each.
    init(router: TabRouter? = nil,
         crewIDs: @escaping @MainActor () -> [String] = { SocialModel.shared.crewChoices.map(\.groupID) },
         selectedCrewID: @escaping @MainActor () -> String? = { SocialModel.shared.selectedCrewID },
         selectCrew: @escaping @MainActor (String) -> Void = { SocialModel.shared.selectCrew($0) },
         pause: Duration = .milliseconds(800)) {
        self.router = router ?? TabRouter.shared
        self.crewIDs = crewIDs
        self.selectedCrewID = selectedCrewID
        self.selectCrew = selectCrew
        self.pause = pause
    }

    /// The tab the bar shows: the one that fills most of the screen.
    var tabShown: TabRouter.Tab {
        guard abs(tabShift) > 0.5 else { return router.tab }
        let i = router.tab.page + (tabShift < 0 ? 1 : -1)
        return TabRouter.Tab.pages.indices.contains(i) ? TabRouter.Tab.pages[i] : router.tab
    }

    // MARK: The Crew on the Board

    /// The one on the Board. Once another Crew was picked in any other way, that one.
    var boardCrewID: String? {
        guard let passing, passing.over == selectedCrewID(), crewIDs().contains(passing.crewID) else { return selectedCrewID() }
        return passing.crewID
    }

    /// The Crew on the Board becomes the one that's loaded in full: after a pause, or at once before something
    /// that is about it opens.
    func settleCrew() {
        waiting?.cancel()
        waiting = nil
        let shown = boardCrewID
        passing = nil
        if let shown, shown != selectedCrewID() { selectCrew(shown) }
    }

    /// Opens something about the Crew on the Board (its bet, a friend in it): that Crew is the one selected
    /// before it opens, or I'd sign another Crew's bet.
    func openFromBoard(_ open: () -> Void) {
        settleCrew()
        open()
    }

    /// Picked by its name.
    func pickCrew(_ id: String) {
        waiting?.cancel()
        waiting = nil
        passing = nil
        if id != selectedCrewID() { selectCrew(id) }
    }

    private func settleCrewSoon() {
        waiting?.cancel()
        guard passing != nil else { return }
        let pause = self.pause
        waiting = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.settleCrew()
        }
    }

    // MARK: What's on the screen

    /// The tab is in the window: it's the one on screen, or the other one of a swipe. Never a third: coming into
    /// the window is appearing, and screens do things when they appear.
    func isInWindow(_ tab: TabRouter.Tab) -> Bool {
        if isCovered { return false }
        return tab == router.tab || (isMovingTabs && swiped.contains(tab))
    }

    /// Nothing of the tabs is to be seen, their bar included.
    var isCovered: Bool { fullStories != nil && router.stories?.id == fullStories }

    /// These Stories have slid in, or are back in place. Told too late, when they're closed or others have opened:
    /// no matter, only the ones that are open now count.
    func storiesFill(_ id: UUID) { fullStories = id }

    /// They're being dragged down.
    func storiesMove() { fullStories = nil }

    func add(_ zone: SwipeZone.Marker) { zones.add(zone) }

    func watch(_ navigation: UINavigationController, on tab: TabRouter.Tab) {
        navigations.setObject(navigation, forKey: NSNumber(value: tab.rawValue))
    }

    /// Something was opened from this tab (the bet, a friend, Settings): sideways is for going back.
    private func hasOpenedScreen(_ tab: TabRouter.Tab) -> Bool {
        (navigations.object(forKey: NSNumber(value: tab.rawValue))?.viewControllers.count ?? 0) > 1
    }

    // MARK: The finger

    /// False: not a swipe between pages. Nothing moves yet: something else can still get the finger.
    func begin(_ start: PanStart) -> Bool {
        guard start.isSideways, !hasOpenedScreen(router.tab), !start.isOnPushedScreen, !start.isOnSidewaysScroller,
              !start.isInTextField else { return false }
        let step = PageStep(finger: start.way.x)
        let under = zones.allObjects.filter { start.isInside($0) && $0.moves(step) }
        // A row that scrolls by itself, or the tab bar.
        guard under.allSatisfy({ $0.goes != nil }) else { return false }
        let target = SwipeTarget.decide(step, on: router.tab, contentMoves: !under.isEmpty, crewIDs: crewIDs(), crewID: boardCrewID)
        drag = Drag(page: PageDrag(step: step, hasPage: target != .end), target: target, zone: under.first)
        return true
    }

    func move(_ x: CGFloat) {
        guard var drag else { return }
        if !drag.isUnderWay {
            drag.isUnderWay = true
            self.drag = drag
            turn += 1
            waiting?.cancel()
            switch drag.target {
            case .content: break
            case .crew:
                endEditing()
                tabShift = 0
                isMovingCrews = true
            case .tab, .end:
                if drag.page.hasPage { endEditing() }
                crewShift = 0
                swiped = [router.tab]
                if case .tab(let next) = drag.target { swiped.insert(next) }
                isMovingTabs = true
            }
        }
        shift(drag.target, to: drag.page.shift(finger: x, width: width))
    }

    /// `speed` nil: something else took over, so back to where it was.
    func end(_ x: CGFloat, speed: CGFloat?, reduceMotion: Bool) {
        guard let drag, drag.isUnderWay else { return }
        self.drag = nil
        let turn = self.turn
        // A photo changes in place: a short move is enough.
        let width = drag.target == .content ? min(160, self.width) : self.width
        let lands = speed.map { drag.page.lands(finger: x, speed: $0, width: width) } ?? false
        if lands { Haptics.tap() }
        // The new page becomes the one on screen and the shift goes to 0 together: the pages glide there.
        withAnimation(reduceMotion ? .linear(duration: 0.1) : .snappy(duration: 0.28)) {
            if lands {
                switch drag.target {
                case .content: drag.zone?.goes?(drag.page.step)
                case .crew(let id): passing = Passing(crewID: id, over: selectedCrewID())
                case .tab(let tab): router.select(tab)
                case .end: break
                }
            }
            shift(drag.target, to: 0)
        } completion: {
            guard turn == self.turn else { return }
            self.isMovingTabs = false
            self.isMovingCrews = false
        }
        settleCrewSoon()
    }

    /// Everything where it belongs, at once: the app goes away, or the page under the finger did.
    func reset() {
        drag = nil
        turn += 1
        tabShift = 0
        crewShift = 0
        isMovingTabs = false
        isMovingCrews = false
        settleCrew()
    }

    /// Another tab, or Stories over it. Not by the finger that's down: what it was moving is gone.
    func screenChanged() {
        endEditing()
        if drag?.isUnderWay == true { reset() } else { settleCrew() }
    }

    /// The keyboard goes down: its field is on a page that leaves the screen. What was typed stays in it.
    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func shift(_ target: SwipeTarget, to value: CGFloat) {
        switch target {
        case .content: break
        case .crew: crewShift = value
        case .tab, .end: tabShift = value
        }
    }
}

extension EnvironmentValues {
    /// False on a page that waits beside the one on screen: nothing there needs to go on trying or ticking.
    var isPageOnScreen: Bool {
        get { self[PageOnScreenKey.self] }
        set { self[PageOnScreenKey.self] = newValue }
    }
}

private struct PageOnScreenKey: EnvironmentKey {
    static let defaultValue = true
}

/// One of several pages side by side. The one on screen is at 0; the others wait beside it, not drawn and
/// not read out, until a swipe brings them in.
struct SideBySide: ViewModifier {
    enum Row { case tabs, crews }

    var row: Row
    /// How many pages to the right of the one on screen.
    var place: Int

    @Environment(\.isPageOnScreen) private var isAroundOnScreen
    private var swiping: Swiping { Swiping.shared }

    func body(content: Content) -> some View {
        let shift = row == .tabs ? swiping.tabShift : swiping.crewShift
        let moving = row == .tabs ? swiping.isMovingTabs : swiping.isMovingCrews
        content
            // A tab that's being dragged in is up to date too.
            .environment(\.isPageOnScreen, isAroundOnScreen && (place == 0 || (row == .tabs && moving)))
            .offset(x: (CGFloat(place) + shift) * swiping.width)
            .opacity(place == 0 || moving ? 1 : 0)
            .allowsHitTesting(place == 0)
            .accessibilityHidden(place != 0)
    }
}

/// Marks a part of a tab that has sideways moves of its own: put it in that part's `background`.
/// `moves`: whether it still has something that way; if not, the swipe goes on to the next page. `goes`: goes
/// there; nil: it does that itself (a row that scrolls), or no swipe starts there at all (the tab bar).
struct SwipeZone: UIViewRepresentable {
    var moves: @MainActor (PageStep) -> Bool = { _ in true }
    var goes: (@MainActor (PageStep) -> Void)?

    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {
        view.moves = moves
        view.goes = goes
    }

    final class Marker: UIView {
        var moves: @MainActor (PageStep) -> Bool = { _ in true }
        var goes: (@MainActor (PageStep) -> Void)?

        init(in swiping: Swiping? = nil) {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            (swiping ?? Swiping.shared).add(self)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }
    }
}
