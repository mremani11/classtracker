import Foundation

/// Invite codes for joining a circle: short, easy to read aloud and to type.
///
/// Six characters from a 31-letter alphabet with the look-alikes removed (no I, L, O, 0, 1),
/// about 887 million codes. Shown as `ABC-DEF`; typing accepts any case, spaces and dashes.
/// `firebase/firestore.rules` checks the same shape (`^[A-HJKMNP-Z2-9]{6}$`): keep them in step.
enum InviteCode {
    static let alphabet: [Character] = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    static let length = 6

    static func generate() -> String {
        var rng = SystemRandomNumberGenerator()
        return generate(using: &rng)
    }

    static func generate<R: RandomNumberGenerator>(using rng: inout R) -> String {
        String((0..<length).map { _ in alphabet[Int(rng.next(upperBound: UInt64(alphabet.count)))] })
    }

    /// The stored form (`ABCDEF`), or nil if the input is not a valid code.
    /// Uppercases and drops spaces and dashes, so "abc-def" and "ABC DEF" both work.
    static func normalize(_ input: String) -> String? {
        let cleaned = input.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard cleaned.count == length, cleaned.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return cleaned
    }

    /// `ABCDEF` → `ABC-DEF`, for reading aloud and sharing.
    static func display(_ code: String) -> String {
        guard code.count == length else { return code }
        let mid = code.index(code.startIndex, offsetBy: length / 2)
        return "\(code[..<mid])-\(code[mid...])"
    }
}

/// Display and circle names: trimmed, inner whitespace collapsed, length-limited.
/// The limits match `validName` / `validGroupName` in `firebase/firestore.rules`.
enum CircleNames {
    static let maxDisplayName = 24
    static let maxGroupName = 40

    static func displayName(_ input: String) -> String? { clean(input, max: maxDisplayName) }
    static func groupName(_ input: String) -> String? { clean(input, max: maxGroupName) }

    private static func clean(_ input: String, max: Int) -> String? {
        let collapsed = input.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !collapsed.isEmpty, collapsed.count <= max else { return nil }
        return collapsed
    }
}
