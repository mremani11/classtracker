import SwiftUI
import UIKit
import Observation

/// Moving between the pages, Home · Stories · Board · Me, with the pages under the finger (`PageDrag`); from one
/// Crew to the next on the Board, where the page stays and its content changes in place (`PassingOver`); and
/// Stories up and down over the tab they were opened from.
@MainActor
@Observable
final class Swiping {
    static let shared = Swiping()

    /// Set by the screen (`MainTabView`). The height is the whole screen's.
    var width: CGFloat = 0
    @ObservationIgnored var height: CGFloat = 800
    @ObservationIgnored var reduceMotion = false

    /// How far the pages are moved while the finger is down, in pages.
    private(set) var tabShift: CGFloat = 0
    /// From the finger's first move until the pages have settled: the one next to it is drawn too.
    private(set) var isMovingTabs = false
    /// The page a swipe leaves and the one it goes to, until they have settled.
    private var swiped: Set<TabRouter.Tab> = []

    /// The Board on its way from one Crew to another, until it has settled.
    struct CrewMove: Equatable {
        var from: String
        var to: String
        /// By its name: nothing moves yet, the Board starts it (`glideCrew`).
        var isPicked = false
    }
    private(set) var crewMove: CrewMove?
    /// How far it is, 0…1.
    private(set) var crewPart: CGFloat = 0
    var isMovingCrews: Bool { crewMove != nil }

    /// Stories that are dragged in from the side, or on their way out: drawn, but not the open ones.
    private var passingStories: TabRouter.StoriesRequest?
    /// The Stories that were brought up. Others that are open still wait below the screen (`rise`).
    private var risen: UUID?
    /// How far they are down, 0 (they fill the screen) … 1 (gone).
    private var drop: CGFloat = 0
    private var isMovingDown = false
    @ObservationIgnored private var isClosing = false
    /// The Stories that have come to rest on the screen once. Only then are they looked at: a photo is seen.
    private(set) var landed: UUID?
    /// Stories fill the screen: the bar has left it.
    private(set) var isBarAway = false
    /// When the last drag let go: what was under the finger then wasn't tapped.
    private(set) var dragEndedAt = Date.distantPast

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

    private var glide: Animation { Picked.glide(reduceMotion: reduceMotion) }

    // MARK: The Crew on the Board

    /// The one on the Board. Once another Crew was picked in any other way, that one.
    var boardCrewID: String? {
        guard let passing, passing.over == selectedCrewID(), crewIDs().contains(passing.crewID) else { return selectedCrewID() }
        return passing.crewID
    }

    /// The same, as the Board draws it: the first when it's unknown.
    private var crewDrawn: String? {
        let all = crewIDs()
        return boardCrewID.flatMap { all.contains($0) ? $0 : nil } ?? all.first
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
        let from = crewDrawn
        if let from, from != id, crewIDs().contains(id) {
            turn += 1
            crewPart = 0
            crewMove = CrewMove(from: from, to: id, isPicked: true)
        }
        // Loaded in full a little later, like after a swipe: not in the middle of the glide.
        passing = id == selectedCrewID() ? nil : Passing(crewID: id, over: selectedCrewID())
        settleCrewSoon()
    }

    /// Both Crews are drawn now, still as the old one looks: over to the new one.
    func glideCrew() {
        guard crewMove?.isPicked == true else { return }
        let turn = self.turn
        withAnimation(glide) { crewPart = 1 } completion: {
            if turn == self.turn { self.settle() }
        }
    }

