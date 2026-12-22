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

/// Finds times in text: "9:00 AM - 9:50 AM", "9-10am", "14:30 to 16:30", "14h30", "930-1045".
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
                return (best, nil, isGuess(start, starts, style))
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
        let clean = fixingDigits(text)
        return atomPattern.matches(in: clean).compactMap { m in
            let g = m.groups
            let fullMeridiem = g[6].map { $0.lowercased() == "a" ? Meridiem.am : .pm }
            let shortMeridiem = g[7].map { $0.lowercased() == "a" ? Meridiem.am : .pm }
            let meridiem = fullMeridiem ?? shortMeridiem
            let atom: Atom
            if let h = g[1].flatMap({ Int($0) }), let min = g[3].flatMap({ Int($0) }) {
                let dotted = g[2] == "."
                atom = Atom(hour: h, minute: min, meridiem: meridiem, isPadded: g[1]?.hasPrefix("0") == true,
                            isStrong: !dotted || meridiem != nil, kind: dotted ? .dotted : .clock, range: m.range)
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
        let atoms = atoms(in: text)
        var out: [Span] = []
        var i = 0
        while i < atoms.count {
            let a = atoms[i]
            if i + 1 < atoms.count {
                let b = atoms[i + 1]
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
        return out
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
