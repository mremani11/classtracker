import Foundation

/// Reads a timetable from the text recognised in a screenshot. Pure: the app does the recognising (on
/// the phone, with Vision) and passes the lines with their positions.
///
/// It tries, in order:
/// 1. a week grid: days across the top, with times on the classes or down the side;
/// 2. a turned grid: days down the side, times across the top;
/// 3. a list: registration tables, cards, one line per class, or an agenda with day headings.
///
/// Anything it isn't sure of is left empty or flagged (`ImportGap`, `ImportNote`).
public enum ScreenshotTimetable {
    public static func read(_ lines: [RecognizedLine]) -> TimetableImportResult {
        let pieces = withoutStatusBarClock(lines.compactMap(TextPiece.init))
        guard !pieces.isEmpty else { return TimetableImportResult() }
        let style = ClockStyle.of(pieces.map(\.text))
        if let grid = WeekGrid(pieces, style: style)?.read(), !grid.classes.isEmpty { return grid }
        if let turned = TurnedGrid(pieces, style: style)?.read(), !turned.classes.isEmpty { return turned }
        return ClassList(pieces, style: style).read()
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
    var everyOtherWeek = false
    var notes: [ImportNote] = []
    var hasCode = false

    /// How often: labs and "Week A" are asked about, the rest is weekly.
    func imported(days: Set<Int>) -> ImportedClass {
        var c = ImportedClass(name: name, weekdays: days, startMinute: start, endMinute: end, room: room,
                              recurrence: everyOtherWeek || CourseText.isLab(name) ? nil : .weekly, notes: notes)
        if everyOtherWeek { c.add(.everyOtherWeek) }
        return c
    }
}

/// Which prefixes are courses and which are buildings ("BIO 201" in "SCI 101"): the same shape, but a
/// course comes first in its block and a room later.
struct CodeVotes {
    private var first: [String: Int] = [:]
    private var later: [String: Int] = [:]

    init(blocks: [[TextPiece]]) {
        for block in blocks {
            var seen: Set<String> = []
            for (i, code) in block.flatMap({ CourseText.codes(in: $0.text) }).enumerated() where seen.insert(code.name).inserted {
                if i == 0 { first[code.prefix, default: 0] += 1 } else { later[code.prefix, default: 0] += 1 }
            }
        }
    }

    func isCourse(_ prefix: String) -> Bool { first[prefix, default: 0] > 0 }
    /// Seen as a room more than once, and never as a course: no need to ask.
    func isKnownRoom(_ prefix: String) -> Bool { !isCourse(prefix) && later[prefix, default: 0] > 1 }
}

enum BlockReader {
    /// The classes in one block of lines (usually one).
    static func read(_ block: [TextPiece], style: ClockStyle, votes: CodeVotes, columnWidth: Double) -> [ReadClass] {
        let texts = block.map(\.text)
        let joined = texts.joined(separator: "\n")
        // Where each line starts in `joined`.
        var starts: [Int] = [], at = 0
        for t in texts { starts.append(at); at += (t as NSString).length + 1 }
        func lineIndex(_ location: Int) -> Int { (starts.lastIndex { $0 <= location }) ?? 0 }

        let spans = ClockText.spans(in: joined, joinNeighbours: true)
        // The text without its times, back in lines.
        let bare = joined.blanking(spans.flatMap { s in
            [s.start.range] + (s.end.map { [$0.range, NSRange(location: s.start.range.upperBound,
                                                              length: $0.range.location - s.start.range.upperBound)] } ?? [])
        }.filter { !joined.slice($0).contains("\n") })
        let bareLines = zip(starts, texts).map { start, t in bare.slice(NSRange(location: start, length: (t as NSString).length)) }
        let codes = bareLines.enumerated().flatMap { i, t in CourseText.codes(in: t).map { (line: i, code: $0) } }

        if spans.count >= 2 {
            return severalTimes(spans, block, bareLines, codes, lineOf: { lineIndex($0) }, style, votes, columnWidth)
        }

        // One time (or none) and several courses: they share the slot.
        var courses: [(line: Int, code: CourseText.Code)] = []
        for c in codes where !courses.contains(where: { $0.code.name == c.code.name }) && (courses.isEmpty || votes.isCourse(c.code.prefix)) {
            courses.append(c)
        }
        let time = spans.first.map { $0.resolved(style: style) }
        if courses.count >= 2 {
            return courses.enumerated().map { i, course in
                let next = i + 1 < courses.count ? courses[i + 1].line : bareLines.count
                let range = course.line..<max(course.line + 1, next)
                var c = describe(Array(block[range]), Array(bareLines[range]), votes, columnWidth, only: course.code)
                apply(time, spans.first, to: &c)
                return c
            }
        }
        var c = describe(block, bareLines, votes, columnWidth)
        apply(time, spans.first, to: &c)
        return [c]
    }

