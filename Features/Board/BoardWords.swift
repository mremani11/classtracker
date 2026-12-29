import SwiftUI
import ClassDomain

/// The words on a row of the Board. Pure, so `FairScoringScreenTests` covers them.
enum BoardWords {
    /// "8 of 9 · 2 notes · 1 off". How the score came about comes first; a streak or the photos only when there is
    /// nothing else to say. `isAway`: their app hasn't run for 35 days (`GroupSnapshot.away`);
    /// `sitsOut`: and they're in the bet.
    static func row(attended: Int, counted: Int, makeup: ScoreMakeup, notInBet: Bool, isAway: Bool = false, sitsOut: Bool = false,
                    photos: Int, streak: Int) -> String {
        // Away: nobody knows whether they have classes.
        var parts = counted > 0 ? ["\(attended) of \(counted)"] : (isAway ? [] : ["No classes yet"])
        if isAway { parts.append("\(counted > 0 ? "no" : "No") word for \(DueClasses.daysAhead) days") }
        if makeup.notes > 0 { parts.append(makeup.notes == 1 ? "1 note" : "\(makeup.notes) notes") }
        if makeup.off > 0 { parts.append("\(makeup.off) off") }
        if notInBet { parts.append("not in bet") } else if sitsOut { parts.append("sits out") }
        if parts.count == 1, counted > 0 {
            if streak >= 10 {
                parts.append("\(streak) streak")
            } else if photos > 0 {
                parts.append(photos == 1 ? "1 photo" : "\(photos) photos")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// The pieces that stay whole when a row needs two lines, each with the dot that follows it.
    static func pieces(_ row: String) -> [String] {
        let parts = row.components(separatedBy: " · ")
        return parts.dropLast().map { "\($0) ·" } + parts.suffix(1)
    }
}

/// The words on a row, broken only between its parts: never "not / in bet".
struct BoardLine: View {
    var words: String

    var body: some View {
        WrappingRow(spacing: 3, lineSpacing: 0) {   // 3: a space
            ForEach(Array(BoardWords.pieces(words).enumerated()), id: \.offset) { Text($0.element) }
        }
    }
}
