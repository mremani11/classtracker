import Foundation

/// Invite codes for joining a Crew: short, easy to read aloud and to type.
///
/// Six characters from a 31-letter alphabet with the look-alikes removed (no I, L, O, 0, 1),
/// about 887 million codes. Shown as `ABC DEF`; typing accepts any case, spaces and dashes.
/// `firebase/firestore.rules` checks the same shape (`^[A-HJKMNP-Z2-9]{6}$`): keep them in step.
public enum InviteCode {
    public static let alphabet: [Character] = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let length = 6
    /// What people type for a letter or number that no code has.
    private static let lookAlikes: Set<Character> = ["I", "L", "O", "0", "1"]
    /// Longer than any way to write one code: somebody's whole message.
    private static let longestWritten = 12

    public static func generate() -> String {
        var rng = SystemRandomNumberGenerator()
        return generate(using: &rng)
    }

    public static func generate<R: RandomNumberGenerator>(using rng: inout R) -> String {
        String((0..<length).map { _ in alphabet[Int(rng.next(upperBound: UInt64(alphabet.count)))] })
    }

    /// The stored form (`ABCDEF`), or nil if the input is not a valid code.
    /// Uppercases and drops spaces and dashes, so "abc-def" and "ABC DEF" both work.
    public static func normalize(_ input: String) -> String? {
        let cleaned = input.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard cleaned.count == length, cleaned.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return cleaned
    }

    /// `ABCDEF` → `ABC DEF`, for reading aloud and sharing.
    public static func display(_ code: String) -> String {
        guard code.count == length else { return code }
        let mid = code.index(code.startIndex, offsetBy: length / 2)
        return "\(code[..<mid]) \(code[mid...])"
    }

    /// The code in a pasted text: the code alone in any case, or the last one in capitals in a whole
    /// message ("… Open Tendance and type K7M 4QX"; the Crew's name comes before it).
    public static func find(in text: String) -> String? {
        if let code = normalize(text) { return code }
        let words = text.split { $0.isWhitespace || $0 == "-" }
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
        for i in words.indices.reversed() {
            if words[i].count == length, isInCapitals(words[i]) { return words[i] }
            if i > words.startIndex, words[i].count == length / 2, words[i - 1].count == length / 2,
               isInCapitals(words[i - 1] + words[i]) { return words[i - 1] + words[i] }
        }
        return nil
    }

    private static func isInCapitals(_ word: String) -> Bool { word.allSatisfy { alphabet.contains($0) } }

    /// What the code field holds after typing or pasting `input`: at most six characters that can be in a
    /// code. A message without a code in it gives nothing, not its first letters.
    public static func typed(_ input: String) -> String {
        if let code = find(in: input) { return code }
        guard input.count <= longestWritten else { return "" }
        return String(input.uppercased().filter { alphabet.contains($0) }.prefix(length))
    }

    /// Somebody typed a character that looks like another one, so it was left out of the field.
    public static func hasLookAlike(_ input: String) -> Bool {
        input.count <= longestWritten && input.uppercased().contains { lookAlikes.contains($0) }
    }
}

/// Display and Crew names: trimmed, inner whitespace collapsed, length-limited.
/// The limits match `validName` / `validGroupName` in `firebase/firestore.rules`.
public enum CircleNames {
    public static let maxDisplayName = 24
    public static let maxGroupName = 40

    public static func displayName(_ input: String) -> String? { clean(input, max: maxDisplayName) }
    public static func groupName(_ input: String) -> String? { clean(input, max: maxGroupName) }

    private static func clean(_ input: String, max: Int) -> String? {
        let collapsed = input.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !collapsed.isEmpty, collapsed.count <= max else { return nil }
        return collapsed
    }
}
