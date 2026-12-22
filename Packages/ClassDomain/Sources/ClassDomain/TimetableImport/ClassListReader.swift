import Foundation

/// Reads a timetable that isn't a grid: a registration table, one line per class, cards, or an agenda
/// with day headings.
///
/// It goes down the rows and remembers the last course and day it saw. A class is made when a time comes
/// up; a day or a time that never comes is left empty, not filled in from another class.
struct ClassList {
    /// What one row says.
    private struct Row {
        var pieces: [TextPiece]
        var box: TextBox
        /// The whole row is a day ("Tuesday, January 12").
        var heading: Int?
        var spans: [ClockText.Span]
        var text: String
        /// `text` without times.
        var bare: String
        var days: DayText.Found
        var codes: [CourseText.Code]
        var hardToRead: Bool

        init(_ pieces: [TextPiece]) {
            self.pieces = pieces
            box = pieces.bounds
            text = pieces.map(\.text).joined(separator: "   ")
            heading = DayText.heading(text)
            spans = ClockText.spans(in: text, joinNeighbours: true)
            bare = text.blanking(spans.map(\.range))
            codes = CourseText.codes(in: bare)
            hardToRead = pieces.contains { $0.confidence < 0.4 }
            days = Self.days(in: bare.blanking(codes.map(\.range)), spans, pieces)
        }

        private static func days(in text: String, _ spans: [ClockText.Span], _ pieces: [TextPiece]) -> DayText.Found {
            let found = DayText.days(in: text, allowCodes: !spans.isEmpty || text.trimmingCharacters(in: .whitespaces).count < 12)
            if !found.days.isEmpty { return found }
            // "Lab R 2:30": the word right before the time.
            guard let first = spans.first else { return found }
            let before = text.slice(NSRange(location: 0, length: first.range.location)).split(whereSeparator: \.isWhitespace)
            guard let word = before.last, let days = DayText.decode(String(word)) else { return found }
            let range = (text as NSString).range(of: String(word), options: .backwards,
                                                 range: NSRange(location: 0, length: first.range.location))
            return DayText.Found(days: DayText.mondayFirst(days), ranges: [range])
        }

        var isMeeting: Bool { !spans.isEmpty || !days.days.isEmpty }

        /// Words that could be a class name: no course code, day, time, section number, room or person.
        /// The part before the day or time first.
        var titles: [String] {
            let cut = ([spans.first?.range.location, days.ranges.first?.location].compactMap { $0 }).min() ?? (text as NSString).length
            let clean = bare.blanking(codes.map(\.range) + days.ranges)
            let before = clean.slice(NSRange(location: 0, length: cut))
            let after = clean.slice(NSRange(location: cut, length: (clean as NSString).length - cut))
            return [before, after].flatMap(Self.parts)
                .map(CourseText.withoutSection)
                .filter { !CourseText.isNoise(CourseText.withoutComponent($0)) && CourseText.room(in: $0) == nil }
        }

        /// Cells of a table, and what is in brackets, are separate texts.
        private static func parts(_ text: String) -> [String] {
            text.replacingOccurrences(of: "(", with: "   ").replacingOccurrences(of: ")", with: "   ").components(separatedBy: "   ")
        }

        func isAfterTime(_ code: CourseText.Code) -> Bool { spans.contains { $0.range.upperBound <= code.range.location } }

        /// The row is a course code and nothing else.
        var isOnlyCode: Bool { codes.count == 1 && bare.blanking(codes.map(\.range)).tidied.isEmpty }

