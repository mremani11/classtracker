import Foundation

/// How a timetable writes its times, decided from all of its text.
enum ClockStyle: Sendable {
    /// AM or PM appears somewhere.
    case twelveHour
    /// 13:00 or later, or 09:00 with a zero, and no AM or PM.
    case twentyFourHour
    case unknown

    static func of(_ texts: [String]) -> ClockStyle {
        let atoms = texts.flatMap { ClockText.atoms(in: $0) }.filter(\.isStrong)
        if atoms.contains(where: { $0.meridiem != nil }) { return .twelveHour }
        if atoms.contains(where: { $0.hour >= 13 || $0.isPadded }) { return .twentyFourHour }
        return .unknown
    }
}

/// Finds times in text: "9:00 AM - 9:50 AM", "9-10am", "14:30 to 16:30", "14h30", "930-1045". And lengths,
/// which look like times but aren't: "50m", "1h 15m".
enum ClockText {
    enum Meridiem: Sendable { case am, pm }

    /// One time as written.
    struct Atom: Sendable {
        var hour: Int
        var minute: Int
        var meridiem: Meridiem?
        /// "09:00".
        var isPadded: Bool
        /// Is a time on its own. The others ("9", "9.00", "0900") only count next to another time.
        var isStrong: Bool
        var kind: Kind
        var range: NSRange
        /// "1h15": quarter past one, or, right after another time, how long it takes.
        var mayBeLength = false

        enum Kind: Sendable { case clock, dotted, hourOnly, digits }

        /// Minutes after midnight this could mean.
        func candidates(literal: Bool) -> [Int] {
            let m = minute
            switch meridiem {
            case .am: return [(hour % 12) * 60 + m]
            case .pm: return [(hour % 12 + 12) * 60 + m]
            case nil:
                if hour == 0 || hour >= 13 || literal { return [hour * 60 + m] }
                return hour == 12 ? [12 * 60 + m, m] : [hour * 60 + m, (hour + 12) * 60 + m]
            }
        }
    }

    /// A start, usually with an end.
    struct Span: Sendable {
        var start: Atom
        var end: Atom?
        /// How long it is, instead of an end ("9:00 AM", "50 min").
        var length: Int?
        var range: NSRange
        /// The start was written but can't be read ("?? - 12:15 PM"): this one time is the end.
        var isEndOnly = false

        /// Start and end in minutes after midnight. `guessed`: AM or PM wasn't given and both were possible.
        func resolved(style: ClockStyle) -> (start: Int?, end: Int?, guessed: Bool) {
            // "1:00" in a 24-hour timetable isn't 1 am: someone left the PM out.
            func literal(_ a: Atom) -> Bool { style == .twentyFourHour && (a.hour >= 7 || a.isPadded) }
            if isEndOnly {
                let ends = start.candidates(literal: literal(start))
                return (nil, ends.min { Self.preference($0) < Self.preference($1) }, isGuess(start, ends, style))
            }
            let starts = start.candidates(literal: literal(start))
            guard let end else {
                let best = starts.min { Self.preference($0) < Self.preference($1) }
                let last = best.flatMap { b in length.map { b + $0 } }
                return (best, last.flatMap { $0 < 24 * 60 ? $0 : nil }, isGuess(start, starts, style))
            }
            let ends = end.candidates(literal: literal(end))
            let pairs = starts.flatMap { s in ends.map { (s, $0) } }
                .filter { ClockText.plausibleMinutes.contains($0.1 - $0.0) }
            guard let best = pairs.min(by: { a, b in
                (a.1 - a.0, Self.preference(a.0)) < (b.1 - b.0, Self.preference(b.0))
            }) else {
                return (starts.min { Self.preference($0) < Self.preference($1) }, nil, isGuess(start, starts, style))
            }
            let choices = Set(pairs.map(\.0))
            return (best.0, best.1, isGuess(start, Array(choices), style) && end.meridiem == nil)
        }

