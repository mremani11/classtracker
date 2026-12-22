import Foundation

/// Finds weekdays in text: names, abbreviations and the codes schools use ("MWF", "TTh", "TR").
/// Weekdays are Calendar's: 1 = Sunday … 7 = Saturday.
enum DayText {
    struct Found: Sendable {
        /// Monday first, no duplicates.
        var days: [Int]
        /// "Tue-Thu": a range or a pair? Only the days we saw are in `days`.
        var unsure = false
        var ranges: [NSRange] = []
    }

    private static let name = #"mon(?:days?)?|tue(?:s(?:days?)?)?|wed(?:s|nes(?:days?)?)?|thu(?:r(?:s(?:days?)?)?)?|fri(?:days?)?|sat(?:urdays?)?|sun(?:days?)?"#
    private static let names = Pattern("(?<![a-z])(?:\(name))(?![a-z])")
    /// "MonWedFri".
    private static let gluedNames = Pattern("(?<![a-z])(?:mon|tue|wed|thu|fri|sat|sun){2,7}(?![a-z])")
    private static let threeLetters = Pattern("mon|tue|wed|thu|fri|sat|sun")
    private static let codes = Pattern(#"(?<![A-Za-z0-9])(?:Mo|Tu|TU|Th|TH|We|Fr|Sa|SA|Su|SU|M|T|W|R|F|S|U)+(?![A-Za-z0-9])"#,
                                       caseInsensitive: false)
    private static let hyphen = Pattern(#"^\s*(?:[-–—]|to|through|thru)\s*$"#)
    /// Letters that spell days but mean something else.
    private static let notCodes: Set<String> = ["TUT", "SUM", "US", "MS", "MR", "SMU", "TUM", "RUST", "MUST", "FSU"]

    private static let byPrefix = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]

    static func day(named text: String) -> Int? { byPrefix[String(text.lowercased().prefix(3))] }

    /// - Parameter allowCodes: also read "MWF" or "R". Only where days are expected (next to a time).
    static func days(in text: String, allowCodes: Bool) -> Found {
        var hits: [(range: NSRange, days: [Int])] = []
        for m in names.matches(in: text) {
            if let d = day(named: text.slice(m.range)) { hits.append((m.range, [d])) }
        }
        for m in gluedNames.matches(in: text) where !hits.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) {
            let glued = text.slice(m.range)
            hits.append((m.range, threeLetters.matches(in: glued).compactMap { day(named: glued.slice($0.range)) }))
        }
        if allowCodes && hits.isEmpty {
            var found = codes.matches(in: text).compactMap { m in
                decode(text.slice(m.range)).map { (range: m.range, days: $0) }
            }
            // A single day only counts if it stands alone or with other day letters ("M W F"), not "Room F".
            let rest = text.blanking(found.map(\.range))
            if rest.contains(where: \.isLetter) { found.removeAll { $0.days.count == 1 } }
            hits = found
        }
        hits.sort { $0.range.location < $1.range.location }
        var out = Found(days: hits.flatMap(\.days), ranges: hits.map(\.range))
        for (a, b) in zip(hits, hits.dropFirst()) {
            let gap = NSRange(location: a.range.upperBound, length: b.range.location - a.range.upperBound)
            guard let from = a.days.last, let to = b.days.first, hyphen.matches(text.slice(gap)) else { continue }
            if from == 2 && to >= 6 {
                out.days += Array(from...to)
            } else if hits.count == 2 {
                out.unsure = true
            }
        }
        out.days = mondayFirst(out.days)
        return out
    }

    static func mondayFirst(_ days: some Sequence<Int>) -> [Int] { Set(days).sorted { ($0 + 5) % 7 < ($1 + 5) % 7 } }

    /// "TTh" → Tuesday, Thursday. Nil unless the days come in order, which most other words don't.
    static func decode(_ code: String) -> [Int]? {
        guard !notCodes.contains(code) else { return nil }
        var rest = Substring(code)
        var out: [Int] = []
        while let c = rest.first {
            let two = rest.prefix(2)
            let day: Int, length: Int
            switch two.uppercased() {
            case "MO": (day, length) = (2, 2)
            case "TU": (day, length) = (3, 2)
            case "WE": (day, length) = (4, 2)
            case "TH": (day, length) = (5, 2)
            case "FR": (day, length) = (6, 2)
            case "SA": (day, length) = (7, 2)
            case "SU": (day, length) = (1, 2)
            default:
                length = 1
                switch c {
                case "M": day = 2
                case "T": day = out.contains(3) ? 5 : 3   // "MTWTF": the second T is Thursday
                case "W": day = 4
                case "R": day = 5
                case "F": day = 6
                case "S": day = 7
                case "U": day = 1
                default: return nil
                }
            }
            out.append(day)
            rest = rest.dropFirst(length)
        }
        let order = out.map { ($0 + 5) % 7 }
        // Sunday may also come first.
        let sundayFirst = out.map { $0 - 1 }
        func ascending(_ xs: [Int]) -> Bool { zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 } }
        return !out.isEmpty && (ascending(order) || ascending(sundayFirst)) ? out : nil
    }

    // MARK: Headings

    private static let dateParts = Pattern(
        #"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]*\b\.?|\b20\d\d\b|\b\d{1,2}(?:st|nd|rd|th)?\b|today|[/.,·|–—-]"#)

    /// The day when the text is only a day, maybe with its date: "Monday", "MON 12", "Mon, Jan 12".
    static func heading(_ text: String) -> Int? {
        guard !text.contains(":") else { return nil }
        let found = days(in: text, allowCodes: false)
        guard found.days.count == 1, found.ranges.count == 1 else { return nil }
        let rest = text.blanking(found.ranges)
        return rest.blanking(dateParts.matches(in: rest).map(\.range)).allSatisfy(\.isWhitespace) ? found.days[0] : nil
    }

    /// One or two letters at the top of a column: "M", "Tu", "W". `T` and `S` depend on their neighbours.
    static func columnLetter(_ text: String) -> [Int]? {
        switch text.trimmingCharacters(in: .punctuationCharacters).uppercased() {
        case "M", "MO": return [2]
        case "T": return [3, 5]
        case "TU": return [3]
        case "W", "WE": return [4]
        case "TH", "R": return [5]
        case "F", "FR": return [6]
        case "S": return [7, 1]
        case "SA": return [7]
        case "SU", "U": return [1]
        default: return nil
        }
    }
}
