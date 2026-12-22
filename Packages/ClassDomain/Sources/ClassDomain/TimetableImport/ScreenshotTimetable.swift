import Foundation

/// Reads a timetable from the text recognised in a screenshot. Pure: the app does the recognising (on
/// the phone, with Vision) and passes the lines with their positions.
///
/// It tries, in order:
/// 1. a week grid: days across the top, with times on the classes or down the side; or one day of it;
/// 2. a turned grid: days down the side, times across the top;
/// 3. classes side by side whose day headings weren't recognised;
/// 4. a list: registration tables, cards, one line per class, or an agenda with day headings.
///
/// Anything it isn't sure of is left empty or flagged (`ImportGap`, `ImportNote`), and what isn't a class
/// (cancelled, an exam) is left out with the reason (`TimetableImportResult.leftOut`).
public enum ScreenshotTimetable {
    public static func read(_ lines: [RecognizedLine]) -> TimetableImportResult {
        let pieces = WeekGrid.withoutDayStrips(withoutStatusBarClock(lines.compactMap(TextPiece.init)))
        guard !pieces.isEmpty else { return TimetableImportResult() }
        let style = ClockStyle.of(pieces.map(\.text))
        let isGrid = WeekGrid(pieces, style: style) != nil || TurnedGrid(pieces, style: style) != nil
        let roles = CodeRoles(pieces, isGrid: isGrid)
        return CourseText.$roles.withValue(roles) { read(roles.cuttingOutRooms(pieces), style: style) }
    }

    private static func read(_ pieces: [TextPiece], style: ClockStyle) -> TimetableImportResult {
        if let grid = WeekGrid(pieces, style: style)?.read(), grid.classes.contains(where: { !$0.name.isEmpty || !$0.nameChoices.isEmpty }) { return grid }
        if let day = WeekGrid(dayView: pieces, style: style)?.read(), !day.classes.isEmpty { return day }
        if let turned = TurnedGrid(pieces, style: style)?.read(), !turned.classes.isEmpty { return turned }
        if let columns = ColumnsWithoutDays(pieces, style: style)?.read(), !columns.classes.isEmpty { return columns }
        return ClassList(pieces, style: style).read()
    }

    /// The classes found, merged and in order, with what isn't a class apart.
    static func result(_ raw: [ImportedClass], unplaced: [String] = []) -> TimetableImportResult {
        let classes = TimetableImport.merged(raw.filter { !$0.isLeftOut })
        let leftOut = TimetableImport.merged(raw.filter(\.isLeftOut))
        var known: Set<String> = []
        for c in classes + leftOut {
            for name in [c.name, c.room ?? ""] + c.nameChoices {
                known.insert(TimetableImport.nameKey(name))
                for code in CourseText.codes(in: name) { known.insert(TimetableImport.nameKey(code.name)) }
            }
        }
        var left: [String] = []
        for name in unplaced where !known.contains(TimetableImport.nameKey(name)) && !left.contains(name) { left.append(name) }
        return TimetableImportResult(classes: classes, unplaced: left, leftOut: leftOut)
    }

    /// The phone's own clock at the top of a screenshot isn't part of the timetable.
    private static func withoutStatusBarClock(_ pieces: [TextPiece]) -> [TextPiece] {
        guard let top = pieces.min(by: { $0.box.minY < $1.box.minY }) else { return pieces }
        let bareClock = Pattern(#"^\d{1,2}:\d{2}$"#)
        let others = pieces.filter { !($0.box == top.box && $0.text == top.text) }
        let alone = !others.contains { $0.box.overlapY(top.box) > 0.5 && !ClockText.spans(in: $0.text, joinNeighbours: false).isEmpty }
        return bareClock.matches(top.text) && alone && others.contains(where: { $0.text.contains(":") }) ? others : pieces
    }
}

// MARK: - One block of text about one or more classes

/// A class as read from one place in the picture.
struct ReadClass {
    var name = ""
    var room: String?
    var start: Int?
    var end: Int?
    /// Where it sits, to place it next to the hours.
    var box: TextBox
    /// The question about weeks its text raises (`CourseText.weekNote`).
    var weeks: ImportNote?
    var notes: [ImportNote] = []
    var hasCode = false
    /// Two codes that could both be the class: the user picks.
    var choices: [String] = []

    /// How often: labs and "Week A" are asked about, the rest is weekly.
    func imported(days: Set<Int>) -> ImportedClass {
        var c = ImportedClass(name: name, weekdays: days, startMinute: start, endMinute: end, room: room,
                              recurrence: weeks != nil || CourseText.isLab(name) ? nil : .weekly, notes: notes)
        c.nameChoices = choices
        if let weeks { c.add(weeks) }
        return c
    }

    var isLeftOut: Bool { notes.contains(.cancelled) || notes.contains(.notAClass) }
}

/// Which codes are courses and which are rooms ("BIO 201" in "SCI 101"): the same shape. A course is also
/// seen on its own, or has a prefix every school uses; a room has different subjects in it. Without such a
/// sign the two compete, and the user is asked.
struct CodeJudge {
    enum Pick {
        case none
        /// `sure`: the room is clearly a room.
        case one(CourseText.Code, room: CourseText.Code?, sure: Bool)
        /// Two classes in one slot.
        case several([CourseText.Code])
        case ask([CourseText.Code])
    }

    private var alone: Set<String> = []
    private var first: Set<String> = []
    private var partners: [String: Set<String>] = [:]
    private var together: [String: Int] = [:]

    /// - Parameter groups: the codes that stand together, once per class.
    init(_ groups: [[CourseText.Code]]) {
        for group in groups {
            guard let top = group.first else { continue }
            first.insert(top.prefix)
            let prefixes = Set(group.map(\.prefix))
            if Set(group.map(\.name)).count == 1 { alone.insert(top.prefix) }
            for p in prefixes where prefixes.count > 1 {
                partners[p, default: []].formUnion(prefixes.subtracting([p]))
                together[p, default: 0] += 1
            }
        }
    }

    init(blocks: [[TextPiece]]) {
        self.init(blocks.map { block in block.flatMap { CourseText.codes(in: $0.text) } })
    }

    func isRoom(_ prefix: String) -> Bool {
        guard !alone.contains(prefix), let others = partners[prefix], !others.isEmpty else { return false }
        let hasManySubjects = others.count > 1 && others.allSatisfy { (partners[$0]?.count ?? 0) < 2 }
        if CourseText.isSubject(prefix) { return hasManySubjects && !first.contains(prefix) }
        return hasManySubjects || others.allSatisfy { alone.contains($0) || CourseText.isSubject($0) }
    }

    func isKnownCourse(_ prefix: String) -> Bool { alone.contains(prefix) }
    /// A room more than once: no need to ask.
    func isKnownRoom(_ prefix: String) -> Bool { isRoom(prefix) && together[prefix, default: 0] > 1 }

    /// Where a class starts in a block with several.
    func isCourse(_ prefix: String) -> Bool {
        alone.contains(prefix) || (!isRoom(prefix) && (first.contains(prefix) || CourseText.isSubject(prefix)))
    }

