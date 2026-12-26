import CoreGraphics

/// Which way a sideways swipe goes: the finger to the left is on to the next page.
enum PageStep: Int {
    case back = -1, next = 1

    init(finger x: CGFloat) { self = x < 0 ? .next : .back }
}

/// What a swipe moves.
enum SwipeTarget: Equatable {
    /// What's under the finger has something of its own that way (Home's photos).
    case content
    /// The Board's Crew, in place: the page doesn't move.
    case crew(String)
    case tab(TabRouter.Tab)
    /// Stories, down over the tab they were opened from.
    case down
    /// Neither sideways nor down in Stories: nothing moves, and it's no tap either.
    case nothing
    /// Nothing that way: the page gives a little and comes back.
    case end

    /// Sideways. In Stories always to the page beside it: only a tap changes the photo.
    ///
    /// - Parameters:
    ///   - tab: the page on screen, Stories included.
    ///   - contentMoves: what's under the finger still has something that way.
    ///   - crewIDs: my Crews, in the order of the names on the Board.
    ///   - crewID: the one on the Board (unknown: the first, as the Board does).
    static func decide(_ step: PageStep, on tab: TabRouter.Tab, contentMoves: Bool, crewIDs: [String], crewID: String?) -> SwipeTarget {
        if contentMoves, tab != .stories { return .content }
        if tab == .board, !crewIDs.isEmpty {
            let i = (crewID.flatMap(crewIDs.firstIndex(of:)) ?? 0) + step.rawValue
            if crewIDs.indices.contains(i) { return .crew(crewIDs[i]) }
        }
        return TabRouter.Tab(rawValue: tab.rawValue + step.rawValue).map { .tab($0) } ?? .end
    }
}

/// Where the pages and the bar's highlight are while something moves.
enum PageRow {
    /// - Parameters:
    ///   - place: how many pages to the right of the one on screen.
    ///   - shift: how far the row is moved, in pages.
    /// - Returns: `x` in pages. With Reduce Motion the pages don't slide: one fades into the other.
    static func pose(place: Int, shift: CGFloat, reduceMotion: Bool) -> (x: CGFloat, opacity: Double) {
        let x = CGFloat(place) + shift
        return reduceMotion ? (0, Double(max(0, 1 - abs(x)))) : (x, 1)
    }

    /// The bar's highlight, in icons from the left.
    /// - Parameters:
    ///   - under: the tab Stories go back to.
    ///   - drop: how far Stories are down over that tab (0…1); nil: they aren't over it.
    static func highlight(shown: TabRouter.Tab, under: TabRouter.Tab, shift: CGFloat, drop: CGFloat?) -> CGFloat {
        let here = CGFloat(shown.rawValue)
        if let drop { return here + (CGFloat(under.rawValue) - here) * drop }
        return min(CGFloat(TabRouter.Tab.allCases.count - 1), max(0, here - shift))
    }
}

/// The numbers of a drag from one page to the one next to it.
struct PageDrag: Equatable {
    var step: PageStep
    /// There is a page that way.
    var hasPage: Bool

    /// How far the pages are moved, in pages: 1 is one to the right. Never past the next page, nor to the
    /// other side of where it started.
    func shift(finger x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let along = max(0, -x * CGFloat(step.rawValue)) / width
        return -CGFloat(step.rawValue) * (hasPage ? min(1, along) : min(0.12, along * 0.25))
    }

    /// Let go: on to the next page (far enough, or a flick), or back.
    func lands(finger x: CGFloat, speed: CGFloat, width: CGFloat) -> Bool {
        guard hasPage else { return false }
        let along = -x * CGFloat(step.rawValue), fast = -speed * CGFloat(step.rawValue)
        if fast < -200 { return false }   // thrown back
        return along > width / 2 || (fast > 300 && along > 20)
    }
}

/// The numbers of dragging a full-screen page down to close it.
enum CloseDrag {
    /// Only down: up, it stays where it is.
    static func offset(finger y: CGFloat) -> CGFloat { max(0, y) }

    static func closes(finger y: CGFloat, speed: CGFloat) -> Bool {
        if speed < -100 { return false }   // on its way back up
        return y > 140 || (speed > 700 && y > 30)
    }
}