    private func settleCrewSoon() {
        waiting?.cancel()
        waiting = nil
        guard passing != nil else { return }
        let pause = self.pause
        waiting = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.settleCrew()
        }
    }

    // MARK: What's on the screen

    /// The page is to be seen: it's the one on screen, the other one of a swipe, or the one under Stories that
    /// don't fill the screen. Never another: coming into the window is appearing, and screens do things when they
    /// appear.
    func isInWindow(_ tab: TabRouter.Tab) -> Bool {
        tab == router.shown || (isMovingTabs && swiped.contains(tab)) || (areStoriesOver && tab == router.tab)
    }

    /// How many pages to the right of the one on screen. Stories hang over the tab they were opened from.
    func place(of tab: TabRouter.Tab) -> Int {
        areStoriesOver && tab == router.tab ? 0 : tab.rawValue - router.shown.rawValue
    }

    /// The Stories to draw: the open ones, or the ones a swipe moves.
    var storiesDrawn: TabRouter.StoriesRequest? { router.stories ?? passingStories }

    /// The open Stories are on their way up or down over the tab they were opened from.
    var areStoriesOver: Bool { router.stories.map { $0.id != risen || isMovingDown } ?? false }

    /// How far down they are, 0…1; nil: they aren't over it.
    var storiesDrop: CGFloat? {
        guard areStoriesOver else { return nil }
        return router.stories?.id == risen ? drop : 1
    }

    /// Where the bar's highlight is, in icons from the left.
    var barPosition: CGFloat { PageRow.highlight(shown: router.shown, under: router.tab, shift: tabShift, drop: storiesDrop) }

    func add(_ zone: SwipeZone.Marker) { zones.add(zone) }

    func watch(_ navigation: UINavigationController, on tab: TabRouter.Tab) {
        navigations.setObject(navigation, forKey: NSNumber(value: tab.rawValue))
    }

    /// Something was opened from this tab (the bet, a friend, Settings): sideways is for going back.
    private func hasOpenedScreen(_ tab: TabRouter.Tab) -> Bool {
        (navigations.object(forKey: NSNumber(value: tab.rawValue))?.viewControllers.count ?? 0) > 1
    }

    // MARK: Stories, up and down
    //
    // A view hears only of the first change to what it reads, with that change's animation. So what starts a
    // glide goes into one `withAnimation`, and the bar is told before the pages.

    /// Opened by a tap: up from below, over their tab.
    private func rise(_ id: UUID) {
        turn += 1
        let turn = self.turn
        isClosing = false
        withAnimation(reduceMotion ? glide : .snappy(duration: 0.35)) {
            risen = id
            drop = 0
            isMovingDown = true
            isMovingTabs = false
            tabShift = 0
            passingStories = nil
        } completion: {
            if turn == self.turn { self.settle() }
        }
    }

    /// Down again, and gone.
    func closeStories() {
        guard let id = router.stories?.id, !isClosing else { return }
        turn += 1
        let turn = self.turn
        isClosing = true
        bringBar()
        withAnimation(reduceMotion ? glide : .easeOut(duration: 0.22)) {
            risen = id
            isMovingDown = true
            drop = 1
        } completion: {
            guard turn == self.turn, self.router.stories?.id == id else { return }
            self.router.stories = nil
            self.settle()
        }
    }

    private func bringBar() {
        if isBarAway { withAnimation(.snappy(duration: 0.2)) { isBarAway = false } }
    }

    // MARK: The finger

    /// False: not a swipe between pages. Nothing moves yet: something else can still get the finger.
    func begin(_ start: PanStart) -> Bool {
        let shown = router.shown
        guard !isClosing, start.isSideways || shown == .stories, !hasOpenedScreen(shown), !start.isOnPushedScreen,
              !start.isInTextField else { return false }
        let step = PageStep(finger: start.way.x)
        let under = zones.allObjects.filter { ($0.tab == nil || $0.tab == shown) && start.isInside($0) && $0.moves(step) }
        // A row that scrolls by itself, or the tab bar.
        guard under.allSatisfy({ $0.goes != nil }) else { return false }
        guard start.isSideways else {
            // Up or slanting on a photo: taken, so that letting go isn't a tap. A list scrolls with it.
            guard start.isDown ? !start.isOnScrolledList : !start.isOnList else { return false }
            drag = Drag(page: PageDrag(step: step, hasPage: false), target: start.isDown ? .down : .nothing)
            return true
        }
        guard !start.isOnSidewaysScroller else { return false }
        let target = SwipeTarget.decide(step, on: shown, contentMoves: !under.isEmpty, crewIDs: crewIDs(), crewID: boardCrewID)
        drag = Drag(page: PageDrag(step: step, hasPage: target != .end), target: target, zone: under.first)
        return true
    }

    func move(_ finger: CGPoint) {
        guard var drag else { return }
        if !drag.isUnderWay {
            drag.isUnderWay = true
            self.drag = drag
            // Home's photo changes on its own: pages that still glide go on.
            if drag.target != .content, drag.target != .nothing {
                turn += 1
                waiting?.cancel()
                start(drag)
            }
        }
        shift(drag.target, to: drag.target == .down ? CloseDrag.offset(finger: finger.y) / max(1, height)
              : drag.page.shift(finger: finger.x, width: width))
    }

    /// The first move: what it goes to is drawn from now on.
    private func start(_ drag: Drag) {
        switch drag.target {
        case .content, .nothing: break
        case .crew(let next):
            endEditing()
            tabShift = 0
            isMovingTabs = false
            crewPart = 0
            crewMove = crewDrawn.map { CrewMove(from: $0, to: next) }
        case .down:
            bringBar()
            tabShift = 0
            isMovingTabs = false
            risen = router.stories?.id
            isMovingDown = true
        case .tab, .end:
            if drag.page.hasPage { endEditing() }
            bringBar()
            crewMove = nil
            crewPart = 0
            drop = 0
            isMovingDown = false
            swiped = [router.shown]
            if case .tab(let next) = drag.target {
                swiped.insert(next)
                if next == .stories {
                    // Afresh, but not while the last ones are still on their way out.
                    let coming = passingStories ?? router.newStories()
                    passingStories = coming
                    risen = coming.id
                } else if router.stories != nil {
                    risen = router.stories?.id
                }
            }
            isMovingTabs = true
        }
    }

    /// `speed` nil: something else took over, so back to where it was.
    func end(_ finger: CGPoint, speed: CGPoint?) {
        guard let drag, drag.isUnderWay else { return }
        self.drag = nil
        dragEndedAt = .now
        if drag.target == .down, let speed, CloseDrag.closes(finger: finger.y, speed: speed.y) { return closeStories() }
        let turn = self.turn
        // A photo on Home changes in place: a short move is enough.
        let width = drag.target == .content ? min(160, self.width) : self.width
        let lands = speed.map { drag.page.lands(finger: finger.x, speed: $0.x, width: width) } ?? false
        if lands { Haptics.tap() }
        if drag.target == .content || drag.target == .nothing {
            if lands { withAnimation(glide) { land(drag) } }
            return
        }
        // The new page becomes the one on screen and the shift goes to 0 together: the pages glide there.
        withAnimation(glide) {
            if lands { land(drag) }
            shift(drag.target, to: isCrew(drag.target) && lands ? 1 : 0)
        } completion: {
            if turn == self.turn { self.settle() }
        }
        settleCrewSoon()
    }

    private func land(_ drag: Drag) {
        switch drag.target {
        case .content: drag.zone?.goes?(drag.page.step)
        case .crew(let id): passing = Passing(crewID: id, over: selectedCrewID())
        case .tab(.stories): router.stories = passingStories
        case .tab(let tab):
            if let leaving = router.stories { passingStories = leaving }
            router.select(tab)
        case .down, .nothing, .end: break
        }
    }

    private func isCrew(_ target: SwipeTarget) -> Bool { if case .crew = target { true } else { false } }

    private func shift(_ target: SwipeTarget, to value: CGFloat) {
        switch target {
        case .content, .nothing: break
        case .crew: crewPart = min(1, abs(value))
        case .down: drop = min(1, value)
        case .tab, .end: tabShift = value
        }
    }

    // MARK: At rest

    /// Everything has come to rest: only the page on screen is left.
    private func settle() {
        if router.stories == nil {
            bringBar()
        } else if !isBarAway {
            // Only now: its highlight has been seen to arrive.
            withAnimation(.snappy(duration: 0.25)) { isBarAway = true }
        }
        isMovingTabs = false
        swiped = []
        crewMove = nil
        crewPart = 0
        isMovingDown = false
        isClosing = false
        drop = 0
        passingStories = nil
        risen = router.stories?.id
        landed = risen
    }

    /// Everything where it belongs, at once: the app goes away, or the page under the finger did.
    func reset() {
        drag = nil
        turn += 1
        tabShift = 0
        if isClosing { router.stories = nil }
        settle()
        settleCrew()
    }

    /// Another tab, or Stories opened or closed. Not by the finger that's down: what it was moving is gone.
    func screenChanged() {
        endEditing()
        if drag?.isUnderWay == true { reset() } else { settleCrew() }
        if let id = router.stories?.id {
            if id != risen { rise(id) }
        } else if !isMovingTabs {
            settle()
        }
    }

    /// The keyboard goes down: its field is on a page that leaves the screen. What was typed stays in it.
    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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