    func pick(_ all: [CourseText.Code]) -> Pick {
        var codes: [CourseText.Code] = []
        for c in all where !codes.contains(where: { $0.name == c.name }) { codes.append(c) }
        guard let top = codes.first else { return .none }
        guard codes.count > 1 else { return .one(top, room: nil, sure: true) }
        // Next to a course we know, a subject that comes first is a course too: rooms come after.
        let known = codes.enumerated().filter { i, c in
            alone.contains(c.prefix) || (CourseText.isSubject(c.prefix) && codes[(i + 1)...].contains { alone.contains($0.prefix) })
        }.map(\.element)
        if known.count > 1 { return .several(known) }
        let courses = known.isEmpty ? codes.filter { !isRoom($0.prefix) } : known
        guard courses.count == 1, let course = courses.first else { return .ask(courses.isEmpty ? codes : courses) }
        let room = codes.first { $0.name != course.name }
        return .one(course, room: room, sure: room.map { isKnownRoom($0.prefix) } ?? true)
    }
}

enum BlockReader {
    /// The classes in one block of lines (usually one).
    static func read(_ block: [TextPiece], style: ClockStyle, judge: CodeJudge, columnWidth: Double) -> [ReadClass] {
        let texts = block.map(\.text)
        let joined = texts.joined(separator: "\n")
        // Where each line starts in `joined`.
        var starts: [Int] = [], at = 0
        for t in texts { starts.append(at); at += (t as NSString).length + 1 }
        func lineIndex(_ location: Int) -> Int { (starts.lastIndex { $0 <= location }) ?? 0 }

        let spans = ClockText.spans(in: joined, joinNeighbours: true)
        // The text without its times, back in lines.
        let bare = joined.blanking((spans.flatMap { s in
            [s.start.range] + (s.end.map { [$0.range, NSRange(location: s.start.range.upperBound,
                                                              length: $0.range.location - s.start.range.upperBound)] } ?? [])
        } + ClockText.lengths(in: joined).map(\.range)).filter { !joined.slice($0).contains("\n") })
        let bareLines = zip(starts, texts).map { start, t in bare.slice(NSRange(location: start, length: (t as NSString).length)) }
        let codes = bareLines.enumerated().flatMap { i, t in CourseText.codes(in: t).map { (line: i, code: $0) } }

        if spans.count >= 2 {
            return severalTimes(spans, block, bareLines, codes, lineOf: { lineIndex($0) }, style, judge, columnWidth)
        }

        // One time (or none) and several courses: they share the slot.
        let time = spans.first.map { $0.resolved(style: style) }
        if case .several(let shared) = judge.pick(codes.map(\.code)) {
            let courses = shared.compactMap { code in codes.first { $0.code.name == code.name } }
            return courses.enumerated().map { i, course in
                let next = i + 1 < courses.count ? courses[i + 1].line : bareLines.count
                let range = course.line..<max(course.line + 1, next)
                var c = describe(Array(block[range]), Array(bareLines[range]), judge, columnWidth, only: course.code)
                apply(time, spans.first, to: &c)
                return c
            }
        }
        var c = describe(block, bareLines, judge, columnWidth)
        apply(time, spans.first, to: &c)
        return [c]
    }

    /// Classes stacked without a gap: one per time.
    private static func severalTimes(_ spans: [ClockText.Span], _ block: [TextPiece], _ bareLines: [String],
                                     _ codes: [(line: Int, code: CourseText.Code)], lineOf: (Int) -> Int,
                                     _ style: ClockStyle, _ judge: CodeJudge, _ columnWidth: Double) -> [ReadClass] {
        let timeLines = spans.map { lineOf($0.range.location) }
        let nameLinesFirst = timeLines[0]   // lines above the first time: 0 = the time comes first
        var firstLines: [Int] = [0]
        var unsure = false
        for k in 1..<spans.count {
            let earliest = timeLines[k - 1] + 1
            if nameLinesFirst == 0 || timeLines[k] <= earliest {
                firstLines.append(timeLines[k])
            } else if let course = codes.first(where: { (earliest...timeLines[k]).contains($0.line)
                                                        && judge.isCourse($0.code.prefix) }) {
                firstLines.append(course.line)
            } else {
                firstLines.append(max(earliest, timeLines[k] - nameLinesFirst))
                unsure = true
            }
        }
        var out: [ReadClass] = []
        for (k, span) in spans.enumerated() {
            let from = firstLines[k]
            let to = k + 1 < spans.count ? max(firstLines[k + 1], from) : block.count
            // Two times on one line: the same class twice.
            guard to > from else {
                if var same = out.last {
                    apply(span.resolved(style: style), span, to: &same)
                    out.append(same)
                }
                continue
            }
            var c = describe(Array(block[from..<to]), Array(bareLines[from..<to]), judge, columnWidth)
            if c.name.isEmpty, c.choices.isEmpty, let last = out.last { c.name = last.name }
            apply(span.resolved(style: style), span, to: &c)
            if unsure && !c.hasCode { c.notes.append(.checkName) }
            out.append(c)
        }
        return out
    }

    static func apply(_ time: (start: Int?, end: Int?, guessed: Bool)?, _ span: ClockText.Span?, to c: inout ReadClass) {
        guard let time else { return }
        c.start = time.start
        c.end = time.end
        c.notes.removeAll { $0 == .amOrPm }
        if time.guessed { c.notes.append(.amOrPm) }
        // An end was written but makes no sense.
        if span?.end != nil && time.end == nil && !c.notes.contains(.hardToRead) { c.notes.append(.hardToRead) }
    }

    /// Name, room and kind of class from lines without times.
    static func describe(_ block: [TextPiece], _ original: [String], _ judge: CodeJudge, _ columnWidth: Double,
                         only: CourseText.Code? = nil) -> ReadClass {
        var c = ReadClass(box: block.bounds)
        if CourseText.isCancelled(original.joined(separator: "\n")) { c.notes.append(.cancelled) }
        let lines = original.map { CourseText.isCancelled($0) ? CourseText.withoutCancelled($0) : $0 }
        let all = lines.joined(separator: "\n")
        c.weeks = CourseText.weekNote(all)
        if CourseText.hasDates(all) { c.notes.append(.ownDates) }
        // A date under the name ("Jan 25"): on that day only? The one above it is that of the day.
        if c.weeks == nil, let name = lines.firstIndex(where: { !CourseText.isNoise($0) && !DayText.isDate($0) }),
           lines[(name + 1)...].contains(where: { CourseText.isOnADate($0) && !CourseText.hasDates($0) && CourseText.activity(in: $0) == nil && CourseText.room(in: $0) == nil }) {
            c.weeks = .someWeeks
        }
        if block.contains(where: { $0.confidence < 0.4 }) { c.notes.append(.hardToRead) }

        // "World History" above "Main 12": the second is where, not what.
        let firstWords = lines.firstIndex { !CourseText.isNoise($0) } ?? 0
        let hasCode = lines.contains { !CourseText.codes(in: $0).isEmpty }
        let activity = lines.enumerated().compactMap { i, line in activityWords(line, isTitle: i == firstWords, isOfACourse: hasCode) }.first
        if activity != nil { c.notes.append(.notAClass) }
        let codes = lines.enumerated().flatMap { i, line in CourseText.codes(in: line).filter { !$0.isWeak || i <= firstWords } }
        // "Main 12" above "History": where, or which class?
        if only == nil, codes.count == 1, let weak = codes.first, weak.isWeak, !CourseText.isSubject(weak.prefix), lines[firstWords].tidied == weak.name,
           let other = lines[(firstWords + 1)...].first(where: { !CourseText.isNoise($0) && CourseText.room(in: $0) == nil && CourseText.component(in: $0) == nil }) {
            c.hasCode = true
            c.choices = [other.tidied, weak.name]
            return c
        }
        let place = lines.compactMap { line in CourseText.room(in: line.blanking(CourseText.codes(in: line).map(\.range))) }.first

        func finish(_ code: CourseText.Code, room: String?) {
            c.hasCode = true
            c.name = code.name
            if let component = CourseText.component(in: all) { c.name += " " + component }
            if let activity { c.name += " " + activity }
            c.room = room ?? place
        }
        if let only {
            finish(only, room: nil)
            return c
        }
        switch judge.pick(codes) {
        case .one(let code, let room, let sure):
            finish(code, room: room?.name)
            if CourseText.roles.doubtful.contains(code.prefix) { c.notes.append(.checkName) }
            if let room, !sure { c.notes.append(.tookAsRoom(room.name)) }
        case .several(let codes), .ask(let codes):
            c.hasCode = true
            c.choices = codes.map(\.name)
            c.room = place
        case .none:
            title(block, lines, columnWidth, into: &c)
            if let room = CourseText.roles.doubt(c.room) { c.notes.append(.tookAsRoom(room)) }
        }
        if activity == nil, lines.contains(where: CourseText.isDoubtful) { c.notes.append(.maybeNotAClass) }
        return c
    }