        /// "Main 4", "Hall 12".
        var isPlaceLike: Bool { Self.placeLike.matches(bare.tidied) }
        private static let placeLike = Pattern(#"^[A-Z][A-Za-z.]+(?: [A-Z][A-Za-z.]+)? \d{1,4}[A-Z]?$"#, caseInsensitive: false)

        /// A code before the days and times names the class; one after them is usually the room.
        var leadingCode: CourseText.Code? {
            let cut = ([spans.first?.range.location, days.ranges.first?.location].compactMap { $0 }).min() ?? Int.max
            return codes.first { $0.range.location < cut }
        }

        /// Words before the days and times that say more than "Lab" or "LEC 001".
        var leadingTitle: String? {
            let cut = ([spans.first?.range.location, days.ranges.first?.location].compactMap { $0 }).min() ?? 0
            return Self.parts(bare.slice(NSRange(location: 0, length: cut)))
                .map(CourseText.withoutSection)
                .first { text in
                    let rest = CourseText.withoutComponent(text)
                    return !CourseText.isNoise(rest) && CourseText.room(in: rest) == nil
                }
        }

        var room: String? {
            Self.parts(bare.blanking(codes.map(\.range) + days.ranges)).compactMap(CourseText.room).first
        }
    }

    private let rows: [Row]
    private let style: ClockStyle
    /// Class names are course codes; other text is titles, teachers and buildings.
    private let usesCodes: Bool
    /// The name is on the row with the time, so a row with only "SCI 101" is a room.
    private let namesInline: Bool

    init(_ pieces: [TextPiece], style: ClockStyle) {
        rows = Self.joiningStackedTimes(pieces).inRows().map(Row.init)
        self.style = style
        let codes = rows.contains { !$0.codes.isEmpty }
        usesCodes = codes
        namesInline = rows.contains { row in
            !row.spans.isEmpty && (codes ? row.leadingCode != nil || row.codes.first.map { row.isAfterTime($0) } == true : !row.titles.isEmpty)
        } && !rows.contains { row in
            // A registration table: a course above, its meetings under it.
            !row.spans.isEmpty && row.leadingCode == nil && CourseText.isSectionOnly(row.bare)
        }
    }

    /// "9:00 AM" right above "9:50 AM", further from the next times: a start and an end, as in calendar
    /// apps, where they don't line up with the name beside them.
    private static func joiningStackedTimes(_ pieces: [TextPiece]) -> [TextPiece] {
        let isTime = pieces.map { p in
            ClockText.spans(in: p.text, joinNeighbours: false).first.map { $0.end == nil && $0.range.length >= (p.text as NSString).length } ?? false
        }
        let times = pieces.indices.filter { isTime[$0] }
        /// The nearest time under (or above) this one, and how far it is.
        func neighbour(_ i: Int, below: Bool) -> (index: Int, gap: Double)? {
            times.filter { $0 != i && pieces[$0].box.overlapX(pieces[i].box) > 0.5 }
                .map { ($0, below ? pieces[$0].box.minY - pieces[i].box.maxY : pieces[i].box.minY - pieces[$0].box.maxY) }
                .filter { $0.1 > -0.3 * pieces[i].box.height }
                .min { $0.1 < $1.1 }
        }
        var used: Set<Int> = [], out: [TextPiece] = []
        for i in times.sorted(by: { pieces[$0].box.minY < pieces[$1].box.minY }) where !used.contains(i) {
            guard let next = neighbour(i, below: true), !used.contains(next.index), next.gap < pieces[i].box.height * 1.2,
                  // Start and end in columns of their own: not stacked.
                  !times.contains(where: { $0 != i && pieces[$0].box.overlapY(pieces[i].box) > 0.6 && pieces[$0].box.overlapX(pieces[i].box) == 0 }),
                  neighbour(next.index, below: true).map({ next.gap < $0.gap * 0.6 }) ?? true,
                  neighbour(i, below: false).map({ next.gap < $0.gap * 0.6 }) ?? true else { continue }
            used.formUnion([i, next.index])
            out.append(TextPiece(stacking: pieces[i], over: pieces[next.index]))
        }
        return out + pieces.indices.filter { !used.contains($0) }.map { pieces[$0] }
    }

    func read() -> TimetableImportResult {
        nameComesAfter ? readTimeFirst() : readNameFirst()
    }

