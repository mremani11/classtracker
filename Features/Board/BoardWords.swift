import Foundation
import ClassDomain

/// The words on a row of the Board. Pure, so `FairScoringScreenTests` covers them.
enum BoardWords {
    /// "8 of 9 · 2 notes · 1 off". How the score came about comes first; a streak or the photos only when there is
    /// nothing else to say.
    static func row(attended: Int, counted: Int, makeup: ScoreMakeup, notAllIn: Bool, notInBet: Bool,
                    photos: Int, streak: Int) -> String {
        var parts = [counted > 0 ? "\(attended) of \(counted)" : "No classes yet"]
        if makeup.notes > 0 { parts.append(makeup.notes == 1 ? "1 note" : "\(makeup.notes) notes") }
        if makeup.off > 0 { parts.append("\(makeup.off) off") }
        if notAllIn { parts.append("not all in yet") }
        if notInBet { parts.append("not in bet") }
        if parts.count == 1, counted > 0 {
            if streak >= 10 {
                parts.append("\(streak) streak")
            } else if photos > 0 {
                parts.append(photos == 1 ? "1 photo" : "\(photos) photos")
            }
        }
        return parts.joined(separator: " · ")
    }
}
