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

        /// Nothing but the days, and maybe a time, is there: then a letter is a day.
        var isAlone = false

        /// "R" beside other words: a day, or the letter of a section.
        var isOneLetter: Bool { !isAlone && ranges.count == 1 && ranges[0].length == 1 }
    }

    private static let name = #"mon(?:days?)?|tue(?:s(?:days?)?)?|wed(?:s|nes(?:days?)?)?|thu(?:r(?:s(?:days?)?)?)?|fri(?:days?)?|sat(?:urdays?)?|sun(?:days?)?"#
    /// Not "Dr. Sun".
    private static let names = Pattern("(?<!\\b(?:dr|prof|professor|mr|mrs|ms|mx)\\.?\\s)(?<![a-z])(?:\(name))(?![a-z])")
    /// "MonWedFri".
    private static let gluedNames = Pattern("(?<![a-z])(?:mon|tue|wed|thu|fri|sat|sun){2,7}(?![a-z])")
    private static let threeLetters = Pattern("mon|tue|wed|thu|fri|sat|sun")
    private static let codes = Pattern(#"(?<![A-Za-z0-9])(?:Mo|Tu|TU|Th|TH|We|Fr|Sa|SA|Su|SU|M|T|W|R|F|S|U)+(?![A-Za-z0-9])"#,
                                       caseInsensitive: false)
    private static let hyphen = Pattern(#"^\s*(?:[-–—]|to|through|thru)\s*$"#)
    /// Letters that spell days but mean something else.
    private static let notCodes: Set<String> = ["TUT", "SUM", "US", "MS", "MR", "SMU", "TUM", "RUST", "MUST", "FSU", "WS", "FS", "SS"]
    /// The letter of a section, block or room: "Sec R", "Block F", "F Block". Never a day.
    private static let labelLetter = Pattern(
        #"\b(?:sect?(?:ion)?|blo?ck|blk|group|grp|period|per|pd|room|rm|set|stream|cohort|form|team|wing|floor|unit|part|level|zone|track|slot|house|year|yr|grade|div(?:ision)?|gate|bldg|building|hall|opt(?:ion)?|shift)\b\.?\s*[:#–-]?\s*[A-Z](?![A-Za-z0-9])"#
        + #"|\bclass\s+[A-Z](?![A-Za-z0-9])(?!\s*[,/&]?\s*[MTWRFSU](?![A-Za-z0-9]))"#
        + #"|(?<![A-Za-z0-9])[A-Z] (?:block|blk|period)\b(?!\s*[:#–-]?\s*[A-Z0-9](?![A-Za-z0-9]))"#)

    static func withoutLabelLetters(_ text: String) -> String { text.blanking(labelLetter.matches(in: text).map(\.range)) }

    private static let byPrefix = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]

    static func day(named text: String) -> Int? { byPrefix[String(text.lowercased().prefix(3))] }

    /// - Parameter allowCodes: also read "MWF" or "R". Only where days are expected (next to a time).
    static func days(in original: String, allowCodes: Bool) -> Found {
        let text = withoutLabelLetters(original)
        var hits: [(range: NSRange, days: [Int])] = []
        var mixed = false
        for m in names.matches(in: text) {
            if let d = day(named: text.slice(m.range)) { hits.append((m.range, [d])) }
        }
        for m in gluedNames.matches(in: text) where !hits.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) {
            let glued = text.slice(m.range)
            hits.append((m.range, threeLetters.matches(in: glued).compactMap { day(named: glued.slice($0.range)) }))
        }
        if allowCodes {
            var found = codes.matches(in: text).compactMap { m in
                decode(text.slice(m.range)).map { (range: m.range, days: $0) }
            }
            // "Dr. Sun MWF", "SAT prep TTh": the code is the days, the other word probably isn't.
            if !hits.isEmpty, !found.contains(where: { $0.days.count > 1 }) { found = [] }
            if !hits.isEmpty, !found.isEmpty { mixed = true }
            // "R  MWF": a section letter beside the days. "MW F" is all days, as they're in order.
            if found.contains(where: { $0.days.count > 1 }), found.contains(where: { $0.days.count == 1 }) {
                mixed = true
                let order = found.flatMap(\.days).map { ($0 + 5) % 7 }
                if !zip(order, order.dropFirst()).allSatisfy({ $0 < $1 }) { found.removeAll { $0.days.count == 1 } }
            }
            // A single day only counts if it stands alone or with other day letters ("M W F"), not "Room F".
            let rest = text.blanking(found.map(\.range))
            if rest.contains(where: \.isLetter) { found.removeAll { $0.days.count == 1 } }
            // "W" and "F" in different columns of a table: one of them may be the section.
            if found.allSatisfy({ $0.days.count == 1 }), zip(found, found.dropFirst()).contains(where: { $1.range.location - $0.range.upperBound >= 3 }) {
                mixed = true
            }
            // "M T W T F": the second T is Thursday. All seven are only the letters to choose from.
            let letters = found.filter { $0.days.count == 1 && $0.range.length == 1 }
            if letters.count > 1, letters.count == found.count {
                if letters.count > 5 {
                    found = []
                } else if let together = decode(letters.map { text.slice($0.range) }.joined()) {
                    for i in found.indices { found[i].days = [together[i]] }
                }
                if letters.count >= 5 { mixed = true }
            }
            if !found.isEmpty { hits = found }
        }
        hits.sort { $0.range.location < $1.range.location }
        var out = Found(days: hits.flatMap(\.days), unsure: mixed, ranges: hits.map(\.range))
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

    private static let codesAtEnd = Pattern(#"(?<![A-Za-z0-9])[A-Za-z]{1,7}(?:(?:\s*[,/&]\s*|\s)[A-Za-z]{1,2})*\s*[,:–-]?\s*$"#)

    /// The day codes right before a time: "Lab R", "Physics T Th", "Art M W F".
    static func codes(before end: Int, in text: String) -> Found? {
        let head = text.slice(NSRange(location: 0, length: end))
        guard let match = codesAtEnd.matches(in: head).last else { return nil }
        // As many words from the end as still spell days in order.
        let words = codeWord.matches(in: head).map(\.range).filter { $0.location >= match.range.location }
        var best: Found?
        for first in words.indices.reversed() {
            let run = words[first...]
            guard run.count == 1 || run.allSatisfy({ $0.length < 3 }), let days = decode(run.map { head.slice($0) }.joined()) else { break }
            best = Found(days: mondayFirst(days), ranges: [NSRange(location: run[first].location, length: words[words.count - 1].upperBound - run[first].location)])
        }
        return best
    }

    private static let codeWord = Pattern("[A-Za-z]+")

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
                case "T": day = out.contains(3) || out.contains(4) ? 5 : 3   // "MTWTF", "WTF": this T is Thursday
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
