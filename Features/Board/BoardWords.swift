import SwiftUI
import ClassDomain
import ClassSync

/// The words of the Board, and of how a percentage came about. Pure, so `FairScoringScreenTests` covers them.
enum BoardWords {
    /// The one line under the Crew's name on the Board.
    static func note(_ note: BoardNote, name: (String) -> String, myID: String?) -> String {
        switch note {
        case .seasonWaits: return "A season change is waiting for your OK"
        case .perfect(let id): return id == myID ? "You haven’t missed one yet." : "\(name(id)) hasn’t missed one yet."
        case .late: return "Still loading. This may be a little old."
        case .alone: return "It’s just you so far."
        case .endsSunday: return "This week ends Sunday night."
        }
    }

    /// Under the bet on the Board's note.
    static func betTime(_ bet: Bet.Paper) -> String {
        guard bet.isComing else { return "The bet, ends Sunday" }
        return "The bet, starts \(bet.changesOn.map(CrewCopy.weekday) ?? "Monday")"
    }

    /// How somebody's percentage this week came about: on a friend's page, and mine on Me.
    @MainActor
    static func week(of memberID: String, in crew: CrewLook, now: Date, calendar: Calendar) -> String {
        guard let entry = crew.board.first(where: { $0.memberID == memberID }) else { return "" }
        let inTheBet = Set(crew.snapshot?.inTheBet(at: now) ?? [])
        let isAway = (crew.snapshot?.away(at: now) ?? []).contains(memberID)
        let more = extras.value("\(crew.id)|\(memberID)", key: crew.sessions, now: now, until: {
            Standings.goodUntil(crew.sessions, at: now, calendar: calendar)
        }) {
            let week = Scoring.weekInterval(containing: now, calendar: calendar)
            let photos = crew.sessions.filter {
                $0.memberID == memberID && week.start <= $0.scheduledStart && $0.scheduledStart < week.end
                    && $0.hasClassPhoto && $0.scoringState(at: now).isAttended
            }.count
            let streak = Streaks.classStreaks(for: memberID, sessions: crew.sessions, at: now).values.map(\.current).max() ?? 0
            return Extras(photos: photos, streak: streak, makeup: ScoreMakeup(of: memberID, sessions: crew.sessions, in: week, at: now))
        }
        return row(attended: entry.score.attendedCount, counted: entry.score.countedCount, makeup: more.makeup,
                   notInBet: !inTheBet.isEmpty && !inTheBet.contains(memberID), isAway: isAway,
                   sitsOut: isAway && inTheBet.contains(memberID), photos: more.photos, streak: more.streak)
    }

    private struct Extras {
        var photos: Int
        var streak: Int
        var makeup: ScoreMakeup
    }

    @MainActor private static let extras = Memo<[SessionSummary], Extras>()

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