    /// "midterm", when that's what this line is about, not "Final exam: 12/14" under a class.
    private static func activityWords(_ line: String, isTitle: Bool, isOfACourse: Bool) -> String? {
        if isOfACourse, CourseText.activity(in: line) == nil, let found = CourseText.studying(in: line) {
            return !CourseText.codes(in: line).isEmpty || line.tidied.lowercased().hasPrefix(found) ? found : nil
        }
        guard let found = CourseText.activity(in: line) else { return nil }
        let isAll = line.tidied.lowercased() == found
        return isAll || isTitle || !CourseText.codes(in: line).isEmpty ? found : nil
    }

    /// The name of a class without a code: the first line that isn't a room, a person or a heading, with
    /// the lines it was wrapped over.
    private static func title(_ block: [TextPiece], _ lines: [String], _ columnWidth: Double, into c: inout ReadClass) {
        let texts = lines.map { line -> String in
            let found = DayText.days(in: line, allowCodes: true)
            return CourseText.withoutSection(line.blanking(found.ranges))
        }
        func usable(_ i: Int) -> Bool {
            texts.indices.contains(i) && !CourseText.isNoise(texts[i]) && CourseText.weekNote(lines[i]) == nil
        }
        c.room = texts.compactMap(CourseText.room).first
        guard var i = texts.indices.first(where: { usable($0) && CourseText.room(in: texts[$0]) == nil }) else {
            // Only a room: maybe that is the name ("Studio").
            if let room = c.room {
                c.name = room
                c.room = nil
                c.notes.append(.checkName)
            }
            return
        }
        c.name = texts[i]
        while usable(i + 1), CourseText.room(in: texts[i + 1]) == nil {
            if CourseText.isPlaceLike(texts[i + 1]) {
                c.room = c.room ?? texts[i + 1]
                break
            }
            guard wraps(c.name, block[i], block[i + 1], columnWidth) else {
                c.notes.append(.checkName)
                break
            }
            c.name += " " + texts[i + 1]
            i += 1
        }
        if c.name.hasSuffix("…") || lines[i].contains("...") || lines[i].contains("…") {
            c.notes.append(.checkName)
        }
        if let component = CourseText.component(in: lines.joined(separator: "\n")),
           CourseText.component(in: c.name) == nil {
            c.name += " " + component
        }
    }

    private static let unfinished = Pattern(#"(?:\b(?:of|and|to|the|in|for|with|&)|[-–&/,])\s*$"#)

    /// Was the next line pushed down because it didn't fit?
    private static func wraps(_ text: String, _ line: TextPiece, _ next: TextPiece, _ columnWidth: Double) -> Bool {
        if unfinished.matches(text) || next.text.first?.isLowercase == true { return true }
        return line.box.width + line.box.height * 0.3 + (next.words.first?.box.width ?? 0) > columnWidth * 0.85
    }
}

// MARK: - The hours beside (or above) a grid

/// The time labels of a grid, in order.
struct HourAxis {
    struct Label {
        var start: Int
        var end: Int?
        /// Middle of the label along the axis.
        var position: Double
        var leading: Double
        /// AM or PM wasn't given, and the hours around it allow both.
        var guessed: Bool
    }

    var labels: [Label]
    /// Usual distance between two labels.
    var pitch: Double

    /// Nil with fewer than two hours. `vertical`: down the side, else across the top.
    init?(_ pieces: [TextPiece], style: ClockStyle, vertical: Bool) {
        struct Raw { var span: ClockText.Span; var position: Double; var leading: Double }
        var raws: [Raw] = []
        for p in pieces {
            let position = vertical ? p.box.midY : p.box.midX
            let leading = vertical ? p.box.minY : p.box.minX
            if let span = ClockText.spans(in: p.text, joinNeighbours: false).first {
                raws.append(Raw(span: span, position: position, leading: leading))
            } else if let hour = Int(p.text), (0...23).contains(hour) {
                let atom = ClockText.Atom(hour: hour, minute: 0, meridiem: nil, isPadded: p.text.hasPrefix("0"), isStrong: false,
                                          kind: .hourOnly, range: NSRange(location: 0, length: 0))
                raws.append(Raw(span: ClockText.Span(start: atom, end: nil, range: atom.range), position: position, leading: leading))
            }
        }
        raws.sort { $0.position < $1.position }
        guard raws.count >= 2 else { return nil }

        // Hours only go up: that often settles AM or PM. As early as possible first…
        func candidates(_ a: ClockText.Atom) -> [Int] {
            let all = a.candidates(literal: a.isPadded || (style == .twentyFourHour && a.hour >= 7))
            let awake = all.filter { $0 >= 6 * 60 }
            return awake.isEmpty ? all : awake
        }
        var kept: [Raw] = [], early: [Int] = []
        for r in raws {
            guard let start = candidates(r.span.start).filter({ $0 > early.last ?? -1 }).min() else { continue }
            kept.append(r)
            early.append(start)
        }
        guard kept.count >= 2 else { return nil }
        // …then as late as possible. Where the two differ, the picture doesn't say.
        var late = early
        for i in kept.indices.reversed() {
            let limit = i + 1 < late.count ? late[i + 1] : 22 * 60 + 1
            late[i] = candidates(kept[i].span.start).filter { $0 < limit }.max() ?? early[i]
        }
        let unclear = kept.indices.filter { early[$0] != late[$0] }
        // Hours in the middle of the day count as that, unless somebody wrote AM or PM elsewhere.
        let guessed = !unclear.isEmpty && (style == .twelveHour || unclear.contains { (5...7).contains(kept[$0].span.start.hour) })
        func daytime(_ starts: [Int]) -> Int { unclear.filter { (7 * 60..<19 * 60).contains(starts[$0]) }.count }
        let isLate: Bool
        if let first = unclear.first {
            isLate = daytime(late) != daytime(early) ? daytime(late) > daytime(early) : early[first] < 7 * 60
        } else {
            isLate = false
        }
        let starts = isLate ? late : early

        var out = kept.indices.map { i -> Label in
            let end = kept[i].span.end.flatMap { e in
                e.candidates(literal: e.isPadded).filter { ClockText.plausibleMinutes.contains($0 - starts[i]) }.min()
            }
            return Label(start: starts[i], end: end, position: kept[i].position, leading: kept[i].leading,
                         guessed: guessed && early[i] != late[i])
        }

        // "9:00" above "9:50", then "10:00" above "10:50": pairs, not eight rows.
        if out.count >= 4, out.count % 2 == 0, out.allSatisfy({ $0.end == nil }) {
            let inside = stride(from: 0, to: out.count, by: 2).map { out[$0 + 1].position - out[$0].position }
            let between = stride(from: 1, to: out.count - 1, by: 2).map { out[$0 + 1].position - out[$0].position }
            if let widest = inside.max(), let narrowest = between.min(), widest < narrowest * 0.6 {
                out = stride(from: 0, to: out.count, by: 2).map {
                    Label(start: out[$0].start, end: out[$0 + 1].start, position: (out[$0].position + out[$0 + 1].position) / 2,
                          leading: out[$0].leading, guessed: out[$0].guessed)
                }
            }
        }
        labels = out
        let steps = zip(out, out.dropFirst()).map { $1.position - $0.position }.sorted()
        pitch = steps.isEmpty ? 1 : max(steps[steps.count / 2], 1)
    }