    /// Classes stacked without a gap: one per time.
    private static func severalTimes(_ spans: [ClockText.Span], _ block: [TextPiece], _ bareLines: [String],
                                     _ codes: [(line: Int, code: CourseText.Code)], lineOf: (Int) -> Int,
                                     _ style: ClockStyle, _ votes: CodeVotes, _ columnWidth: Double) -> [ReadClass] {
        let timeLines = spans.map { lineOf($0.range.location) }
        let nameLinesFirst = timeLines[0]   // lines above the first time: 0 = the time comes first
        var firstLines: [Int] = [0]
        var unsure = false
        for k in 1..<spans.count {
            let earliest = timeLines[k - 1] + 1
            if nameLinesFirst == 0 || timeLines[k] <= earliest {
                firstLines.append(timeLines[k])
            } else if let course = codes.first(where: { (earliest...timeLines[k]).contains($0.line)
                                                        && votes.isCourse($0.code.prefix) }) {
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
            var c = describe(Array(block[from..<to]), Array(bareLines[from..<to]), votes, columnWidth)
            if c.name.isEmpty, let last = out.last { c.name = last.name }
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
    static func describe(_ block: [TextPiece], _ lines: [String], _ votes: CodeVotes, _ columnWidth: Double,
                         only: CourseText.Code? = nil) -> ReadClass {
        var c = ReadClass(box: block.bounds)
        let all = lines.joined(separator: "\n")
        c.everyOtherWeek = CourseText.isEveryOtherWeek(all)
        if block.contains(where: { $0.confidence < 0.4 }) { c.notes.append(.hardToRead) }

        // "World History" above "Main 12": the second is where, not what.
        let firstWords = lines.firstIndex { !CourseText.isNoise($0) } ?? 0
        let codes = lines.enumerated().flatMap { i, line in CourseText.codes(in: line).filter { !$0.isWeak || i <= firstWords } }
        if let code = only ?? codes.first {
            c.hasCode = true
            c.name = code.name
            if let component = CourseText.component(in: all) { c.name += " " + component }
            if let other = codes.first(where: { $0.name != code.name && !votes.isCourse($0.prefix) }) {
                c.room = other.name
                if !votes.isKnownRoom(other.prefix) { c.notes.append(.tookAsRoom(other.name)) }
            }
            c.room = c.room ?? lines.compactMap { line -> String? in
                let rest = line.blanking(CourseText.codes(in: line).map(\.range))
                return CourseText.room(in: rest)
            }.first
            return c
        }
        title(block, lines, columnWidth, into: &c)
        return c
    }

    /// The name of a class without a code: the first line that isn't a room, a person or a heading, with
    /// the lines it was wrapped over.
    private static func title(_ block: [TextPiece], _ lines: [String], _ columnWidth: Double, into c: inout ReadClass) {
        let texts = lines.map { line -> String in
            let found = DayText.days(in: line, allowCodes: true)
            return CourseText.withoutSection(line.blanking(found.ranges))
        }
        func usable(_ i: Int) -> Bool {
            texts.indices.contains(i) && !CourseText.isNoise(texts[i]) && !CourseText.isEveryOtherWeek(lines[i])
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

        // Hours only go up, which settles AM or PM.
        var previous = -1
        var out: [Label] = []
        for r in raws {
            let all = r.span.start.candidates(literal: r.span.start.isPadded)
            let options = all.filter { $0 > previous && ($0 >= 6 * 60 || previous >= 0 || all.count == 1) }
            guard let start = options.min() else { continue }
            let end = r.span.end.flatMap { e in
                e.candidates(literal: e.isPadded).filter { ClockText.plausibleMinutes.contains($0 - start) }.min()
            }
            out.append(Label(start: start, end: end, position: r.position, leading: r.leading))
            previous = start
        }
        guard out.count >= 2 else { return nil }

        // "9:00" above "9:50", then "10:00" above "10:50": pairs, not eight rows.
        if out.count >= 4, out.count % 2 == 0, out.allSatisfy({ $0.end == nil }) {
            let inside = stride(from: 0, to: out.count, by: 2).map { out[$0 + 1].position - out[$0].position }
            let between = stride(from: 1, to: out.count - 1, by: 2).map { out[$0 + 1].position - out[$0].position }
            if let widest = inside.max(), let narrowest = between.min(), widest < narrowest * 0.6 {
                out = stride(from: 0, to: out.count, by: 2).map {
                    Label(start: out[$0].start, end: out[$0 + 1].start, position: (out[$0].position + out[$0 + 1].position) / 2,
                          leading: out[$0].leading)
                }
            }
        }
        labels = out
        let steps = zip(out, out.dropFirst()).map { $1.position - $0.position }.sorted()
        pitch = steps.isEmpty ? 1 : max(steps[steps.count / 2], 1)
    }

    var hasEnds: Bool { labels.filter { $0.end != nil }.count * 2 > labels.count }

    /// The time for a block from `from` to `to` along the axis, and whether it's only an estimate.
    func time(from: Double, to: Double, lineHeight: Double) -> (start: Int, end: Int?, estimated: Bool)? {
        let middle = (from + to) / 2
        if hasEnds {
            guard let nearest = labels.min(by: { abs($0.position - middle) < abs($1.position - middle) }) else { return nil }
            let distance = abs(nearest.position - middle) / pitch
            return distance > 1 ? nil : (nearest.start, nearest.end, distance > 0.4)
        }
        // A one-row cell of a table: its middle is next to the label.
        if to - from <= pitch * 0.9, let label = labels.first(where: { abs($0.position - middle) < pitch * 0.15 }) {
            return (label.start, nil, true)
        }
        // In a tight table a line of text is nearly as high as its row, and starts well above the label's middle.
        let slack = max(pitch * 0.25, min(pitch * 0.4, lineHeight * 0.9))
        // A calendar: the text starts just under the line of its hour, or halfway for half past.
        guard let label = labels.last(where: { $0.position <= from + slack }) else { return nil }
        let hours = max(0, (from - label.position) / hour)
        guard hours < 6, from < labels[labels.count - 1].position + 1.5 * hour else { return nil }
        return (label.start + Int((hours + 0.08) * 2) * 30, nil, true)
    }

    /// Length of an hour along the axis.
    private var hour: Double {
        let perMinute = zip(labels, labels.dropFirst()).map { ($1.position - $0.position) / Double($1.start - $0.start) }.sorted()
        return perMinute.isEmpty ? pitch : perMinute[perMinute.count / 2] * 60
    }
}

// MARK: - Week grid

/// Days across the top.
struct WeekGrid {
    private struct Column {
        var day: Int
        var box: TextBox
    }

    private struct Header {
        var columns: [Column]
        var top: Double
        var bottom: Double
    }

    private let pieces: [TextPiece]
    private let headers: [Header]
    private let style: ClockStyle

    init?(_ pieces: [TextPiece], style: ClockStyle) {
        let found = pieces.inRows().compactMap(Self.header)
        guard let most = found.map({ Set($0.columns.map(\.day)).count }).max() else { return nil }
        // Two grids under each other ("Week A", "Week B") have the same header twice.
        headers = found.filter { Set($0.columns.map(\.day)).count == most }
        self.pieces = pieces
        self.style = style
    }

    private static func header(_ row: [TextPiece]) -> Header? {
        guard ClockText.spans(in: row.map(\.text).joined(separator: " | "), joinNeighbours: false).isEmpty else { return nil }
        let words = row.flatMap(\.words)
        var columns = words.compactMap { w in DayText.heading(w.text).map { Column(day: $0, box: w.box) } }
        if columns.count < 3 {
            // "M T W T F": letters only count when that's (nearly) all there is.
            let letters = words.compactMap { w in DayText.columnLetter(w.text).map { (options: $0, box: w.box) } }
            guard letters.count >= 4, words.filter({ $0.text.contains(where: \.isLetter) }).count <= letters.count + 1 else { return nil }
            columns = []
            for (i, l) in letters.enumerated() {
                let previous = columns.last?.day
                let day = l.options.count == 1 ? l.options[0]
                    : l.options.contains(3) ? (previous == 2 ? 3 : previous == 4 ? 5 : (i + 1 < letters.count && letters[i + 1].options == [4]) ? 3 : 5)
                    : (previous == nil || previous == 7 ? 1 : 7)
                columns.append(Column(day: day, box: l.box))
            }
        }
        guard Set(columns.map(\.day)).count >= 3 else { return nil }
        // "Mon Wed Fri" in a list is close together; columns are far apart.
        let height = columns.map(\.box.height).max() ?? 1
        guard zip(columns, columns.dropFirst()).allSatisfy({ $1.box.minX - $0.box.maxX > 0.8 * height }) else { return nil }
        return Header(columns: columns, top: columns.map(\.box.minY).min() ?? 0, bottom: columns.map(\.box.maxY).max() ?? 0)
    }

    func read() -> TimetableImportResult {
        var grids: [(classes: [ImportedClass], unplaced: [String])] = []
        for (i, h) in headers.enumerated() {
            let end = i + 1 < headers.count ? headers[i + 1].top : .infinity
            let below = pieces.filter { $0.box.midY > h.bottom && $0.box.midY < end }
            grids.append(read(h, below))
        }
        var raw = grids.flatMap(\.classes)
        if grids.count > 1 {
            // A class that isn't in every grid isn't every week.
            for i in raw.indices {
                let c = raw[i]
                let everywhere = grids.allSatisfy { $0.classes.contains { TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name)
                    && $0.weekdays == c.weekdays && $0.startMinute == c.startMinute } }
                if !everywhere {
                    raw[i].recurrence = nil
                    raw[i].add(.everyOtherWeek)
                }
            }
        }
        let classes = TimetableImport.merged(raw)
        let known = Set(classes.map { TimetableImport.nameKey(CourseText.codes(in: $0.name).first?.name ?? $0.name) })
        var unplaced: [String] = []
        for name in grids.flatMap(\.unplaced) where !known.contains(TimetableImport.nameKey(name)) && !unplaced.contains(name) {
            unplaced.append(name)
        }
        return TimetableImportResult(classes: classes, unplaced: unplaced)
    }

    private func read(_ header: Header, _ below: [TextPiece]) -> (classes: [ImportedClass], unplaced: [String]) {
        let columns = header.columns
        let steps = zip(columns, columns.dropFirst()).map { $1.box.midX - $0.box.midX }.sorted()
        let width = steps[steps.count / 2]
        let edges = Self.edges(columns.map(\.box), below, width)
        let cut = below.flatMap { $0.split(at: edges, slack: width * 0.12) }

        let hours = HourAxis(cut.filter { $0.box.midX < edges[0] }, style: style, vertical: true)
        var blocksByColumn: [[[TextPiece]]] = []
        for i in columns.indices {
            let left = edges[i], right = i + 1 < edges.count ? edges[i + 1] : left + width * 1.5
            blocksByColumn.append(cut.filter { $0.box.midX >= left && $0.box.midX < right }.inBlocks())
        }
        let votes = CodeVotes(blocks: blocksByColumn.flatMap { $0 })

        var classes: [ImportedClass] = [], unplaced: [String] = []
        for (column, blocks) in zip(columns, blocksByColumn) {
            var found: [ReadClass] = []
            for block in blocks {
                for var c in Self.byRow(block, hours, votes).flatMap({ BlockReader.read($0, style: style, votes: votes, columnWidth: width) }) {
                    if c.start == nil, let hours {
                        guard let time = hours.time(from: c.box.minY, to: c.box.maxY, lineHeight: block[0].box.height), time.end != nil || c.box.maxY > hours.labels[0].leading else {
                            // Under or above the hours: a list of courses, a legend.
                            unplaced += block.flatMap { CourseText.codes(in: $0.text) }.map(\.name)
                            continue
                        }
                        c.start = time.start
                        c.end = time.end
                        if time.estimated { c.notes.append(.timeFromPosition) }
                    }
                    // Too wide for one day: maybe it belongs to its neighbour too.
                    if c.box.width > width * 1.6 { c.notes.append(.checkDays) }
                    // Text without a name is only a class if it has a time of its own.
                    if c.name.isEmpty && (c.start == nil || !block.contains { !ClockText.spans(in: $0.text, joinNeighbours: false).isEmpty }) { continue }
                    if c.start == nil && !c.hasCode {
                        if !unplaced.contains(c.name) { unplaced.append(c.name) }
                        continue
                    }
                    found.append(c)
                }
            }
            if hours != nil { found = Self.joiningRows(found) }
            classes += found.map { $0.imported(days: [column.day]) }
        }
        return (classes, unplaced)
    }

    /// In a tight table the cells of two rows can look like one block. Without times of its own, a block
    /// is cut where the text moves on to the next hour.
    private static func byRow(_ block: [TextPiece], _ hours: HourAxis?, _ votes: CodeVotes) -> [[TextPiece]] {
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
            if r.index != current, r.distance < 0.3, !anyCode || CourseText.codes(in: p.text).contains(where: { votes.isCourse($0.prefix) }) {
                out.append([p])
                current = r.index
            } else {
                out[out.count - 1].append(p)
            }
        }
        return out
    }

    /// The same class in the next row again is one long class.
    private static func joiningRows(_ found: [ReadClass]) -> [ReadClass] {
        var out: [ReadClass] = []
        for c in found.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            if let i = out.lastIndex(where: { TimetableImport.nameKey($0.name) == TimetableImport.nameKey(c.name) }),
               let start = c.start, let end = out[i].end, (0...15).contains(start - end),
               !c.notes.contains(.amOrPm) {
                out[i].end = c.end
                if !out[i].notes.contains(.joinedRows) { out[i].notes.append(.joinedRows) }
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Left edges of the columns: halfway between centred headers, or at the headers when the text below
    /// lines up with their left side.
    private static func edges(_ boxes: [TextBox], _ below: [TextPiece], _ width: Double) -> [Double] {
        var left = 0, centre = 0
        for p in below {
            for b in boxes {
                if abs(p.box.minX - b.minX) < width * 0.1 { left += 1 }
                if abs(p.box.midX - b.midX) < width * 0.1 { centre += 1 }
            }
        }
        if left > centre { return boxes.map { $0.minX - width * 0.08 } }
        return [boxes[0].midX - width / 2] + zip(boxes, boxes.dropFirst()).map { ($0.midX + $1.midX) / 2 }
    }
}

// MARK: - Turned grid

/// Days down the side, times across the top.
struct TurnedGrid {
    private let days: [(day: Int, box: TextBox)]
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
        days = labels
        hours = axis
        let bottom = row.bounds.maxY
        cells = pieces.filter { $0.box.minX > first.box.minX && $0.box.midX > right && $0.box.midY > bottom }
        self.style = style
    }

    func read() -> TimetableImportResult {
        let pitch = zip(days, days.dropFirst()).map { $1.box.midY - $0.box.midY }.min() ?? 1
        let positions = hours.labels.map(\.position)
        let edges = zip(positions, positions.dropFirst()).map { ($0 + $1) / 2 }
        var byDay: [Int: [TextPiece]] = [:]
        for p in cells.flatMap({ $0.split(at: edges, slack: hours.pitch * 0.12) }) {
            guard let nearest = days.min(by: { abs($0.box.midY - p.box.midY) < abs($1.box.midY - p.box.midY) }),
                  abs(nearest.box.midY - p.box.midY) < pitch * 0.75 else { continue }
            byDay[nearest.day, default: []].append(p)
        }
        let blocks = byDay.mapValues { $0.inBlocks() }
        let votes = CodeVotes(blocks: blocks.values.flatMap { $0 })
        var classes: [ImportedClass] = []
        for (day, dayBlocks) in blocks {
            for var c in dayBlocks.flatMap({ BlockReader.read($0, style: style, votes: votes, columnWidth: hours.pitch) }) where !c.name.isEmpty {
                if c.start == nil {
                    guard let nearest = hours.labels.min(by: { distance($0, c.box) < distance($1, c.box) }) else { continue }
                    c.start = nearest.start
                    c.end = nearest.end
                    if !hours.hasEnds || distance(nearest, c.box) > hours.pitch * 0.4 { c.notes.append(.timeFromPosition) }
                }
                classes.append(c.imported(days: [day]))
            }
        }
        return TimetableImportResult(classes: TimetableImport.merged(classes))
    }

    /// Labels and cells line up by their middles or by their left edges.
    private func distance(_ label: HourAxis.Label, _ box: TextBox) -> Double {
        min(abs(label.position - box.midX), abs(label.leading - box.minX))
    }
}
