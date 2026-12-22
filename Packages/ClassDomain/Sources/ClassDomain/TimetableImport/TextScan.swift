import Foundation

/// Small regular expression helper over `NSRegularExpression` (the same on iPhone and Linux).
struct Pattern: @unchecked Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String, caseInsensitive: Bool = true) {
        // The patterns are constants in this module and covered by tests.
        regex = try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    struct Match {
        var range: NSRange
        /// Group 0 is the whole match; nil = the group didn't take part.
        var groups: [String?]
    }

    func matches(in text: String) -> [Match] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            Match(range: m.range, groups: (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            })
        }
    }

    func matches(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}

extension String {
    /// The text with these ranges replaced by spaces, so other positions don't move.
    func blanking(_ ranges: [NSRange]) -> String {
        let s = NSMutableString(string: self)
        for r in ranges { s.replaceCharacters(in: r, with: String(repeating: " ", count: r.length)) }
        return s as String
    }

    func slice(_ range: NSRange) -> String { (self as NSString).substring(with: range) }

    /// Single spaces, and no spaces or punctuation left at the ends.
    var tidied: String {
        split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—,;:/|·•()[]&+@."))
    }
}