    var hasEnds: Bool { labels.filter { $0.end != nil }.count * 2 > labels.count }

    /// The time for a block from `from` to `to` along the axis. Always an estimate: a cell can be higher than
    /// its text, over several rows, and we don't see its borders.
    func time(from: Double, to: Double, lineHeight: Double) -> (start: Int, end: Int?, guessed: Bool)? {
        let middle = (from + to) / 2
        if hasEnds {
            guard let nearest = labels.min(by: { abs($0.position - middle) < abs($1.position - middle) }) else { return nil }
            return abs(nearest.position - middle) / pitch > 1 ? nil : (nearest.start, nearest.end, nearest.guessed)
        }
        // A one-row cell of a table: its middle is next to the label.
        if to - from <= pitch * 0.9, let label = labels.first(where: { abs($0.position - middle) < pitch * 0.15 }) {
            return (label.start, nil, label.guessed)
        }
        // In a tight table a line of text is nearly as high as its row, and starts well above the label's middle.
        let slack = max(pitch * 0.25, min(pitch * 0.4, lineHeight * 0.9))
        // A calendar: the text starts just under the line of its hour, or halfway for half past.
        guard let label = labels.last(where: { $0.position <= from + slack }) else { return nil }
        let hours = max(0, (from - label.position) / hour)
        guard hours < 6, from < labels[labels.count - 1].position + 1.5 * hour else { return nil }
        return (label.start + Int((hours + 0.08) * 2) * 30, nil, label.guessed)
    }

    /// Length of an hour along the axis.
    private var hour: Double {
        let perMinute = zip(labels, labels.dropFirst()).map { ($1.position - $0.position) / Double($1.start - $0.start) }.sorted()
        return perMinute.isEmpty ? pitch : perMinute[perMinute.count / 2] * 60
    }
}

// MARK: - The days along a grid

/// The day headings of a grid in order, with a place kept for each heading that wasn't recognised: Vision
/// can miss one, such as today's in white on a coloured dot. What is under such a place has no day (`nil`),
/// and the user is asked.
struct DayAxis {
    struct Slot {
        /// Nil: a heading is missing here.
        var day: Int?
        /// Its leading edge and middle along the axis.
        var leading: Double
        var middle: Double
        /// Goes up when the same weekday comes again: two weeks beside each other.
        var week = 0
    }

    private(set) var slots: [Slot]
    /// From one heading to the next.
    let step: Double
    /// From one day to the next: `step`, unless all headings are further apart than that ("Mon Wed Fri").
    let oneDay: Double
    /// Neighbours further apart in the week than one day, while nothing shows how wide one day is: the days
    /// between them may be hidden, or missed. How many days apart, by the index of the first one.
    private var unproven: [Int: Int] = [:]
    /// Two neighbouring weekdays were recognised, so `step` is one day.
    private let isMeasured: Bool
    /// One day on its own: there is nothing beside it to miss.
    private var isOnly = false

    /// The view of one day, `width` wide.
    init(only day: Int?, leading: Double, width: Double) {
        slots = [Slot(day: day, leading: leading, middle: leading + width / 2)]
        step = max(width, 1)
        oneDay = step
        isMeasured = true
        isOnly = true
    }

    init(_ headings: [Slot]) {
        func apart(_ a: Slot, _ b: Slot) -> Int { ((b.day ?? 0) - (a.day ?? 0) + 7) % 7 }
        let pairs = Array(zip(headings, headings.dropFirst()))
        let gaps = pairs.map { $0.1.middle - $0.0.middle }
        let single = pairs.indices.filter { apart(pairs[$0].0, pairs[$0].1) == 1 }.map { gaps[$0] }.sorted()
        let measured = !single.isEmpty
        isMeasured = measured
        step = max(measured ? single[single.count / 2] : gaps.min() ?? 1, 1)
        oneDay = measured ? step : max(pairs.indices.map { gaps[$0] / Double(max(apart(pairs[$0].0, pairs[$0].1), 1)) }.min() ?? step, 1)
        slots = headings.first.map { [$0] } ?? []
        for (i, pair) in pairs.enumerated() {
            let (a, b) = pair
            // The weekdays say how many can be missing at most ("Mon" and "Thu": two).
            let between = apart(a, b) == 0 ? 6 : apart(a, b) - 1
            if measured {
                let missing = max(0, min(Int((gaps[i] / step).rounded()) - 1, between))
                for k in 0..<missing {
                    let part = Double(k + 1) / Double(missing + 1)
                    slots.append(Slot(day: nil, leading: a.leading + (b.leading - a.leading) * part,
                                      middle: a.middle + (b.middle - a.middle) * part))
                }
            } else if between > 0 {
                unproven[slots.count - 1] = between + 1
            }
            slots.append(b)
        }
        var seen: Set<Int> = [], week = 0
        for i in slots.indices {
            if let day = slots[i].day, !seen.insert(day).inserted {
                week += 1
                seen = [day]
            }
            slots[i].week = week
        }
    }

    /// How many school days can still come before the first heading, and after the last one.
    var roomBefore: Int {
        guard !isOnly, let first = slots.first?.day, first != 1 else { return 0 }
        // Up to Monday, or Sunday when the week goes on until Saturday.
        return min((first + 5) % 7, 4) + (slots.last?.day == 7 ? 1 : 0)
    }
    var roomAfter: Int {
        guard !isOnly, let last = slots.last?.day, (2...6).contains(last) else { return 0 }
        return 6 - last + (slots.first?.day == 1 ? 1 : 0)
    }

    /// Does something this far from slot `i` belong to it? Not when it's where a hidden day would be.
    func belongs(_ offset: Double, to i: Int) -> Bool {
        guard !isMeasured else { return true }
        if offset > 0 {
            if let days = unproven[i], i + 1 < slots.count {
                return offset <= (slots[i + 1].middle - slots[i].middle) / Double(days) / 2
            }
            return i + 1 < slots.count || roomAfter == 0 || offset <= step / 4
        }
        if i > 0, let days = unproven[i - 1] { return -offset <= (slots[i].middle - slots[i - 1].middle) / Double(days) / 2 }
        return i > 0 || roomBefore == 0 || -offset <= step / 4
    }

