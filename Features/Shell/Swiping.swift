import SwiftUI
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

    @ObservationIgnored private var drag: PageDrag?
    @ObservationIgnored private var target = SwipeTarget.end
    /// A new drag while the last one still settles: that one's end no longer counts.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private let zones = NSHashTable<SwipeZone.Marker>.weakObjects()

    private var router: TabRouter { TabRouter.shared }

    /// The tab the bar shows: the one that fills most of the screen.
    var tabShown: TabRouter.Tab {
        guard abs(tabShift) > 0.5 else { return router.tab }
        let i = router.tab.page + (tabShift < 0 ? 1 : -1)
        return TabRouter.Tab.pages.indices.contains(i) ? TabRouter.Tab.pages[i] : router.tab
    }

    func add(_ zone: SwipeZone.Marker) { zones.add(zone) }

    // MARK: The finger

    /// False: not a swipe between pages.
    func begin(_ start: PanStart) -> Bool {
        guard start.isSideways, !start.isOnPushedScreen, !start.isOnSidewaysScroller, !start.isInTextField else { return false }
        let step = PageStep(finger: start.way.x)
        let social = SocialModel.shared
        target = .decide(step, on: router.tab, contentMoves: zones.allObjects.contains { start.isInside($0) && $0.moves(step) },
                         crewIDs: social.crewChoices.map(\.groupID), crewID: social.selectedCrewID)
        guard target != .content else { return false }
        turn += 1
        drag = PageDrag(step: step, hasPage: target != .end)
        if case .crew = target { isMovingCrews = true } else { isMovingTabs = true }
        return true
    }

    func move(_ x: CGFloat) {
        guard let drag else { return }
        shift(to: drag.shift(finger: x, width: width))
    }

    /// `speed` nil: something else took over, so back to where it was.
    func end(_ x: CGFloat, speed: CGFloat?, reduceMotion: Bool) {
        guard let drag else { return }
        let lands = speed.map { drag.lands(finger: x, speed: $0, width: width) } ?? false
        let turn = self.turn
        self.drag = nil
        if lands { Haptics.tap() }
        // The new page becomes the one on screen and the shift goes to 0 together: the pages glide there.
        withAnimation(reduceMotion ? .linear(duration: 0.1) : .snappy(duration: 0.28)) {
            if lands {
                switch target {
                case .crew(let id): SocialModel.shared.selectCrew(id)
                case .tab(let tab): router.select(tab)
                case .content, .end: break
                }
            }
            shift(to: 0)
        } completion: {
            guard turn == self.turn else { return }
            self.isMovingTabs = false
            self.isMovingCrews = false
        }
    }

    private func shift(to value: CGFloat) {
        if case .crew = target { crewShift = value } else { tabShift = value }
    }
}

/// One of several pages side by side. The one on screen is at 0; the others wait beside it, not drawn and
/// not read out, until a swipe brings them in.
struct SideBySide: ViewModifier {
    enum Row { case tabs, crews }

    var row: Row
    /// How many pages to the right of the one on screen.
    var place: Int

    private var swiping: Swiping { Swiping.shared }

    func body(content: Content) -> some View {
        let shift = row == .tabs ? swiping.tabShift : swiping.crewShift
        let moving = row == .tabs ? swiping.isMovingTabs : swiping.isMovingCrews
        content
            .offset(x: (CGFloat(place) + shift) * swiping.width)
            .opacity(place == 0 || moving ? 1 : 0)
            .allowsHitTesting(place == 0)
            .accessibilityHidden(place != 0)
    }
}

/// Marks a part of a tab that has sideways moves of its own: put it in that part's `background`.
/// `moves`: whether it still has something that way; if not, the swipe goes on to the next page.
struct SwipeZone: UIViewRepresentable {
    var moves: @MainActor (PageStep) -> Bool = { _ in true }

    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) { view.moves = moves }

    final class Marker: UIView {
        var moves: @MainActor (PageStep) -> Bool = { _ in true }

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            Swiping.shared.add(self)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }
    }
}
