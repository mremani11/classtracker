import Foundation

/// "The gap, not the rank": how far someone is from the person just above them, in classes.
public enum Motivation {
    /// The fewest extra classes `mine` must attend (each adds one to attended and to counted)
    /// to draw level with or pass `above` on attendance %, with `above` unchanged.
    ///
    /// - 0: already level or ahead on % (hours decide the order).
    /// - nil: no number of classes is enough, because `above` hasn't missed one (100 %) and
    ///   `mine` has.
    /// - Nothing counted yet: one class (any attended class puts you at 100 %), or 0 when
    ///   `above` has nothing counted either.
    public static func classesBehind(_ mine: ScoreLine, _ above: ScoreLine) -> Int? {
        let a = mine.attendedCount, c = mine.countedCount
        let A = above.attendedCount, C = above.countedCount
        guard C > 0 else { return 0 }
        guard c > 0 else { return 1 }
        // (a + k) / (c + k) ≥ A / C  ⇔  k (C − A) ≥ A c − a C
        let need = A * c - a * C
        if need <= 0 { return 0 }
        let room = C - A
        guard room > 0 else { return nil }
        return (need + room - 1) / room
    }

    /// The entry directly above `memberID` (the last of the rank group just above theirs), or nil
    /// for rank 1 or a member not on the board.
    public static func entryAbove(_ memberID: String, in board: [LeaderboardEntry]) -> LeaderboardEntry? {
        guard let mine = board.first(where: { $0.memberID == memberID }), mine.rank > 1 else { return nil }
        return board.last { $0.rank < mine.rank }
    }

    /// Classes behind the person directly above `memberID` on `board` (see `classesBehind`).
    /// nil when there is nobody above, or no number of classes is enough.
    public static func classesBehindAbove(_ memberID: String, in board: [LeaderboardEntry]) -> Int? {
        guard let mine = board.first(where: { $0.memberID == memberID }),
              let above = entryAbove(memberID, in: board) else { return nil }
        return classesBehind(mine.score, above.score)
    }
}