    /// Something this far before the first heading or after the last: where a missed day would be?
    func isWhereADayIsMissing(_ distance: Double, room: Int) -> Bool {
        let days = (distance / oneDay).rounded()
        return days >= 1 && days <= Double(room) && abs(distance / oneDay - days) < 0.25
    }
}

// MARK: - Week grid

/// Days across the top.
struct WeekGrid {
    private struct Header {
        var days: DayAxis
        var boxes: [(day: Int, box: TextBox)]
        var top: Double
        var bottom: Double
    }

    /// What one week of a grid gave.
    private struct Week {
        var classes: [ImportedClass] = []
        var unplaced: [String] = []
    }

    private let pieces: [TextPiece]
    private let headers: [Header]
    private let style: ClockStyle

    init?(_ pieces: [TextPiece], style: ClockStyle) {
        let rows = pieces.inRows()
        var found = rows.compactMap { Self.header($0, atLeast: 3) }
        if found.isEmpty, let i = rows.firstIndex(where: { row in row.contains { DayText.heading($0.text) != nil } }) {
            // Only two of the headings were recognised: a grid when nothing but titles is above them.
            let above = rows[..<i].joined()
            if above.allSatisfy({ CourseText.codes(in: $0.text).isEmpty && ClockText.spans(in: $0.text, joinNeighbours: false).isEmpty }) {
                found = Self.header(rows[i], atLeast: 2).map { [$0] } ?? []
            }
        }
        let named = found.filter { header in rows.contains { Self.isName($0, of: header, codesOnly: found.count == 1) } }
        if found.count == 1 || named.count == found.count { found.removeAll { h in named.contains { $0.top == h.top } } }
        func count(_ h: Header) -> Int { Set(h.boxes.map(\.day)).count }
        guard let most = found.map(count).max() else { return nil }
        // Two grids under each other ("Week A", "Week B") have the same header twice, maybe with a heading
        // missed in one of them.
        headers = found.filter { count($0) >= max(min(3, most), most - 2) }
        self.pieces = pieces
        self.style = style
    }

    /// The days on top of a day's list, to choose one: what is under them doesn't belong to the first one.
    /// The text runs on under the other days, which it can't in a grid.
    static func withoutDayStrips(_ pieces: [TextPiece]) -> [TextPiece] {
        let rows = pieces.inRows()
        var out = pieces
        for row in rows {
            // The days of one class, on its card, are read as such.
            guard let header = header(row, atLeast: 3), let first = header.days.slots.first, let last = header.days.slots.last,
                  !rows.contains(where: { isName($0, of: header, codesOnly: true) }) else { continue }
            let step = header.days.step
            let below = pieces.filter { p in
                p.box.midY > header.bottom && p.box.midX > first.leading - step / 2 && p.box.minX < last.middle + step / 2
                    && (p.text.contains(where: \.isLetter) || p.text.contains(":"))
            }
            let running = below.filter { p in
                p.box.width > step * 1.3 && CourseText.codes(in: p.text).count < 2 && ClockText.spans(in: p.text, joinNeighbours: false).count < 2
                    && !zip(p.words, p.words.dropFirst()).contains { $1.box.minX - $0.box.maxX > p.box.height * 0.8 }
            }
            let hasHours = pieces.contains { p in
                p.box.midY > header.bottom && p.box.maxX <= first.leading && !ClockText.spans(in: p.text, joinNeighbours: false).isEmpty
            }
            // "Wednesday, January 13" under the days: that's the one that was chosen.
            let isOneDay = rows.contains { r in r.count == 1 && r[0].box.midY > header.bottom && DayText.heading(r[0].text) != nil }
            let rest = out.filter { p in !row.contains { $0.box == p.box } }
            let runsOn = (running.count > 1 && running.count * 10 >= below.count * 3) || (!running.isEmpty && running.count * 2 >= below.count)
            if isOneDay || (!hasHours && (runsOn
                                          || WeekGrid(dayView: rest, style: .unknown) != nil)) {
                out = rest
            }
        }
        return out
    }

    /// "BIO 201" right above the days: those are the days of one class, on a card, not the top of a grid.
    private static func isName(_ row: [TextPiece], of header: Header, codesOnly: Bool) -> Bool {
        let box = row.bounds
        return box.maxY <= header.top + box.height * 0.3 && header.top - box.maxY < box.height * 1.5
            && row.contains { p in
                !CourseText.codes(in: p.text).isEmpty || (!codesOnly && !CourseText.isNoise(p.text) && CourseText.weekNote(p.text) == nil)
            }
    }

    /// One day of a calendar app: the hours down the side, one after the other, and the classes beside them.
    init?(dayView pieces: [TextPiece], style: ClockStyle) {
        func isLabel(_ p: TextPiece) -> Bool {
            guard let span = ClockText.spans(in: p.text, joinNeighbours: false).first, span.end == nil, span.length == nil else { return false }
            return span.start.minute == 0 && span.range.length >= (p.text as NSString).length
        }
        let labels = pieces.filter(isLabel).sorted { $0.box.midY < $1.box.midY }
        guard labels.count >= 4, let first = labels.first, labels.allSatisfy({ $0.box.overlapX(first.box) > 0.5 }),
              // "50 min" under a time: a list of classes, not of hours.
              !pieces.contains(where: { $0.box.overlapX(first.box) > 0 && ClockText.length(alone: $0.text) != nil }) else { return nil }
        let steps = zip(labels, labels.dropFirst()).map { $1.box.midY - $0.box.midY }
        guard let least = steps.min(), let most = steps.max(), least > first.box.height * 1.5, most < least * 1.15 else { return nil }
        let right = labels.map(\.box.maxX).max() ?? 0
        let top = first.box.minY - first.box.height
        let cells = pieces.filter { !isLabel($0) && $0.box.minX > right && $0.box.midY > top }
        guard let from = cells.map(\.box.minX).min(), let to = cells.map(\.box.maxX).max() else { return nil }
        let above = Set(pieces.filter { $0.box.midY < top }.compactMap { DayText.heading($0.text) })
        let axis = DayAxis(only: above.count == 1 ? above.first : nil, leading: from, width: (to - from) * 1.2)
        headers = [Header(days: axis, boxes: [(day: 0, box: TextBox(x: from, y: top, width: 1, height: 0))], top: top, bottom: top)]
        self.pieces = pieces
        self.style = style
    }

    private static func header(_ row: [TextPiece], atLeast count: Int) -> Header? {
        guard ClockText.spans(in: row.map(\.text).joined(separator: " | "), joinNeighbours: false).isEmpty else { return nil }
        let words = row.flatMap(\.words)
        var columns: [(day: Int, box: TextBox)] = words.compactMap { w in DayText.heading(w.text).map { (day: $0, box: w.box) } }
        if columns.count < 3 {
            // "M T W T F": letters only count when that's (nearly) all there is.
            let letters = words.compactMap { w in DayText.columnLetter(w.text).map { (options: $0, box: w.box) } }
            let texts = words.filter { $0.text.contains(where: \.isLetter) }.count
            if (letters.count >= 4 && texts <= letters.count + 1) || (letters.count == 3 && texts == 3) {
                let days = Self.days(letters.map(\.options), at: letters.map(\.box.midX))
                columns = zip(days, letters).map { (day: $0, box: $1.box) }
            }
        }
        guard Set(columns.map(\.day)).count >= count else { return nil }
        // "Mon Wed Fri" in a list is close together; columns are far apart.
        let height = columns.map(\.box.height).max() ?? 1
        let least = (columns.count > 2 ? 0.8 : 3) * height
        guard zip(columns, columns.dropFirst()).allSatisfy({ $1.box.minX - $0.box.maxX > least }) else { return nil }
        if columns.count == 2, words.contains(where: { DayText.heading($0.text) == nil && $0.text.contains(where: \.isLetter) }) { return nil }
        let slots = columns.map { DayAxis.Slot(day: $0.day, leading: $0.box.minX, middle: $0.box.midX) }
        return Header(days: DayAxis(slots), boxes: columns, top: columns.map(\.box.minY).min() ?? 0, bottom: columns.map(\.box.maxY).max() ?? 0)
    }

