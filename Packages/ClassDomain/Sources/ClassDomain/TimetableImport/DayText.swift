import Foundation

/// Finds weekdays in text: names, abbreviations and the codes schools use ("MWF", "TTh", "TR"), also mixed
/// and with words between them ("Mon W F", "T and Th", "M to Th").
/// Weekdays are Calendar's: 1 = Sunday … 7 = Saturday.
enum DayText {
    struct Found: Sendable {
        /// Monday first, no duplicates.
        var days: [Int]
        /// "Tue-Thu" (a range or a pair?), or a letter that could be a day was left out. Only the days we're
        /// sure we saw are in `days`.
        var unsure = false
        /// Where they are, with the "and" or "to" between them.
        var ranges: [NSRange] = []
        /// Letters that could be days, but other words are beside them.
        var dropped: [NSRange] = []
        /// "MWF", "T and Th": this timetable writes its days in letters.
        var hasCodes = false
        /// "S M T W T F S": only the letters to choose from.
        var isChoice = false

        /// Nothing but the days, and maybe a time, is there: then a letter is a day.
        var isAlone = false

        /// "R" beside other words: a day, or the letter of a section.
        var isOneLetter: Bool { !isAlone && ranges.count == 1 && ranges[0].length == 1 }
    }

    /// One word that stands for one or more days.
    fileprivate struct Token {
        var range: NSRange
        /// As a code: "Mo" for "Monday".
        var code: String
        var isName: Bool
        var days: [Int]
        var isLetter: Bool { !isName && range.length == 1 }
    }

