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
        "SEATS", "SPRING", "BLOCK", "SLOT", "APT", "STE", "SUITE", "FLIGHT", "GATE", "PO", "BOX", "TRAIN", "ROUTE", "RT",
        "EXT", "TEL", "ORDER", "CASE", "PERIOD", "ROW", "LINE",
    ]

    /// Course prefixes that many schools use, to tell "BIO 201" from the room "SCI 101".
    private static let subjects: Set<String> = [
        "ACC", "ACCT", "AFAM", "ANTH", "ARAB", "ARCH", "ART", "ARTH", "ARTS", "ASTR", "BCH", "BIO", "BIOC", "BIOL", "BME", "BUS", "BUSI",
        "CALC", "CEE", "CHE", "CHEM", "CHIN", "CHM", "CIS", "CIV", "CLAS", "CMPT", "COM", "COMM", "COMP", "CPSC", "CS", "CSC", "CSCI",
        "CSE", "DANC", "DRAM", "DS", "ECE", "ECO", "ECON", "EDU", "EDUC", "EE", "EECS", "ENG", "ENGL", "ENGR", "ENV", "ENVS", "FIN",
        "FINA", "FREN", "FRE", "GEO", "GEOG", "GEOL", "GER", "GERM", "GOV", "GOVT", "HIS", "HIST", "HUM", "INFO", "ITAL", "JAPN", "KIN",
        "LAW", "LING", "MAT", "MATH", "MATHS", "MCB", "ME", "MECH", "MGMT", "MGT", "MIS", "MKT", "MKTG", "MTH", "MUS", "MUSI", "NEUR",
        "NURS", "ORGO", "PHIL", "PHY", "PHYS", "POL", "POLI", "POLS", "PSCI", "PSY", "PSYC", "PSYCH", "REL", "RELG", "RUSS", "SOC",
        "SOCI", "SPAN", "SPA", "STA", "STAT", "STATS", "THEA", "WRIT", "WGS", "ZOOL",
    ]

    static func isSubject(_ prefix: String) -> Bool { subjects.contains(prefix) }

    /// What the codes on the picture that's being read are.
    @TaskLocal static var roles = CodeRoles()

    /// Codes that could name a class.
    static func codes(in text: String) -> [Code] {
        let rooms = roles.rooms
        return rooms.isEmpty ? allCodes(in: text) : allCodes(in: text).filter { !rooms.contains($0.prefix) }
    }

    static func allCodes(in text: String) -> [Code] {
        pattern.matches(in: text).compactMap { m in
            guard let rawPrefix = m.groups[1], let rawNumber = m.groups[3] else { return nil }
            var prefix = rawPrefix.replacingOccurrences(of: "0", with: "O"), range = m.range
            // "9:50 AM HIST 140", "MWF BIO 201": the first word isn't part of it.
            if let space = prefix.firstIndex(of: " "), notSubjects.contains(prefix[..<space].uppercased()) {
                let length = prefix.distance(from: prefix.startIndex, to: space) + 1
                prefix = String(prefix[prefix.index(after: space)...])
                range = NSRange(location: range.location + length, length: range.length - length)
            }
            guard !prefix.uppercased().split(separator: " ").contains(where: { notSubjects.contains(String($0)) }) else { return nil }
            let number = String(rawNumber.map { c -> Character in c == "O" ? "0" : (c == "I" || c == "l") ? "1" : c })
            // "Fall 2026": a year, not a course.
            if number.count == 4, (2000...2099).contains(Int(number) ?? 0), prefix.contains(where: \.isLowercase) { return nil }
            let letter = m.groups[4] ?? ""
            return Code(name: "\(prefix) \(number)\(letter)", prefix: prefix.uppercased(), range: range,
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
        #"\b(?:every\s+(?:other|2|two|second|2nd)\b(?!\s+days?)|every\s+(?:14|fourteen)\s+days|bi-?weekly|fortnight(?:ly)?s?|alternat(?:e|ing)|odd|even|w(?:ee)?ks?\s+[AB](?![a-z])(?!\s+[a-z])|[AB][ -]w(?:ee)?ks?)\b"#)
    /// "every week", "twice a week": nothing to ask.
    private static let everyWeek = Pattern(
        #"\b(?:every|each|all)\s+w(?:ee)?ks?\b|\bevery\s+(?:7|seven)\s+days\b|\bevery\s+(?:week|school )?day\b|\b(?:once|twice|times?|days?|hours?|\d\s?x)\s+(?:a|per)\s+w(?:ee)?k\b|\bw(?:ee)?k at a glance\b"#)
    private static let date = #"(?:(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d{1,2}|\d{1,2} (?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*|\d{1,2}/\d{1,2}(?:/\d{2,4})?)"#
    private static let rotationDay = #"\bdays?\s?(?:(?-i:[A-H])|[1-9])(?:\s?[,/&-]\s?(?:(?-i:[A-H])|[1-9]))*(?![A-Za-z0-9:.])|(?<![A-Za-z0-9])(?-i:[A-H](?:\s?/\s?[A-H])*)[ -]days?\b(?!\s+(?:in|of)\b)|(?<![A-Za-z0-9])(?-i:A\s?/\s?B)(?![A-Za-z0-9])"#
    private static let rotation = Pattern(rotationDay)
    /// "Day A": in a school week that shifts.
    static func isRotation(_ text: String) -> Bool { rotation.matches(text) }

    /// Some weeks, a rotation ("Day A", "A/B days"), or one time ("Jan 25 only").
    private static let someWeek = Pattern(
        #"\b\#(date)\s+only\b|\bonly\s+(?:on\s+)?\#(date)\b|\b(?:one|1)[ -](?:time|off)(?:\s+only)?\b|\b(?:only\s+once|once\s+only)\b"#
        + #"|\b(?:once|twice|times?|\d\s?x)\s+(?:a|per|each)\s+(?:month|term|semester|year)\b|\b(?:every|each)\s+month\b"#
        + #"|\bevery\s+(?:\d{1,2}|three|four|five|six|third|fourth|fifth|sixth)(?:rd|th)?\s+(?:w(?:ee)?ks?|days?)\b|\brotat(?:e|es|ing|ions?)\b"#
        + #"|\#(rotationDay)"#
        + #"|\bw(?:ee)?ks?\b|\bw(?:ee)?ks?\s?\d|\bW\d{1,2}(?:\s?[-–,/&]\s?W?\d{1,2})+\b|\bmonthly\b|\bevery\s+(?:3|4|three|four|third|3rd|fourth|4th)\b|\b(?:1st|2nd|3rd|4th|first|second|third|fourth|last)\s+(?:(?:and|&)\s+\w+\s+)?(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*\b"#)

    static func isEveryOtherWeek(_ text: String) -> Bool { otherWeek.matches(text.blanking(everyWeek.matches(in: text).map(\.range))) }

    /// The question to ask when a class's text says something about weeks. Nil = nothing, so every week.
    static func weekNote(_ text: String) -> ImportNote? {
        if isEveryOtherWeek(text) { return .everyOtherWeek }
        return someWeek.matches(text.blanking(everyWeek.matches(in: text).map(\.range))) ? .someWeeks : nil
    }

    /// The text without what `weekNote` found: "Day A" on its own is nothing.
    static func withoutWeeks(_ text: String) -> String {
        [otherWeek, someWeek].reduce(text) { t, pattern in t.blanking(pattern.matches(in: t).map(\.range)) }.tidied
    }

    // MARK: Not a class

    private static let cancelled = Pattern(
        #"\bcancel(?:l?ed|lation)\b|\bno (?:class|lecture|lesson)(?:es|s)?\b(?! ?room)|\bpostponed\b|\bcalled off\b|\bnot meeting\b|\b(?:dropped|withdrawn)\b"#)

    static func isCancelled(_ text: String) -> Bool { cancelled.matches(text) }
    static func blankingCancelled(_ text: String) -> String { text.blanking(cancelled.matches(in: text).map(\.range)) }
    static func withoutCancelled(_ text: String) -> String { blankingCancelled(text).tidied }

    private static let status = Pattern(#"\b(?:enrolled|enroll|wait ?list(?:ed)?|open|closed|show|filter|registered)\b"#)

    /// "Enrolled  Dropped  Waitlisted": the choices of a filter, not what a class is.
    static func isStatusList(_ text: String) -> Bool { status.matches(text) }

    /// Things around a course that nobody has to attend every week, or at all.
    private static let activity = Pattern(
        #"\b(?:final exam(?:ination)?s?|mid-?terms?(?: exams?)?|exam(?:ination)?s?|finals?(?!\s+(?:project|year|cut))|quiz(?:zes)?|(?:office|student|drop-?in|consultation) hours?|help (?:session|room|desk)s?|review sessions?|revision sessions?|study (?:group|session|hall)s?|(?:is |are )?due|deadlines?|homework|problem sets?|psets?)\b"#)
    /// The same, unless it's the title of a course ("Project Management").
    private static let maybeActivity = Pattern(
        #"\b(?:tests?|review|revision|assignments?|essay|paper|project|presentations?|reading|readings|study|studying|tutoring|tutor|help|meeting|meetup|party|social|club|info(?:rmation)? session|orientation|registration|enrol?lment|make-?up|extra|optional|resit|retake|interview|appointment|consultation|advising|email|call|submit|hand in|buy|print|with)\b"#)

    /// "midterm", "office hours". Nil for a class.
    static func activity(in text: String) -> String? {
        activity.matches(in: text).first.map { text.slice($0.range).tidied.lowercased() }
    }

    private static let study = Pattern(
        #"(?<!independent |directed |guided |field |case )\bstud(?:y|ying)\b(?!\s+(?:of|in|skills?|abroad|design|methods?)\b)|\btutoring\b"#)
    /// In a picture, "Tutor: Smith" and "w/ Smith" are the teacher. In a calendar, "tutor w/ Jo" is an appointment.
    private static let withAFriend = Pattern(#"\btutors?\b|\bw/(?!\s*(?:dr\b|prof|lab|lec|dis|rec|sem|tut))\s*[a-z]"#)

    /// "BIO 201 study": about a course, but on your own. Only for text with a course code.
    static func studying(in text: String) -> String? { study.matches(in: text).first.map { text.slice($0.range).lowercased() } }
    /// The same for the title of an event: also "BIO 201 tutor w/ Jo".
    static func isStudying(event title: String) -> Bool { study.matches(title) || withAFriend.matches(title) }

    private static let appointment = Pattern(
        #"^\W*(?:weekly |monthly |my |follow-?up |support )?(?:appointments?|appt|meetings?|groups?|visits?|check-?ups?|clinic|tests?|testing|sessions?|therapy|counsell?ing|consultations?|consult|interviews?|advising|coaching)\b(?=\s*(?:$|[^\sA-Za-z0-9]|with\b|w\b))"#)

    /// `rest`: what the title of an event says after its code. "MED 310 appointment", "AA 101 meeting", "STEP 12
    /// group": an appointment, whose "code" can be a room or a name. Not "PSY 320 Group Dynamics".
    static func isAppointment(rest: String) -> Bool { appointment.matches(rest) }

    private static let doubtful = Pattern(
        #"\b(?:tests?|resit|retake|meeting|appointment|interview|consultation|advising|tutoring|party|club|social|rehearsal|practice|training|shift|work)\b"#)

    /// "Maths test", "Chess club": maybe not something to go to every week.
    static func isDoubtful(_ text: String) -> Bool { doubtful.matches(text) }
    static func mayBeActivity(_ text: String) -> Bool { activity.matches(text) || maybeActivity.matches(text) }

    private static let dateRange = Pattern(
        #"\b\d{1,2}[/.-]\d{1,2}(?:[/.-]\d{2,4})?\s*(?:[-–—]|to)\s*\d{1,2}[/.-]\d{1,2}(?:[/.-]\d{2,4})?\b|\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d{1,2}(?:,? \d{4})?\s*(?:[-–—]|to)\s*(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d{1,2}\b"#)

    private static let singleDate = Pattern(
        #"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d{1,2}\b|\b\d{1,2} (?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b|\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#)

    /// "Mon 12/14": this happens once.
    static func isOnADate(_ text: String) -> Bool { singleDate.matches(text) && !dateRange.matches(text) }

    private static let oneDate = Pattern(
        #"\b(?:until|till|through|thru|ends?|from|starts?|starting|begins?|beginning)\s+(?:on\s+)?(?:\d{1,2}\s+)?(?:(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b|\d{1,2}[/.-]\d{1,2}\b)|\b(?:first|second|1st|2nd) half\b"#)

    /// "01/04/2027 - 02/12/2027", "until Feb 12": a class with dates of its own.
    static func hasDates(_ text: String) -> Bool { dateRange.matches(text) || oneDate.matches(text) }

    // MARK: Rooms and the rest

    private static let roomPattern = Pattern(
        #"\b(?:room|rm|hall|building|bldg|auditorium|theatre|theater|library|campus|floor|centre|center|studio|online|zoom|remote|gym(?:nasium)?)\b"#)

    /// The text, when it reads as a place.
    static func room(in text: String) -> String? {
        let t = text.tidied
        if !roles.rooms.isEmpty, allCodes(in: t).contains(where: { roles.rooms.contains($0.prefix) }) { return t }
        return roomPattern.matches(t) && !roomHeadings.contains(t.lowercased()) ? t : nil
    }

    private static let roomNumber = Pattern(#"\b(?:room|rm)\b\.?\s?[A-Z]?\d[A-Z0-9.-]*"#)

    /// "Room 12", inside a longer text.
    static func numberedRoom(in text: String) -> NSRange? { roomNumber.matches(in: text).first?.range }

    private static let placeLike = Pattern(#"^[A-Z][A-Za-z.]+(?: [A-Z][A-Za-z.]+)? \d{1,4}[A-Z]?$"#, caseInsensitive: false)

    /// "Main 4", "Hall 12": a place when it's a line of its own under a name.
    static func isPlaceLike(_ text: String) -> Bool { placeLike.matches(text.tidied) && !codeLikeDate.matches(text.tidied) }
    /// "Jan 12".
    private static let codeLikeDate = Pattern(#"^(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d"#)

    /// A column heading, not a place.
    private static let roomHeadings: Set<String> = ["room", "rm", "building", "bldg", "campus", "floor", "hall", "center", "centre"]

    private static let noise = Pattern(
        #"^(?:dr|prof(?:essor)?|mr|mrs|ms|mx|instructors?|teachers?|staff|tba|tbd|crn|units?|credits?|sections?|sec|status|enrolled|waitlisted|time|times|days?|dates?|class(?:es)?|course|room|location|week|today|schedule|timetable|calendar|search|add|edit|menu|print|export|share|month|list|term|fall|winter|spring|summer|semester|all[- ]day|gmt|est|pst|edt|pdt|type|component|title|name|lunch|break|recess|free|legend|notes?|updated|reminder|no classes)\b"#)

    /// Text that can't be a class name: a person, a table heading, a button, a number.
    static func isNoise(_ text: String) -> Bool {
        let t = text.tidied
        if shortSubject.matches(t) { return false }
        if person.matches(t) { return true }
        return t.filter(\.isLetter).count < 3 || noise.matches(t)
    }

    /// "J. Smith", "Smith, J."
    private static let person = Pattern(#"^(?:[A-Z]\. ?)+[A-Z][A-Za-z'’-]+$|^[A-Z][A-Za-z'’-]+, ?(?:[A-Z]\.? ?)+$"#, caseInsensitive: false)

    /// "PE", "IT".
    private static let shortSubject = Pattern("^(?!AM|PM|MO|TU|WE|TH|FR|SA|SU|OK|NO|ID|CR)[A-Z]{2}$", caseInsensitive: false)

    private static let sectionNumber = Pattern(
        #"\b(?:lec(?:ture|t)?s?|lab(?:oratory|s)?|tut(?:orial)?s?|sem(?:inar)?|disc?(?:ussion)?|rec(?:itation)?|prac(?:tical)?s?|sec(?:tion)?|group|grp)\b\.?[ ]?[A-Z]?\d{1,4}\b|\blec(?:ture|t)?s?\b"#)

    /// "40213  001  Lecture": a meeting of the course above, without its name.
    static func isSectionOnly(_ text: String) -> Bool {
        sectionNumber.matches(text) || component(in: text) != nil
            ? withoutComponent(withoutSection(text)).filter(\.isLetter).isEmpty : false
    }

    private static let sectionLetter = Pattern(
        #"\b(?:sect?(?:ion)?|group|grp|blo?ck|blk|period)\b\.?\s*[:#–-]?\s*[A-Z0-9]{1,3}(?![A-Za-z0-9])|(?<![A-Za-z0-9])[A-H] (?:block|period)\b"#)
    private static let teacher = Pattern(
        #"\b(?:Dr|Prof|Professor|Mr|Mrs|Ms|Mx|Mme|Miss)\.? [A-Z][A-Za-z'’-]+(?: [A-Z][A-Za-z'’-]+)?|(?<![A-Za-z0-9])[A-Z]\. [A-Z][a-z][A-Za-z'’-]+"#, caseInsensitive: false)

    /// A title without its "LEC 001", "Block F" and "Dr. Vega". On its own that's nothing.
    static func withoutSection(_ text: String) -> String {
        [sectionNumber, sectionLetter, teacher].reduce(text) { t, pattern in t.blanking(pattern.matches(in: t).map(\.range)) }.tidied
    }
}