    /// "9:00 - 9:50" on one row and the name under it, from the first class on.
    private var nameComesAfter: Bool {
        guard let first = rows.firstIndex(where: { !$0.spans.isEmpty }) else { return false }
        let hasName: (Row) -> Bool = { usesCodes ? !$0.codes.isEmpty : !$0.titles.isEmpty }
        return !rows[...first].contains(where: hasName) && rows.indices.contains(first + 1) && hasName(rows[first + 1])
    }

    /// "MWF 9:00 - 9:50  BIO 201": the name after the time, on the same row.
    private var namesTrail: Bool {
        guard let first = rows.firstIndex(where: { !$0.codes.isEmpty }) else { return false }
        return rows[first].isMeeting && rows[first].leadingCode == nil
    }

    // MARK: Time above the name

    private func readTimeFirst() -> TimetableImportResult {
        var classes: [ImportedClass] = []
        var heading: Int?
        var group: [Row] = []
        let votes = CodeVotes(blocks: rows.filter { $0.spans.isEmpty }.map(\.pieces))
        func finish() {
            guard let top = group.first, let span = top.spans.first else { group = []; return }
            let lines = group.flatMap(\.pieces)
            let bare = group.map { row in row.bare.blanking(row.days.ranges) }
            var c = BlockReader.describe(lines, bare, votes, .infinity)
            BlockReader.apply(span.resolved(style: style), span, to: &c)
            let days = top.days.days.isEmpty ? heading.map { [$0] } ?? [] : top.days.days
            if !c.name.isEmpty || !days.isEmpty {
                if top.days.unsure { c.notes.append(.checkDays) }
                classes.append(c.imported(days: Set(days)))
            }
            group = []
        }
        for row in rows {
            if let day = row.heading {
                finish()
                heading = day
            } else if !row.spans.isEmpty {
                finish()
                group = [row]
            } else if !group.isEmpty {
                group.append(row)
            }
        }
        finish()
        return result(classes, unplaced: [])
    }

    // MARK: Name above or beside the time

