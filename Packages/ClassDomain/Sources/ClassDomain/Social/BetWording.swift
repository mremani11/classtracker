import Foundation

/// The bet is anything people type, under the printed line "Whoever goes to class least". Pure.
public enum BetWording {
    /// True when the text finishes that line ("buys everyone coffee"): it starts with a small letter.
    /// Anything else ("Loser pays", older bets) is a sentence of its own and is shown without the line.
    public static func finishesTheLine(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).first?.isLowercase ?? false
    }

    /// The bet on one line, for "Oscar buys everyone coffee". Nil when it can't be read that way or is
    /// longer than `limit` characters.
    public static func ending(_ text: String, limit: Int = 60) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard finishesTheLine(line), line.count <= limit, !line.contains(where: \.isNewline) else { return nil }
        return line
    }
}