    /// Which days letters stand for. "T" and "S" are two days each: the one that fits the others' order and
    /// distances, also when some letters weren't recognised ("M   T F" with room for two: Thursday).
    private static func days(_ options: [[Int]], at places: [Double]) -> [Int] {
        var best: (days: [Int], error: Double)?
        // The week starts on Monday or on Sunday.
        for order in [{ ($0 + 5) % 7 }, { $0 - 1 }] as [(Int) -> Int] {
            var all: [[Int]] = [[]]
            for choices in options {
                all = all.flatMap { days in
                    choices.filter { day in days.last.map { order($0) < order(day) } ?? true }.map { days + [$0] }
                }
            }
            for days in all {
                let error = misfit(days.map { Double(order($0)) }, places)
                if error < (best?.error ?? .infinity) { best = (days, error) }
            }
        }
        return best?.days ?? []
    }

    /// How far the places are from a straight line through the days.
    private static func misfit(_ days: [Double], _ places: [Double]) -> Double {
        let n = Double(days.count), x = days.reduce(0, +) / n, y = places.reduce(0, +) / n
        let spread = days.reduce(0) { $0 + ($1 - x) * ($1 - x) }
        guard spread > 0 else { return .infinity }
        let slope = zip(days, places).reduce(0) { $0 + ($1.0 - x) * ($1.1 - y) } / spread
        guard slope > 0 else { return .infinity }
        return zip(days, places).reduce(0) { $0 + abs($1.1 - y - slope * ($1.0 - x)) } / slope
    }

    func read() -> TimetableImportResult {
        var weeks: [Week] = []
        for (i, h) in headers.enumerated() {
            let end = i + 1 < headers.count ? headers[i + 1].top : .infinity
            weeks += read(h, pieces.filter { $0.box.midY > h.bottom && $0.box.midY < end })
        }
        var raw = weeks.flatMap(\.classes)
        // "Week A" above the only grid: what's in it may not be there next week.
        let isOneOfTwo = weeks.count == 1 && pieces.contains { $0.box.midY < headers[0].top && CourseText.isEveryOtherWeek($0.text) }
        for i in raw.indices where !raw[i].isLeftOut {
            let c = raw[i]
            // A class that isn't in every grid isn't every week.
            let everywhere = weeks.allSatisfy { week in
                week.classes.contains { !$0.isLeftOut && TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name)
                    && $0.weekdays == c.weekdays && $0.startMinute == c.startMinute }
            }
            if !everywhere || isOneOfTwo {
                raw[i].recurrence = nil
                raw[i].add(.everyOtherWeek)
            }
        }
        // Everything on one of many days: maybe the view of the day that was chosen.
        if raw.count > 1, headers[0].days.slots.count > 2, Set(raw.map(\.weekdays)).count == 1 {
            for i in raw.indices { raw[i].add(.checkDays) }
        }
        return ScreenshotTimetable.result(raw, unplaced: weeks.flatMap(\.unplaced))
    }

    private func read(_ header: Header, _ below: [TextPiece]) -> [Week] {
        let axis = header.days, slots = axis.slots, width = axis.step
        let alignsLeft = Self.alignsLeft(slots, below, width)
        // Half a day on both sides. When only every other day has a heading, the day in between may be a missed one.
        let reach = axis.oneDay < width ? axis.oneDay * 0.6 : width / 2
        let edges = alignsLeft ? slots.map { $0.leading - width * 0.08 }
            : [slots[0].middle - reach] + zip(slots, slots.dropFirst()).map { ($0.middle + $1.middle) / 2 }
        // Where the last day ends.
        let end = alignsLeft ? edges[edges.count - 1] + max(2 * reach, axis.oneDay) : slots[slots.count - 1].middle + reach
        // Text can also run into a day whose heading was missed.
        let cuts = (axis.roomBefore > 0 ? [edges[0] - axis.oneDay] : []) + edges + (axis.roomAfter > 0 ? [end] : [])
        let cut = below.flatMap { $0.split(at: cuts, slack: width * 0.12) }

        let beside = cut.filter { $0.box.midX < edges[0] }.inBlocks()
        let isHours = beside.map { block in
            let text = block.map(\.text).joined(separator: "\n")
            return CourseText.codes(in: text).isEmpty && Self.titles(text).isEmpty
        }
        let hours = HourAxis(zip(beside, isHours).filter(\.1).flatMap(\.0), style: style, vertical: true)
        let before = zip(beside, isHours).filter { !$0.1 }.map(\.0)
        let after = cut.filter { $0.box.midX >= end }.inBlocks()
        var bySlot: [[[TextPiece]]] = []
        for i in slots.indices {
            let right = i + 1 < edges.count ? edges[i + 1] : end
            bySlot.append(cut.filter { $0.box.midX >= edges[i] && $0.box.midX < right }.inBlocks())
        }
        let judge = CodeJudge(blocks: bySlot.flatMap { $0 } + before)

        var weeks = Array(repeating: Week(), count: (slots.last?.week ?? 0) + 1)
        func place(_ block: [TextPiece]) -> Double { alignsLeft ? block.bounds.minX : block.bounds.midX }
        func place(_ slot: DayAxis.Slot) -> Double { alignsLeft ? slot.leading : slot.middle }
        for (i, blocks) in bySlot.enumerated() {
            let slot = slots[i]
            let isHere = blocks.map { slot.day != nil && axis.belongs(place($0) - place(slot), to: i) }
            for known in [true, false] {
                let some = zip(blocks, isHere).filter { $0.1 == known }.map(\.0)
                let days: Set<Int> = known ? Set([slot.day].compactMap { $0 }) : []
                weeks[slot.week].classes += classes(in: some, hours, judge, width, unplaced: &weeks[slot.week].unplaced)
                    .map { $0.imported(days: days) }
            }
        }
        // Beside the days we know: under a heading we missed, or no class at all.
        func outside(_ block: [TextPiece], _ distances: [Double], room: Int, week: Int, all: Bool) {
            let text = block.map(\.text).joined(separator: "\n")
            let hasTime = !ClockText.spans(in: text, joinNeighbours: true).isEmpty
            // The hours again, on the other side.
            if CourseText.codes(in: text).isEmpty && Self.titles(text).isEmpty { return }
            // With a time and without days of its own it's a class of a day we don't know. Without: when it's just
            // where another day would be. A list of courses beside the grid is wider than that.
            let ownDays = DayText.days(in: ClockText.blankingTimes(text, joinNeighbours: true), allowCodes: true).days
            let isAligned = distances.contains { axis.isWhereADayIsMissing($0, room: max(room, 1)) } && block.bounds.width < width
            if (hasTime && ownDays.isEmpty) || isAligned {
                weeks[week].classes += classes(in: [block], hours, judge, width, unplaced: &weeks[week].unplaced).map { $0.imported(days: []) }
            } else {
                let codes = CourseText.codes(in: text).map(\.name)
                weeks[week].unplaced += codes.isEmpty && all ? Self.titles(text) : codes
            }
        }
        let first = slots[0], last = slots[slots.count - 1]
        for block in before {
            outside(block, [first.leading - block.bounds.minX, first.middle - block.bounds.midX], room: axis.roomBefore, week: 0, all: true)
        }
        for block in after {
            outside(block, [block.bounds.minX - last.leading, block.bounds.midX - last.middle], room: axis.roomAfter, week: weeks.count - 1, all: false)
        }
        return weeks
    }

