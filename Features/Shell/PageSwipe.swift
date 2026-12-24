import CoreGraphics

/// Which way a sideways swipe goes: the finger to the left is on to the next page.
enum PageStep: Int {
    case back = -1, next = 1

    init(finger x: CGFloat) { self = x < 0 ? .next : .back }
}

/// What a sideways swipe on a tab moves.
enum SwipeTarget: Equatable {
    /// What's under the finger has something of its own that way (Home's photos).
    case content
    case crew(String)
    case tab(TabRouter.Tab)
    /// Nothing that way: the page gives a little and comes back.
    case end

    /// - Parameters:
    ///   - contentMoves: what's under the finger still has something that way.
    ///   - crewIDs: my Crews, in the order of the names on the Board.
    ///   - crewID: the one on the Board (unknown: the first, as the Board does).
    static func decide(_ step: PageStep, on tab: TabRouter.Tab, contentMoves: Bool, crewIDs: [String], crewID: String?) -> SwipeTarget {
        if contentMoves { return .content }
        if tab == .board, !crewIDs.isEmpty {
            let i = (crewID.flatMap(crewIDs.firstIndex(of:)) ?? 0) + step.rawValue
            if crewIDs.indices.contains(i) { return .crew(crewIDs[i]) }
        }
        let i = tab.page + step.rawValue
        return TabRouter.Tab.pages.indices.contains(i) ? .tab(TabRouter.Tab.pages[i]) : .end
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