        /// Classes start between 7:00 and 19:00 unless the text says otherwise.
        private static func preference(_ minute: Int) -> Int { (7 * 60..<19 * 60).contains(minute) ? 0 : 1 }

        private func isGuess(_ a: Atom, _ candidates: [Int], _ style: ClockStyle) -> Bool {
            guard a.meridiem == nil, candidates.count > 1 else { return false }
            switch style {
            case .twelveHour: return true          // the others say it, this one doesn't
            case .twentyFourHour: return a.hour < 7
            case .unknown: return (5...7).contains(a.hour)   // early morning or evening
            }
        }
    }

    /// Shortest and longest class we believe.
    static let plausibleMinutes = 10...(6 * 60)

    /// Something short with a digit or "am" in it, then a dash.
    private static let brokenStart = Pattern(#"(?:^|\s)(?:\d+[A-Za-z:.|][A-Za-z\d:.|]*|[OIl|]\S{0,3}[ap]m)\s*[-–—]+\s*$"#)

    // MARK: Finding them

    private static let atomPattern = Pattern(
        #"(?<![\d:.,/$#])(?:(\d{1,2})\s?([:.h])\s?(\d{2})(?!\d)|(\d{3,4})(?![\d])|(\d{1,2})(?![\d:./]))(?:\s?([ap])\.?\s?m\b\.?|([ap])(?![a-z0-9]))?"#)
    private static let separator = Pattern(#"^\s*(?:[-–—−~→>]+|to|until|till|à)\s*$"#)

    static func atoms(in text: String) -> [Atom] {
        let clean = fixingDigits(text), lengths = lengths(in: text).map(\.range)
        return atomPattern.matches(in: clean).compactMap { m in
            if lengths.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) { return nil }
            let g = m.groups
            let fullMeridiem = g[6].map { $0.lowercased() == "a" ? Meridiem.am : .pm }
            let shortMeridiem = g[7].map { $0.lowercased() == "a" ? Meridiem.am : .pm }
            let meridiem = fullMeridiem ?? shortMeridiem
            let atom: Atom
            if let h = g[1].flatMap({ Int($0) }), let min = g[3].flatMap({ Int($0) }) {
                let dotted = g[2] == "."
                atom = Atom(hour: h, minute: min, meridiem: meridiem, isPadded: g[1]?.hasPrefix("0") == true,
                            isStrong: !dotted || meridiem != nil, kind: dotted ? .dotted : .clock, range: m.range,
                            mayBeLength: g[2]?.lowercased() == "h" && meridiem == nil && (1...6).contains(h) && g[1]?.hasPrefix("0") != true)
            } else if let digits = g[4], let n = Int(digits) {
                atom = Atom(hour: n / 100, minute: n % 100, meridiem: meridiem, isPadded: digits.hasPrefix("0"),
                            isStrong: false, kind: .digits, range: m.range)
            } else if let h = g[5].flatMap({ Int($0) }) {
                atom = Atom(hour: h, minute: 0, meridiem: meridiem, isPadded: false, isStrong: fullMeridiem != nil,
                            kind: .hourOnly, range: m.range)
            } else {
                return nil
            }
            guard atom.minute < 60, atom.hour <= 23, atom.meridiem == nil || (1...12).contains(atom.hour) else { return nil }
            return atom
        }
    }

    /// Every time in the text. `joinNeighbours`: two times with only spaces or a line break between
    /// them are a start and an end ("9:00 AM" above "9:50 AM").
    static func spans(in text: String, joinNeighbours: Bool) -> [Span] {
        let atoms = atoms(in: text), lengths = lengths(in: text)
        var out: [Span] = []
        var i = 0
        while i < atoms.count {
            let a = atoms[i]
            func gap(to range: NSRange) -> String? {
                range.location < a.range.upperBound ? nil : text.slice(NSRange(location: a.range.upperBound, length: range.location - a.range.upperBound))
            }
            // "9:00 AM 1h 15m". Three hours or more in a column of their own can be credits.
            if a.isStrong, let l = lengths.first(where: { $0.range.location >= a.range.upperBound }), let minutes = l.minutes,
               let between = gap(to: l.range), beforeLength.matches(between), minutes <= 150 || between.count < 3 {
                out.append(Span(start: a, end: nil, length: minutes, range: NSUnionRange(a.range, l.range)))
                i += 1
                continue
            }
            if i + 1 < atoms.count {
                let b = atoms[i + 1]
                // "9:00 AM 1h15", without a dash.
                if b.mayBeLength, a.isStrong, !a.mayBeLength, a.hour < 24, !text.slice(a.range).lowercased().contains("h"),
                   let between = gap(to: b.range), between.allSatisfy({ $0.isWhitespace || "(,·•".contains($0) }) {
                    out.append(Span(start: a, end: nil, length: b.hour * 60 + b.minute, range: NSUnionRange(a.range, b.range)))
                    i += 2
                    continue
                }
                let gap = NSRange(location: a.range.upperBound, length: b.range.location - a.range.upperBound)
                let between = text.slice(gap)
                let written = separator.matches(between)
                let stacked = joinNeighbours && a.isStrong && b.isStrong && between.allSatisfy(\.isWhitespace)
                // Two full times with "-" between them belong together even when they make no sense: then the
                // end comes out as missing.
                if (written && a.isStrong && b.isStrong) || ((written || stacked) && isPair(a, b)) {
                    out.append(Span(start: a, end: b, range: NSUnionRange(a.range, b.range)))
                    i += 2
                    continue
                }
            }
            if a.isStrong {
                let before = text.slice(NSRange(location: 0, length: a.range.location))
                out.append(Span(start: a, end: nil, range: a.range, isEndOnly: brokenStart.matches(before)))
            }
            i += 1
        }
        // One start and one length, further apart: "9:00 AM  SCI 101  50 min".
        if out.count == 1, out[0].end == nil, out[0].length == nil, !out[0].isEndOnly {
            let usable = lengths.compactMap(\.minutes)
            if usable.count == 1, usable[0] <= 150 { out[0].length = usable[0] }
        }
        return out
    }

    // MARK: Lengths

    struct Length: Sendable {
        /// Nil: a length, but not of the class ("10 min before", "3 hrs per week").
        var minutes: Int?
        var range: NSRange
    }

    /// One digit may have been misread as a letter ("lh 15m"). A lone "M" or "H" in capitals is a day or part
    /// of a code.
    private static let lengthPattern = Pattern(
        #"(?<![\dA-Za-z:.,/])(?:(\d):(\d{2})\s?(?:h|[Hh][Rr][Ss]?|HRS?|[Hh][Oo][Uu][Rr][Ss]?)|([1-6Il|](?:[.,]\d{1,2})?)\s?(?:h|H(?=\s?\d{1,2}\s?M)|[Hh][Rr][Ss]?\.?|[Hh][Oo][Uu][Rr][Ss]?)(?:\s?(?:,|and|&)?\s?([\dOoIl|]{1,2})\s?(?:m|M(?![A-Za-z])|[Mm][Ii][Nn](?:[Ss]|[Uu][Tt][Ee][Ss]?)?)|\s(\d{2})(?![\d:.h]))?|([\dOoIl|]{1,3})\s?(?:m|[Mm][Ii][Nn](?:[Ss]|[Uu][Tt][Ee][Ss]?)?))(?![A-Za-z\d])\.?"#,
        caseInsensitive: false)
    private static let notItsLength = Pattern(
        #"^\s*(?:before|after|early|late|ago|left|until|walk|drive|break|away|prior|notice|(?:per|a|each|/)\s?(?:day|w(?:ee)?k|month)|weekly|credits?|units?)\b"#)
    private static let beforeLength = Pattern(#"^[\s(,·•|–—-]*(?:for\s+)?$"#)

    /// Every length in the text, so they aren't taken for times or names.
    static func lengths(in text: String) -> [Length] {
        func number(_ s: String?) -> Int? {
            s.flatMap { Int(String($0.map { c -> Character in c == "O" || c == "o" ? "0" : (c == "I" || c == "l" || c == "|") ? "1" : c })) }
        }
        return lengthPattern.matches(in: text).compactMap { m in
            let g = m.groups
            // "Ill m": something else.
            guard text.slice(m.range).contains(where: \.isNumber) else { return nil }
            var minutes: Int?
            if let h = number(g[1]), let min = number(g[2]) {
                minutes = h * 60 + min
            } else if let hours = g[3] {
                if let whole = number(hours) {
                    minutes = whole * 60 + (number(g[4]) ?? number(g[5]) ?? 0)
                } else if let part = Double(hours.replacingOccurrences(of: ",", with: ".")) {
                    minutes = Int((part * 60).rounded())
                }
            } else {
                minutes = number(g[6])
            }
            let after = text.slice(NSRange(location: m.range.upperBound, length: (text as NSString).length - m.range.upperBound))
            let isIts = minutes.map(plausibleMinutes.contains) == true && !notItsLength.matches(after)
            return Length(minutes: isIts ? minutes : nil, range: m.range)
        }
    }

    /// The length, when the text says nothing else.
    static func length(alone text: String) -> Int? {
        let all = lengths(in: text)
        if all.count == 1, let minutes = all[0].minutes, text.blanking([all[0].range]).tidied.isEmpty { return minutes }
        let atoms = atoms(in: text)
        guard atoms.count == 1, atoms[0].mayBeLength, text.blanking([atoms[0].range]).tidied.isEmpty else { return nil }
        return atoms[0].hour * 60 + atoms[0].minute
    }

    /// The text without its times and lengths.
    static func blankingTimes(_ text: String, joinNeighbours: Bool) -> String {
        text.blanking(spans(in: text, joinNeighbours: joinNeighbours).map(\.range) + lengths(in: text).map(\.range))
    }

    /// Do these two make a start and an end, rather than a section number and a time, or two years?
    private static func isPair(_ a: Atom, _ b: Atom) -> Bool {
        switch (a.isStrong, b.isStrong) {
        case (true, true), (true, false), (false, true):
            if a.kind == .digits || b.kind == .digits { return false }
        case (false, false):
            guard a.kind == b.kind, a.kind != .hourOnly else { return false }
            if a.kind == .digits && (a.minute % 5 != 0 || b.minute % 5 != 0) { return false }
        }
        return a.candidates(literal: false).contains { s in
            b.candidates(literal: false).contains { plausibleMinutes.contains($0 - s) }
        }
    }

    /// "1O:3O" → "10:30", only around a colon or before "am". Same length, so ranges still fit.
    static func fixingDigits(_ text: String) -> String {
        let out = NSMutableString(string: text)
        for m in misreadClock.matches(in: text) + misreadHour.matches(in: text) {
            let word = text.slice(m.range)
            let digits = word.contains(":") ? word : String(word.dropLast(2))
            let fixed = digits.map { c -> Character in
                c == "O" || c == "o" ? "0" : (c == "I" || c == "l" || c == "|") ? "1" : c
            }
            out.replaceCharacters(in: NSRange(location: m.range.location, length: (digits as NSString).length), with: String(fixed))
        }
        return out as String
    }

    private static let misreadClock = Pattern(#"(?<![A-Za-z])[\dOIl|]{1,2}:[\dOIl|]{2}"#, caseInsensitive: false)
    /// "llam", "1Oam", "lpm".
    private static let misreadHour = Pattern(#"(?<![A-Za-z\d:])(?:[1Il|][\dOoIl|]|[Il|])[ap]m\b"#, caseInsensitive: false)
}