/// One of the pages side by side. The one on screen is at 0; the others wait beside it, not drawn and
/// not read out, until a swipe brings them in.
struct SideBySide: ViewModifier {
    var tab: TabRouter.Tab

    @Environment(\.isPageOnScreen) private var isAroundOnScreen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var swiping: Swiping { Swiping.shared }

    func body(content: Content) -> some View {
        let pose = PageRow.pose(place: swiping.place(of: tab), shift: swiping.tabShift, reduceMotion: reduceMotion)
        let isDrawn = swiping.isInWindow(tab), isShown = tab == TabRouter.shared.shown
        content
            // A page that's being dragged in is up to date too.
            .environment(\.isPageOnScreen, isAroundOnScreen && isDrawn)
            .offset(x: pose.x * swiping.width)
            .opacity(isDrawn ? pose.opacity : 0)
            .animation(nil, value: isDrawn)   // it's put in its place at once, then it moves
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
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
        view.tab = context.environment.tabPage
    }

    final class Marker: UIView {
        var moves: @MainActor (PageStep) -> Bool = { _ in true }
        var goes: (@MainActor (PageStep) -> Void)?
        /// The tab it's in; nil: on all of them (the tab bar).
        var tab: TabRouter.Tab?

        init(in swiping: Swiping? = nil) {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            (swiping ?? Swiping.shared).add(self)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }
    }
}