    /// Words beside a grid that aren't times or the names of its rows.
    private static func titles(_ text: String) -> [String] {
        ClockText.blankingTimes(text, joinNeighbours: false).split(separator: "\n").map { String($0).tidied }
            .filter { !CourseText.isNoise($0) && !rowName.matches($0) && CourseText.weekNote($0) == nil }
    }

    private static let rowName = Pattern(
        #"^(?:periods?|lessons?|blocks?|hours?|slots?|sessions?|p\s?\d+|\d+(?:st|nd|rd|th)?|(?:early |late )?(?:morning|afternoon|evening|night)|noon|midday|midnight|before school|after school|lunch|break|recess|registration|assembly|homeroom|form|tutor time|passing|gmt|utc|all[- ]day)\b"#)

    /// The classes in the blocks of one day.
    private func classes(in blocks: [[TextPiece]], _ hours: HourAxis?, _ judge: CodeJudge, _ width: Double,
                         unplaced: inout [String]) -> [ReadClass] {
        var found: [ReadClass] = []
        for block in blocks {
            for var c in Self.byRow(block, hours, judge).flatMap({ BlockReader.read($0, style: style, judge: judge, columnWidth: width) }) {
                if c.start == nil, let hours {
                    guard let time = hours.time(from: c.box.minY, to: c.box.maxY, lineHeight: block[0].box.height), time.end != nil || c.box.maxY > hours.labels[0].leading else {
                        // Under or above the hours: a list of courses, a legend.
                        unplaced += block.flatMap { CourseText.codes(in: $0.text) }.map(\.name)
                        continue
                    }
                    c.start = time.start
                    c.end = time.end
                    c.notes.append(.timeFromPosition)
                    if time.guessed { c.notes.append(.amOrPm) }
                }
                // Too wide for one day: maybe it belongs to its neighbour too.
                if c.box.width > width * 1.6 { c.notes.append(.checkDays) }
                // Text without a name is only a class if it has a time of its own.
                let isNamed = !c.name.isEmpty || !c.choices.isEmpty
                if !isNamed && (c.start == nil || !block.contains { !ClockText.spans(in: $0.text, joinNeighbours: false).isEmpty }) { continue }
                if c.start == nil && !c.hasCode {
                    unplaced.append(c.name)
                    continue
                }
                found.append(c)
            }
        }
        found = Self.absorbingRooms(found)
        return hours == nil ? found : Self.joiningRows(found)
    }

    /// In a tight table the cells of two rows can look like one block. Without times of its own, a block
    /// is cut where the text moves on to the next hour.
    private static func byRow(_ block: [TextPiece], _ hours: HourAxis?, _ judge: CodeJudge) -> [[TextPiece]] {
        guard let hours, block.count > 1,
              ClockText.spans(in: block.map(\.text).joined(separator: "\n"), joinNeighbours: false).isEmpty else { return [block] }
        let anyCode = block.contains { !CourseText.codes(in: $0.text).isEmpty }
        func row(_ p: TextPiece) -> (index: Int, distance: Double) {
            hours.labels.enumerated().map { ($0.offset, abs($0.element.position - p.box.midY) / hours.pitch) }
                .min { $0.1 < $1.1 } ?? (0, .infinity)
        }
        var out: [[TextPiece]] = [[block[0]]]
        var current = row(block[0]).index
        for p in block.dropFirst() {
            let r = row(p)
            if r.index != current, r.distance < 0.3, !anyCode || CourseText.codes(in: p.text).contains(where: { judge.isCourse($0.prefix) }) {
                out.append([p])
                current = r.index
            } else {
                out[out.count - 1].append(p)
            }
        }
        return out
    }

    /// "SCI 101" a little under "BIO 201", without a time of its own: its room, not a second class.
    private static func absorbingRooms(_ found: [ReadClass]) -> [ReadClass] {
        func isBare(_ c: ReadClass) -> Bool {
            guard c.hasCode, c.start == nil || c.notes.contains(.timeFromPosition), let code = CourseText.codes(in: c.name).first else { return false }
            return code.name == c.name && !CourseText.isSubject(code.prefix)
        }
        var out: [ReadClass] = []
        for c in found.sorted(by: { $0.box.minY < $1.box.minY }) {
            if isBare(c), let i = out.indices.last, out[i].room == nil, out[i].hasCode, !isBare(out[i]), c.start == nil || c.start == out[i].start,
               c.box.minY - out[i].box.maxY < 3 * c.box.height, out[i].box.overlapX(c.box) > 0 {
                out[i].room = c.name
                out[i].notes.append(.tookAsRoom(c.name))
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// The same class in the next row again is one long class.
    private static func joiningRows(_ found: [ReadClass]) -> [ReadClass] {
        var out: [ReadClass] = []
        for c in found.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            if !c.name.isEmpty, let start = c.start,
               let i = out.lastIndex(where: { TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name) && $0.isLeftOut == c.isLeftOut }),
               let end = out[i].end, (0...15).contains(start - end),
               c.notes.contains(.timeFromPosition) || !c.notes.contains(.amOrPm) {
                out[i].end = c.end
                if !out[i].notes.contains(.joinedRows) { out[i].notes.append(.joinedRows) }
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Does the text line up with the left side of the headings, or is it centred under them?
    private static func alignsLeft(_ slots: [DayAxis.Slot], _ below: [TextPiece], _ width: Double) -> Bool {
        var left = 0, centre = 0
        for p in below {
            for slot in slots {
                let toLeft = abs(p.box.minX - slot.leading), toMiddle = abs(p.box.midX - slot.middle)
                // Short texts (dates under the headings) fit both ways.
                if toLeft < width * 0.1, toLeft < toMiddle - width * 0.03 { left += 1 }
                if toMiddle < width * 0.1, toMiddle < toLeft - width * 0.03 { centre += 1 }
            }
        }
        if left != centre { return left > centre }
        // No text fits exactly: the closest wins.
        func distance(_ to: (DayAxis.Slot, TextPiece) -> Double) -> Double {
            below.filter { $0.box.midX > (slots.first?.leading ?? 0) }.reduce(0) { sum, p in sum + (slots.map { abs(to($0, p)) }.min() ?? 0) }
        }
        return distance { $1.box.minX - $0.leading } < distance { $1.box.midX - $0.middle }
    }
}

// MARK: - Turned grid

/// Days down the side, times across the top.
struct TurnedGrid {
    private struct Row {
        /// Its place in `days`. Nil: above or below the days we know.
        var index: Int?
        var day: Int?
        var middle: Double
        var leading: Double
    }

    private let days: DayAxis
    private let hours: HourAxis
    private let cells: [TextPiece]
    private let style: ClockStyle

    init?(_ pieces: [TextPiece], style: ClockStyle) {
        let labels = pieces.compactMap { p in DayText.heading(p.text).map { (day: $0, box: p.box) } }
            .sorted { $0.box.minY < $1.box.minY }
        guard let first = labels.first, Set(labels.map(\.day)).count == labels.count, labels.count >= 3 else { return nil }
        let right = labels.map(\.box.maxX).max() ?? 0
        guard labels.allSatisfy({ $0.box.overlapX(first.box) > 0 }) else { return nil }
        // The hours: a row above the first day with at least three times.
        let above = pieces.filter { $0.box.midY < first.box.minY && $0.box.midX > right }
        guard let row = above.inRows().last(where: { HourAxis($0, style: style, vertical: false).map { $0.labels.count >= 3 } ?? false }),
              let axis = HourAxis(row, style: style, vertical: false) else { return nil }
        days = DayAxis(labels.map { DayAxis.Slot(day: $0.day, leading: $0.box.minY, middle: $0.box.midY) })
        hours = axis
        let bottom = row.bounds.maxY
        cells = pieces.filter { $0.box.minX > first.box.minX && $0.box.midX > right && $0.box.midY > bottom }
        self.style = style
    }

    /// The days, and places above and below them for days that may have been missed.
    private var rows: [Row] {
        var out = days.slots.enumerated().map { Row(index: $0.offset, day: $0.element.day, middle: $0.element.middle, leading: $0.element.leading) }
        guard let top = out.first, let bottom = out.last else { return out }
        for k in 0..<days.roomBefore {
            let up = Double(k + 1) * days.step
            out.append(Row(index: nil, day: nil, middle: top.middle - up, leading: top.leading - up))
        }
        for k in 0..<days.roomAfter {
            let down = Double(k + 1) * days.step
            out.append(Row(index: nil, day: nil, middle: bottom.middle + down, leading: bottom.leading + down))
        }
        return out
    }

    func read() -> TimetableImportResult {
        let positions = hours.labels.map(\.position)
        let edges = zip(positions, positions.dropFirst()).map { ($0 + $1) / 2 }
        let rows = self.rows
        var byRow: [Int: [TextPiece]] = [:], unplaced: [String] = []
        for p in cells.flatMap({ $0.split(at: edges, slack: hours.pitch * 0.12) }) {
            guard let nearest = rows.indices.min(by: { abs(rows[$0].middle - p.box.midY) < abs(rows[$1].middle - p.box.midY) }),
                  abs(rows[nearest].middle - p.box.midY) < days.step * 0.75 else {
                unplaced += CourseText.codes(in: p.text).map(\.name)
                continue
            }
            byRow[nearest, default: []].append(p)
        }
        let blocks = byRow.sorted { $0.key < $1.key }.map { (row: rows[$0.key], blocks: $0.value.inBlocks()) }
        let judge = CodeJudge(blocks: blocks.flatMap(\.blocks))
        var classes: [ImportedClass] = []
        for (row, rowBlocks) in blocks {
            for block in rowBlocks {
                let day = isIn(row, block) ? row.day : nil
                for var c in BlockReader.read(block, style: style, judge: judge, columnWidth: hours.pitch) where !c.name.isEmpty || !c.choices.isEmpty {
                    if c.start == nil {
                        guard let nearest = hours.labels.min(by: { distance($0, c.box) < distance($1, c.box) }) else { continue }
                        c.start = nearest.start
                        c.end = nearest.end
                        c.notes.append(.timeFromPosition)
                        if nearest.guessed { c.notes.append(.amOrPm) }
                    }
                    classes.append(c.imported(days: day.map { [$0] } ?? []))
                }
            }
        }
        return ScreenshotTimetable.result(classes, unplaced: unplaced)
    }

    /// Text in a row lines up with its middle or its top.
    private func isIn(_ row: Row, _ block: [TextPiece]) -> Bool {
        guard let i = row.index else { return false }
        let box = block.bounds
        let toMiddle = box.midY - row.middle, toTop = box.minY - row.leading
        return days.belongs(abs(toMiddle) < abs(toTop) ? toMiddle : toTop, to: i)
    }

    /// Labels and cells line up by their middles or by their left edges.
    private func distance(_ label: HourAxis.Label, _ box: TextBox) -> Double {
        min(abs(label.position - box.midX), abs(label.leading - box.minX))
    }
}

// MARK: - Classes side by side without their days

/// Blocks beside each other, each with a name and a time: cards in two columns, or a week grid of which
/// hardly any heading was recognised. Then only a block right under a heading gets its day; the others are
/// asked about.
struct ColumnsWithoutDays {
    private let blocks: [[TextPiece]]
    private let headings: [(day: Int, box: TextBox)]
    /// Cards: each block has days of its own.
    private let isCards: Bool
    private let style: ClockStyle

    init?(_ pieces: [TextPiece], style: ClockStyle) {
        headings = pieces.compactMap { p in DayText.heading(p.text).map { (day: $0, box: p.box) } }
        let all = pieces.filter { DayText.heading($0.text) == nil }.inBlocks()
        func times(_ block: [TextPiece]) -> [ClockText.Span] {
            ClockText.spans(in: block.map(\.text).joined(separator: "\n"), joinNeighbours: true)
        }
        // A name above a time (or under it): not the column of a table.
        let cells = all.filter { block in
            guard block.count > 1 else { return false }
            let spans = times(block)
            let names = block.filter { p in
                !CourseText.codes(in: p.text).isEmpty
                    || (ClockText.spans(in: p.text, joinNeighbours: false).isEmpty && !CourseText.isNoise(ClockText.blankingTimes(p.text, joinNeighbours: false)))
            }
            return !spans.isEmpty && spans.count <= names.count
        }
        let boxes = cells.map(\.bounds)
        let hasNeighbours = boxes.contains { a in boxes.contains { b in a.overlapY(b) > 0.5 && a.overlapX(b) == 0 } }
        guard hasNeighbours else { return nil }
        isCards = !Self.days(cells.flatMap { $0 }).isEmpty
        // The day of a card may stand alone, like a heading.
        blocks = isCards ? pieces.inBlocks() : all
        self.style = style
    }

    private static func days(_ pieces: [TextPiece]) -> [Int] {
        pieces.flatMap { p in
            DayText.days(in: ClockText.blankingTimes(p.text, joinNeighbours: false), allowCodes: true).days
        }
    }

    func read() -> TimetableImportResult {
        let judge = CodeJudge(blocks: blocks)
        var classes: [ImportedClass] = [], unplaced: [String] = []
        if isCards {
            for block in blocks {
                let card = ClassList(block, style: style).read()
                classes += card.classes + card.leftOut
                unplaced += card.unplaced
            }
            return ScreenshotTimetable.result(classes, unplaced: unplaced)
        }
        for block in blocks {
            let box = block.bounds
            let above = headings.filter { h in
                h.box.maxY <= box.minY + h.box.height && min(abs(h.box.minX - box.minX), abs(h.box.midX - box.midX)) < h.box.height
            }
            let day = above.max { $0.box.minY < $1.box.minY }?.day
            for c in BlockReader.read(block, style: style, judge: judge, columnWidth: .infinity) where !c.name.isEmpty || !c.choices.isEmpty {
                if c.start == nil {
                    unplaced += CourseText.codes(in: c.name).map(\.name)
                } else {
                    classes.append(c.imported(days: day.map { [$0] } ?? []))
                }
            }
        }
        return ScreenshotTimetable.result(classes, unplaced: unplaced)
    }
}
