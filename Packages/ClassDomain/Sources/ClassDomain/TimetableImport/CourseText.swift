import Foundation

/// Finds course codes, kinds of class and rooms in text.
enum CourseText {
    struct Code: Sendable {
        /// "BIO 201", however it was written.
        var name: String
        /// "BIO".
        var prefix: String
        var range: NSRange
        /// "Main 12": could just as well be a room.
        var isWeak: Bool
    }

    // Two words ("COMP SCI 101") only in capitals. The digits may have been misread as letters (2O1).
    private static let pattern = Pattern(
        #"(?<![A-Za-z0-9])((?:[A-Z]{2,5}[ ](?=[A-Z&]{2,5}[ -]?\d))?[A-Z][A-Z0&]{1,4}|[A-Z][a-z]{1,4})(\s?-?\s?)(\d[\dOIl]{1,3})([A-Z]{1,2}(?![A-Za-z]))?(?![\dA-Za-z]|:\d)"#,
        caseInsensitive: false)

    /// Words before a number that don't make a course code.
    private static let notSubjects: Set<String> = [
        "ROOM", "RM", "WEEK", "WK", "SEC", "SECT", "LEC", "LAB", "LABS", "TUT", "SEM", "DIS", "DISC", "REC", "PRAC", "WKSP",
        "FALL", "TERM", "UNIT", "UNITS", "CRN", "BLDG", "HALL", "FLOOR", "FL", "GROUP", "GRP", "CLASS", "PAGE", "OF", "TO",
        "AT", "IN", "ON", "NO", "AND", "THE", "FOR", "FROM", "DAY", "PER", "YEAR", "LEVEL", "PART", "ID", "NR", "ZONE",
        "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUNE", "JUL", "JULY", "AUG", "SEP", "SEPT", "OCT", "NOV", "DEC",
        "MARCH", "APRIL", "MON", "TUE", "TUES", "WED", "THU", "THUR", "THURS", "FRI", "SAT", "SUN", "MO", "TU", "WE", "TH", "FR",
        "SA", "SU", "AM", "PM", "MWF", "TTH", "MW", "TR", "WF", "MF", "HTTP", "CREDITS", "CR", "GPA", "ST", "ND", "RD", "SEAT",
        "SEATS", "SPRING", "BLOCK", "SLOT",
    ]

    static func codes(in text: String) -> [Code] {
        pattern.matches(in: text).compactMap { m in
            guard let rawPrefix = m.groups[1], let rawNumber = m.groups[3] else { return nil }
            let prefix = rawPrefix.replacingOccurrences(of: "0", with: "O")
            guard !prefix.uppercased().split(separator: " ").contains(where: { notSubjects.contains(String($0)) }) else { return nil }
            let number = String(rawNumber.map { c -> Character in c == "O" ? "0" : (c == "I" || c == "l") ? "1" : c })
            // "Fall 2026": a year, not a course.
            if number.count == 4, (2000...2099).contains(Int(number) ?? 0), prefix.contains(where: \.isLowercase) { return nil }
            let letter = m.groups[4] ?? ""
            return Code(name: "\(prefix) \(number)\(letter)", prefix: prefix.uppercased(), range: m.range,
                        isWeak: number.count < 3 && prefix.contains(where: \.isLowercase))
        }
    }

    // MARK: Kind of class