    private func readNameFirst() -> TimetableImportResult {
        var classes: [ReadClass] = []
        var days: [[Int]] = []                 // of each class
        var section: (day: Int, sure: Bool)?   // the last day heading
        var name: (text: String, component: String?, isCode: Bool)?
        /// Course codes and other lines since the last class.
        var pendingCodes: [(code: CourseText.Code, component: String?)] = []
        var pendingTitles: [String] = []
        var pendingEveryOther = false
        /// Days that wait for their time.
        var waiting: (found: DayText.Found, row: Row)?
        var unplaced: [CourseText.Code] = []
        var lastTime: (row: Int, box: TextBox)?

        func takeName(from row: Row) -> Bool {
            let component = CourseText.component(in: row.bare)
            if let code = row.leadingCode ?? (namesTrail || name == nil && pendingCodes.isEmpty ? row.codes.first : nil) {
                name = (code.name, component ?? pendingCodes.last(where: { $0.code.name == code.name })?.component, true)
                giveRoom(from: pendingCodes.map(\.code), to: code)
            } else if !usesCodes, let title = row.titles.first {
                name = (title, component, false)
            } else if let last = pendingCodes.last {
                name = (last.code.name, component ?? last.component, true)
                giveRoom(from: pendingCodes.dropLast().map(\.code), to: last.code)
            } else if !usesCodes, let title = pendingTitles.first {
                name = (title, component, false)
                pendingCodes = []
                defer { pendingTitles = [] }
                return pendingTitles.count == 1
            } else if usesCodes, let title = row.leadingTitle {
                // "Bio lab Thu 2:30" among courses with codes: use its own words, not the course above.
                name = (title, component, false)
                pendingTitles = []
                return false
            } else if let same = name {
                name = (same.text, component, same.isCode)
            }
            pendingCodes = []
            pendingTitles = []
            return true
        }

        /// A code left over between two classes is the room of the class above.
        func giveRoom(from codes: [CourseText.Code], to next: CourseText.Code) {
            guard let first = codes.first, first.prefix != next.prefix else { return }
            if let i = classes.indices.last, classes[i].room == nil {
                classes[i].room = first.name
            } else {
                unplaced.append(first)
            }
        }

        func add(_ found: DayText.Found, _ span: ClockText.Span?, _ row: Row, sureName: Bool) {
            var c = ReadClass(box: row.box)
            if let name {
                c.name = name.text
                if let component = name.component, CourseText.component(in: name.text) == nil { c.name += " " + component }
                c.hasCode = name.isCode
            }
            if !sureName { c.notes.append(.checkName) }
            if row.hardToRead { c.notes.append(.hardToRead) }
            if found.unsure { c.notes.append(.checkDays) }
            c.everyOtherWeek = pendingEveryOther || CourseText.isEveryOtherWeek(row.bare)
            pendingEveryOther = false
            c.room = row.room ?? row.codes.dropFirst().first.map(\.name)
            if row.room == nil, let other = row.codes.first, name?.isCode == true, other.name != name?.text { c.room = other.name }
            if let room = c.room, c.name.hasPrefix(room) { c.room = nil }
            BlockReader.apply(span?.resolved(style: style), span, to: &c)
            var d = found.days
            if d.isEmpty, let section {
                d = [section.day]
                if !section.sure { c.notes.append(.checkDays) }
            }
            guard !c.name.isEmpty || !d.isEmpty else { return }
            classes.append(c)
            days.append(d)
        }

        /// Days whose time never came.
        func flushWaiting() {
            guard let w = waiting else { return }
            waiting = nil
            add(w.found, nil, w.row, sureName: true)
        }

        for (index, row) in rows.enumerated() {
            if let day = row.heading {
                // Under a name that waits for its time it's that class's day; else it's a heading.
                let onCard = !pendingCodes.isEmpty || !pendingTitles.isEmpty
                section = (day, !onCard || section == nil && classes.isEmpty)
                if onCard { waiting = (row.days, row) }
                continue
            }
            // The end time under the start time.
            if row.spans.count == 1, row.spans[0].end == nil, let last = lastTime, last.row == index - 1, row.days.days.isEmpty,
               let i = classes.indices.last, classes[i].end == nil, let start = classes[i].start,
               let piece = row.pieces.first(where: { !ClockText.spans(in: $0.text, joinNeighbours: false).isEmpty }),
               piece.box.overlapX(last.box) > 0.5, piece.box.minY - last.box.maxY < 1.2 * piece.box.height,
               let end = row.spans[0].start.candidates(literal: false).filter({ ClockText.plausibleMinutes.contains($0 - start) }).min() {
                classes[i].end = end
                classes[i].room = classes[i].room ?? row.room ?? row.codes.first?.name
                lastTime = nil
                continue
            }
            guard row.isMeeting else {
                if namesInline, waiting == nil, let i = classes.indices.last, row.isOnlyCode || !usesCodes || row.isPlaceLike,
                   row.box.minY - classes[i].box.maxY < row.box.height * 1.5 {
                    classes[i].room = classes[i].room ?? row.room ?? row.codes.first?.name ?? row.bare.tidied
                } else if let code = row.codes.first {
                    flushWaiting()
                    pendingCodes.append((code, CourseText.component(in: row.bare)))
                } else if let room = row.room {
                    if pendingCodes.isEmpty, pendingTitles.isEmpty, let i = classes.indices.last {
                        classes[i].room = classes[i].room ?? room
                    }
                } else if !usesCodes, let title = row.titles.first, waiting == nil {
                    pendingTitles.append(title)
                }
                if CourseText.isEveryOtherWeek(row.bare) {
                    if pendingCodes.isEmpty, pendingTitles.isEmpty, let i = classes.indices.last { classes[i].everyOtherWeek = true }
                    else { pendingEveryOther = true }
                }
                continue
            }

            if row.spans.isEmpty {
                // Only days: their time comes next, or it belongs to the class above.
                if !row.codes.isEmpty || !pendingCodes.isEmpty || !pendingTitles.isEmpty || classes.isEmpty || (!usesCodes && !row.titles.isEmpty) {
                    flushWaiting()
                    _ = takeName(from: row)
                    waiting = (row.days, row)
                } else if var w = waiting {
                    w.found.days = DayText.mondayFirst(w.found.days + row.days.days)
                    waiting = w
                } else {
                    let nextHasOwnTime = rows.indices.contains(index + 1) && !rows[index + 1].spans.isEmpty && rows[index + 1].days.days.isEmpty
                        && rows[index + 1].codes.isEmpty
                    if nextHasOwnTime {
                        waiting = (row.days, row)
                    } else if let i = classes.indices.last {
                        days[i] = DayText.mondayFirst(days[i] + row.days.days)
                        classes[i].notes.append(.checkDays)
                    }
                }
                continue
            }

            // A new course can't use the days that waited for the one before it.
            if waiting != nil, let code = row.leadingCode, code.name != name?.text { flushWaiting() }
            let sure = waiting != nil && row.leadingCode == nil && pendingCodes.isEmpty && pendingTitles.isEmpty ? true : takeName(from: row)
            // "Monday 9:00 BIO 201", then "11:00 CHEM 110": probably still Monday, but say so.
            if row.days.days.count == 1, let first = row.pieces.first, DayText.heading(first.text) != nil || leadsWithDay(row) {
                section = (row.days.days[0], false)
            }
            if row.spans.count == 1 {
                let found = row.days.days.isEmpty ? waiting?.found ?? row.days : row.days
                waiting = nil
                add(found, row.spans[0], row, sureName: sure)
            } else {
                // "Mon 9:00 - 9:50, Thu 14:30 - 15:20": each time with the days before it.
                var from = 0
                for span in row.spans {
                    let part = row.bare.slice(NSRange(location: from, length: span.range.location - from))
                    var found = DayText.days(in: part, allowCodes: true)
                    if found.days.isEmpty { found = row.days.days.isEmpty ? waiting?.found ?? row.days : row.days }
                    add(found, span, row, sureName: sure)
                    from = span.range.upperBound
                }
                waiting = nil
            }
            if let piece = row.pieces.last(where: { !ClockText.spans(in: $0.text, joinNeighbours: false).isEmpty }) {
                lastTime = (index, piece.box)
            }
        }
        flushWaiting()

        // Codes after the last class: its room when right under it, else a course we couldn't place.
        if let i = classes.indices.last, let first = pendingCodes.first, classes[i].room == nil, pendingCodes.count == 1,
           let row = rows.first(where: { $0.codes.contains { $0.name == first.code.name } && $0.box.minY > classes[i].box.minY }),
           row.box.minY - classes[i].box.maxY < row.box.height {
            classes[i].room = first.code.name
            classes[i].notes.append(.tookAsRoom(first.code.name))
        } else {
            unplaced += pendingCodes.map(\.code)
        }
        let imported = zip(classes, days).compactMap { c, d -> ImportedClass? in
            // Any text with a time ("See you at 5:00 PM") isn't a class.
            guard c.hasCode || !d.isEmpty else { return nil }
            return c.imported(days: Set(d))
        }
        return result(imported, unplaced: unplaced.map(\.name))
    }

    private func leadsWithDay(_ row: Row) -> Bool {
        guard let range = row.days.ranges.first else { return false }
        return row.text.slice(NSRange(location: 0, length: range.location)).allSatisfy(\.isWhitespace)
            && row.days.ranges.count == 1 && range.length > 2
    }

    private func result(_ classes: [ImportedClass], unplaced: [String]) -> TimetableImportResult {
        let merged = TimetableImport.merged(classes)
        let used = Set((merged.map(\.name) + merged.compactMap(\.room)).flatMap { CourseText.codes(in: $0) }.map(\.name))
        var left: [String] = []
        for name in unplaced where !used.contains(name) && !left.contains(name) { left.append(name) }
        return TimetableImportResult(classes: merged, unplaced: left)
    }
}