    private static let name = #"mon(?:days?)?|tue(?:s(?:days?)?)?|wed(?:s|nes(?:days?)?)?|thu(?:r(?:s(?:days?)?)?)?|fri(?:days?)?|sat(?:urdays?)?|sun(?:days?)?"#
    /// Not "Dr. Sun".
    private static let names = Pattern("(?<!\\b(?:dr|prof|professor|mr|mrs|ms|mx)\\.?\\s)(?<![a-z])(?:\(name))(?![a-z])")
    /// "MonWedFri".
    private static let gluedNames = Pattern("(?<![a-z])(?:mon|tue|wed|thu|fri|sat|sun){2,7}(?![a-z])")
    private static let threeLetters = Pattern("mon|tue|wed|thu|fri|sat|sun")
    private static let codes = Pattern(#"(?<![A-Za-z0-9])(?:Mo|Tu|TU|Th|TH|We|Fr|Sa|SA|Su|SU|M|T|W|R|F|S|U)+(?![A-Za-z0-9])"#,
                                       caseInsensitive: false)
    /// What can stand between two days.
    private static let between = Pattern(#"^[\s,;/&+·•|.–—-]*(?:(?:and|to|through|thru)\s+)?$"#)
    private static let hyphen = Pattern(#"^\s*[-–—]\s*$"#)
    private static let rangeWord = Pattern(#"\b(?:to|through|thru)\b"#)
    /// Letters that spell days but mean something else.
    private static let notCodes: Set<String> = ["TUT", "SUM", "US", "MS", "MR", "SMU", "TUM", "RUST", "MUST", "FSU", "WS", "FS", "SS"]
    /// The letter of a section, block or room: "Sec R", "Block F", "F Block", or "Day F" of a rotation. Never a day.
    private static let labelLetter = Pattern(
        #"\b(?:sect?(?:ion)?|blo?ck|blk|group|grp|period|per|pd|room|rm|set|stream|cohort|form|team|wing|floor|unit|part|level|zone|track|slot|house|year|yr|grade|div(?:ision)?|gate|bldg|building|hall|opt(?:ion)?|shift)\b\.?\s*[:#–-]?\s*[A-Z](?![A-Za-z0-9])"#
        + #"|\bclass\s+[A-Z](?![A-Za-z0-9])(?!\s*[,/&]?\s*[MTWRFSU](?![A-Za-z0-9]))"#
        + #"|\bday\s+[A-H](?![A-Za-z0-9])|(?<![A-Za-z0-9])[A-H][ -]day\b"#
        + #"|(?<![A-Za-z0-9])[A-Z] (?:block|blk|period)\b(?!\s*[:#–-]?\s*[A-Z0-9](?![A-Za-z0-9]))"#)

    static func withoutLabelLetters(_ text: String) -> String { text.blanking(labelLetter.matches(in: text).map(\.range)) }

    private static let byPrefix = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
    private static let twoLetters = ["", "Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

    static func day(named text: String) -> Int? { byPrefix[String(text.lowercased().prefix(3))] }

    /// - Parameter allowCodes: also read "MWF" or "R". Only where days are expected (next to a time).
    static func days(in original: String, allowCodes: Bool) -> Found {
        let text = withoutLabelLetters(original)
        var named = names.matches(in: text).compactMap { m in
            day(named: text.slice(m.range)).map { Token(range: m.range, code: twoLetters[$0], isName: true, days: [$0]) }
        }
        for m in gluedNames.matches(in: text) where !named.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) {
            let glued = text.slice(m.range)
            let days = threeLetters.matches(in: glued).compactMap { day(named: glued.slice($0.range)) }
            named.append(Token(range: m.range, code: days.map { twoLetters[$0] }.joined(), isName: true, days: days))
        }
        let coded = !allowCodes ? [] : codes.matches(in: text).compactMap { m -> Token? in
            guard !named.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) else { return nil }
            let code = text.slice(m.range)
            return decode(code).map { Token(range: m.range, code: code, isName: false, days: $0) }
        }
        let all = (named + coded).sorted { $0.range.location < $1.range.location }
        guard !coded.isEmpty else { return found(all, in: text) }

        let runs = runs(all, in: text)
        var kept: [Token] = [], unsure = false
        if coded.contains(where: { $0.days.count > 1 }) {
            // "SAT prep TTh": the code is the days, the other word probably isn't.
            unsure = coded.count > 1 && coded.contains { $0.days.count == 1 } || !named.isEmpty
            let otherLetters = text.blanking(all.map(\.range)).contains(where: \.isLetter)
            for run in runs {
                let usable = run.filter { !$0.isName || (2...6).contains($0.days[0]) }
                let isWithCode = run.contains { $0.days.count > 1 && !$0.isName }
                if isWithCode, let days = decode(usable.map(\.code)) {
                    kept += zip(usable, days).map { $0.with($1) }
                } else if isWithCode {
                    // "R  MWF": a section beside the days.
                    kept += run.filter { !$0.isName && $0.days.count > 1 }
                } else if !otherLetters, run.allSatisfy({ !$0.isName }), decode((kept + run).map(\.code)) != nil {
                    kept += run
                }
            }
        } else if !named.isEmpty {
            for run in runs {
                if run.allSatisfy(\.isName) {
                    kept += run
                } else if run.contains(where: \.isName), let days = decode(run.map(\.code)) {
                    // "Mon W F", "Mon Tue Wed Th". One letter after a name could be the section ("Mon R").
                    kept += zip(run, days).map { $0.with($1) }
                    let letters = run.filter(\.isLetter)
                    if isWide(run, in: text) || (letters.count == 1 && run.count == 2 && isOnlySpaced(run, in: text)) { unsure = true }
                } else {
                    kept += run.filter(\.isName)
                }
            }
        } else {
            let words = text.blanking(coded.map(\.range) + runs.flatMap { gaps($0) })
            // A single day only counts alone or with other days ("M W F"), not in "Lab F".
            if !words.contains(where: \.isLetter) {
                // All seven letters are there to choose from.
                if coded.count > 5, coded.allSatisfy(\.isLetter) { return Found(days: [], unsure: true, isChoice: true) }
                // "M T W T F": the second T is Thursday.
                if let days = decode(coded.map(\.code)) { kept = zip(coded, days).map { $0.with($1) } } else { (kept, unsure) = (coded, coded.count > 1) }
                // "W" and "F" in different columns of a table: one of them may be the section.
                if isWide(coded, in: text) || coded.filter(\.isLetter).count >= 5 { unsure = true }
            } else if let run = runs.first(where: { $0.count > 1 }), let days = decode(run.map(\.code)) {
                // "T and Th Maths", "M W Physics".
                let isFirst = text.slice(NSRange(location: 0, length: run[0].range.location)).allSatisfy(\.isWhitespace)
                let isWritten = !isOnlySpaced(run, in: text)
                if isFirst || isWritten {
                    kept = zip(run, days).map { $0.with($1) }
                    unsure = !isFirst || !isWritten
                }
            }
        }
        var out = found(kept, in: text)
        out.dropped = all.map(\.range).filter { r in !kept.contains { $0.range == r } }
        out.unsure = out.unsure || unsure || !out.dropped.isEmpty
        return out
    }

    /// Days with nothing but commas, "and" or "to" between them.
    private static func runs(_ tokens: [Token], in text: String) -> [[Token]] {
        var out: [[Token]] = []
        for token in tokens {
            if let last = out.last?.last, between.matches(text.slice(gap(last, token))) { out[out.count - 1].append(token) } else { out.append([token]) }
        }
        return out
    }

    private static func gap(_ a: Token, _ b: Token) -> NSRange { NSRange(location: a.range.upperBound, length: b.range.location - a.range.upperBound) }
    private static func gaps(_ run: [Token]) -> [NSRange] { zip(run, run.dropFirst()).map { gap($0, $1) } }
    /// Cells of a table have three spaces between them.
    private static func isWide(_ run: [Token], in text: String) -> Bool { gaps(run).contains { text.slice($0).contains("   ") } }
    private static func isOnlySpaced(_ run: [Token], in text: String) -> Bool { gaps(run).allSatisfy { text.slice($0).allSatisfy(\.isWhitespace) } }

    /// The days of these words, with the ones between "M to Th".
    private static func found(_ tokens: [Token], in text: String) -> Found {
        var out = Found(days: tokens.flatMap(\.days), ranges: tokens.first.map { [$0.range] } ?? [])
        out.hasCodes = tokens.filter { !$0.isName }.flatMap(\.days).count > 1
        let hyphens = zip(tokens, tokens.dropFirst()).filter { hyphen.matches(text.slice(gap($0, $1))) }.count
        for (a, b) in zip(tokens, tokens.dropFirst()) {
            let words = text.slice(gap(a, b))
            if words.contains(where: \.isLetter), between.matches(words) {
                out.ranges[out.ranges.count - 1] = NSUnionRange(out.ranges[out.ranges.count - 1], b.range)
            } else {
                out.ranges.append(b.range)
            }
            guard let from = a.days.last, let to = b.days.first, between.matches(words) else { continue }
            let isWord = rangeWord.matches(words)
            guard isWord || hyphen.matches(words) else { continue }
            if (isWord && from >= 2 && from < to) || (from == 2 && to >= 6) {
                out.days += Array(from...to)
            } else if isWord || tokens.count == 2 || hyphens < tokens.count - 1 {
                // "Tue-Thu": two days or three?
                out.unsure = true
            }
        }
        out.days = mondayFirst(out.days)
        return out
    }

    private static let afterCodes = Pattern(#"^\s*[,:–-]?\s*$"#)
    private static let betweenCodes = Pattern(#"^(?:\s|\s*[,/&–-]\s*|\s*,?\s*(?:and|to|through|thru)\s+)$"#)
    private static let codeWord = Pattern("[A-Za-z]+")

    /// The day codes right before a time: "Lab R", "Physics T Th", "Art M, W and F".
    static func codes(before end: Int, in text: String) -> Found? {
        let head = text.slice(NSRange(location: 0, length: end))
        let words = codeWord.matches(in: head).map(\.range).filter { !["and", "to", "through", "thru"].contains(head.slice($0).lowercased()) }
        guard let last = words.last, afterCodes.matches(head.slice(NSRange(location: last.upperBound, length: end - last.upperBound))) else { return nil }
        // As many words from the end as still spell days in order.
        var run: [Token] = []
        for word in words.reversed() {
            let token = Token(range: word, code: head.slice(word), isName: false, days: [])
            if let next = run.first {
                guard word.length < 3, run.allSatisfy({ $0.range.length < 3 }), betweenCodes.matches(head.slice(gap(token, next))) else { break }
            }
            let longer = [token] + run
            guard !notCodes.contains(longer.map(\.code).joined()), let days = decode(longer.map(\.code)) else { break }
            run = zip(longer, days).map { $0.with($1) }
        }
        return run.isEmpty ? nil : found(run, in: head)
    }

    static func mondayFirst(_ days: some Sequence<Int>) -> [Int] { Set(days).sorted { ($0 + 5) % 7 < ($1 + 5) % 7 } }

    /// "TTh" → Tuesday, Thursday. Nil unless the days come in order, which most other words don't.
    static func decode(_ code: String) -> [Int]? { notCodes.contains(code) ? nil : decode([code])?.first }

    /// The days of each code, read one after the other: a "T" after Tuesday or Wednesday is Thursday.
    private static func decode(_ codes: [String]) -> [[Int]]? {
        var out: [Int] = [], parts: [[Int]] = []
        for code in codes {
            let start = out.count
            var rest = Substring(code)
            while let c = rest.first {
                let day: Int, length: Int
                switch rest.prefix(2).uppercased() {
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
            parts.append(Array(out[start...]))
        }
        // Sunday may also come first.
        func ascending(_ xs: [Int]) -> Bool { zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 } }
        return !out.isEmpty && (ascending(out.map { ($0 + 5) % 7 }) || ascending(out.map { $0 - 1 })) ? parts : nil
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

    /// "12", "Jan 12", "2027": only a date, without its day.
    static func isDate(_ text: String) -> Bool {
        !text.contains(":") && text.blanking(dateParts.matches(in: text).map(\.range)).allSatisfy(\.isWhitespace)
    }

    /// "Tuesday".
    static func name(of day: Int) -> String {
        ["", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][day]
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

private extension DayText.Token {
    func with(_ days: [Int]) -> DayText.Token {
        var copy = self
        copy.days = days
        return copy
    }
}