    private static let components: [(Pattern, String)] = [
        (Pattern(#"\blab(?:oratory|s)?\b"#), "lab"),
        (Pattern(#"\bprac(?:tical|t)?s?\b"#), "practical"),
        (Pattern(#"\btut(?:orial)?s?\b"#), "tutorial"),
        (Pattern(#"\bsem(?:inar)?\b"#), "seminar"),
        (Pattern(#"\bdisc?(?:ussion)?\b"#), "discussion"),
        (Pattern(#"\brec(?:itation)?\b"#), "recitation"),
        (Pattern(#"\bw(?:or)?ksh?o?p\b"#), "workshop"),
    ]
    private static let lecture = Pattern(#"\blec(?:ture|t)?s?\b"#)

    /// "lab", "tutorial"… Nil for a lecture or when it doesn't say.
    static func component(in text: String) -> String? { components.first { $0.0.matches(text) }?.1 }
    static func isLecture(_ text: String) -> Bool { lecture.matches(text) }

    static func withoutComponent(_ text: String) -> String {
        components.reduce(text) { t, c in t.blanking(c.0.matches(in: t).map(\.range)) }.tidied
    }

    /// Classes we ask "How often is …?" about.
    static func isLab(_ name: String) -> Bool { ["lab", "practical"].contains(component(in: name) ?? "") }

    private static let otherWeek = Pattern(
        #"\b(?:every\s+(?:other|2|two|second)\s+weeks?|bi-?weekly|fortnightly|alternat(?:e|ing)\s+weeks?|(?:odd|even)\s+w(?:ee)?ks?|w(?:ee)?k\s+[AB](?![a-z])(?!\s+[a-z]))"#)

    static func isEveryOtherWeek(_ text: String) -> Bool { otherWeek.matches(text) }

    // MARK: Rooms and the rest

    private static let roomPattern = Pattern(
        #"\b(?:room|rm|hall|building|bldg|auditorium|theatre|theater|library|campus|floor|centre|center|studio|online|zoom|remote|gym(?:nasium)?)\b"#)

    /// The text, when it reads as a place.
    static func room(in text: String) -> String? {
        let t = text.tidied
        return roomPattern.matches(t) && !roomHeadings.contains(t.lowercased()) ? t : nil
    }

    private static let placeLike = Pattern(#"^[A-Z][A-Za-z.]+(?: [A-Z][A-Za-z.]+)? \d{1,4}[A-Z]?$"#, caseInsensitive: false)

    /// "Main 4", "Hall 12": a place when it's a line of its own under a name.
    static func isPlaceLike(_ text: String) -> Bool { placeLike.matches(text.tidied) }

    /// A column heading, not a place.
    private static let roomHeadings: Set<String> = ["room", "rm", "building", "bldg", "campus", "floor", "hall", "center", "centre"]

    private static let noise = Pattern(
        #"^(?:dr|prof(?:essor)?|mr|mrs|ms|mx|instructors?|teachers?|staff|tba|tbd|crn|units?|credits?|sections?|sec|status|enrolled|waitlisted|time|times|days?|dates?|class(?:es)?|course|room|location|week|today|schedule|timetable|calendar|search|add|edit|menu|print|export|share|month|list|term|fall|winter|spring|summer|semester|all[- ]day|gmt|est|pst|edt|pdt|type|component|title|name|lunch|break|recess|free|legend|notes?|updated|reminder|no classes)\b"#)

    /// Text that can't be a class name: a person, a table heading, a button, a number.
    static func isNoise(_ text: String) -> Bool {
        let t = text.tidied
        if shortSubject.matches(t) { return false }
        return t.filter(\.isLetter).count < 3 || noise.matches(t)
    }

    /// "PE", "IT".
    private static let shortSubject = Pattern("^(?!AM|PM|MO|TU|WE|TH|FR|SA|SU|OK|NO|ID|CR)[A-Z]{2}$", caseInsensitive: false)

    private static let sectionNumber = Pattern(
        #"\b(?:lec(?:ture|t)?s?|lab(?:oratory|s)?|tut(?:orial)?s?|sem(?:inar)?|disc?(?:ussion)?|rec(?:itation)?|prac(?:tical)?s?|sec(?:tion)?|group|grp)\b\.?[ ]?[A-Z]?\d{1,4}\b|\blec(?:ture|t)?s?\b"#)

    /// "40213  001  Lecture": a meeting of the course above, without its name.
    static func isSectionOnly(_ text: String) -> Bool {
        sectionNumber.matches(text) || component(in: text) != nil
            ? withoutComponent(withoutSection(text)).filter(\.isLetter).isEmpty : false
    }

    /// A title without its "LEC 001".
    static func withoutSection(_ text: String) -> String {
        text.blanking(sectionNumber.matches(in: text).map(\.range)).tidied
    }
}
