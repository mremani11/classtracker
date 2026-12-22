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
        /// `text` without times and "cancelled".
        var bare: String
        var days: DayText.Found
        /// The day is one letter ("R"), which could also be a section.
        var isDayLetter: Bool
        var isCancelled: Bool
        /// A day heading was probably missed right above it, so the last one doesn't count any more.
        var startsUnknownDay = false
        var codes: [CourseText.Code]
        var hardToRead: Bool

        /// - Parameter sections: the place of a "Section" column, whose letters aren't days.
        init(_ all: [TextPiece], sections: TextBox?) {
            let pieces = all.filter { p in
                guard let sections, p.box.minY > sections.maxY, p.box.overlapX(sections) > 0.3 else { return true }
                return (p.text as NSString).length > 3
            }
            self.pieces = pieces.isEmpty ? all : pieces
            box = all.bounds
            text = self.pieces.map(\.text).joined(separator: "   ")
            heading = DayText.heading(text)
            spans = ClockText.spans(in: text, joinNeighbours: true)
            isCancelled = CourseText.isCancelled(text)
            bare = CourseText.blankingCancelled(text.blanking(spans.map(\.range)))
            codes = CourseText.codes(in: bare)
            hardToRead = pieces.contains { $0.confidence < 0.4 }
            days = Self.days(in: bare.blanking(codes.map(\.range)), spans, pieces)
            days.isAlone = !codes.isEmpty ? false
                : bare.blanking(days.ranges).allSatisfy { $0.isWhitespace || $0.isPunctuation }
            isDayLetter = days.isOneLetter
        }

        /// "midterm", "office hours": the row isn't about the class itself.
        var activity: String? { CourseText.activity(in: bare) }

        private static func days(in text: String, _ spans: [ClockText.Span], _ pieces: [TextPiece]) -> DayText.Found {
            let found = DayText.days(in: text, allowCodes: !spans.isEmpty || text.trimmingCharacters(in: .whitespaces).count < 12)
            if !found.days.isEmpty || found.unsure { return found }
            // "Lab R 2:30": the word right before the time, but not "Sec R 2:30".
            guard let first = spans.first else { return found }
            let text = DayText.withoutLabelLetters(text)
            return DayText.codes(before: first.range.location, in: text) ?? found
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

        /// Cells of a table (a border can be read as "|") and what is in brackets are separate texts.
        private static func parts(_ text: String) -> [String] {
            text.replacingOccurrences(of: #"[()|]"#, with: "   ", options: .regularExpression).components(separatedBy: "   ")
        }

        func isAfterTime(_ code: CourseText.Code) -> Bool { spans.contains { $0.range.upperBound <= code.range.location } }

        /// The row is a course code and nothing else.
        var isOnlyCode: Bool { codes.count == 1 && bare.blanking(codes.map(\.range)).tidied.isEmpty }

        /// "Main 4", "Hall 12".
        var isPlaceLike: Bool { CourseText.isPlaceLike(bare) }

        /// A code before the days and times names the class; one after them is usually the room.
        var leadingCodes: [CourseText.Code] {
            let cut = ([spans.first?.range.location, days.ranges.first?.location].compactMap { $0 }).min() ?? Int.max
            return codes.filter { $0.range.location < cut }
        }
        var leadingCode: CourseText.Code? { leadingCodes.first }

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
    /// "MWF" or "TTh" is somewhere in the list, so a single "F" is a day too.
    private let usesDayCodes: Bool

    init(_ pieces: [TextPiece], style: ClockStyle) {
        let sections = pieces.first { Self.sectionHeading.matches($0.text) }?.box
        rows = Self.markingUnknownDays(Self.joiningStackedTimes(pieces).inRows().map { Row($0, sections: sections) })
        self.style = style
        let codes = rows.contains { !$0.codes.isEmpty }
        usesCodes = codes
        usesDayCodes = rows.contains { row in
            row.days.ranges.contains { (DayText.decode(row.bare.slice($0))?.count ?? 0) > 1 }
        }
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

    private static let sectionHeading = Pattern(#"^(?:sec|sect|section|group|grp)\.?$"#)

    /// An agenda goes on under the last heading that was recognised, also when the next one wasn't. That
    /// shows: the time goes back, or there is room for a heading while the next one skips a day.
    private static func markingUnknownDays(_ rows: [Row]) -> [Row] {
        let headings = rows.indices.filter { rows[$0].heading != nil }
        guard !headings.isEmpty else { return rows }
        var out = rows
        func gap(above i: Int) -> Double { rows[i].box.minY - rows[i - 1].box.maxY }
        let usualGap = max(rows.indices.dropFirst().map(gap(above:)).min() ?? 1, 1)
        // The room a heading takes, with the space around it.
        let withHeading = headings.filter { $0 > 0 && $0 + 1 < rows.count }.map { rows[$0 + 1].box.minY - rows[$0 - 1].box.maxY }.min()
        for (k, from) in headings.enumerated() {
            let to = k + 1 < headings.count ? headings[k + 1] : rows.count
            let day = rows[from].heading ?? 2
            let skipsADay = k + 1 < headings.count ? ((rows[to].heading ?? day) - day + 7) % 7 > 1 : (2...5).contains(day)
            var last: Int?
            for i in from + 1..<max(to, from + 1) {
                let start = rows[i].spans.first?.start.candidates(literal: true).first
                let goesBack = last.map { last in start.map { $0 + 12 * 60 < last || ($0 < last && $0 >= 8 * 60) } ?? false } ?? false
                let hasRoom = skipsADay && i > from + 1 && withHeading.map { gap(above: i) >= $0 * 0.85 } == true
                    && gap(above: i) > 2 * usualGap
                if goesBack || hasRoom {
                    out[i].startsUnknownDay = true
                    break
                }
                last = start ?? last
            }
        }
        return out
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
        // The codes under each time.
        var under: [[CourseText.Code]] = []
        for row in rows {
            if !row.spans.isEmpty || row.heading != nil { under.append(row.codes) } else if !under.isEmpty { under[under.count - 1] += row.codes }
        }
        let judge = CodeJudge(under.filter { !$0.isEmpty })
        func finish() {
            guard let top = group.first, let span = top.spans.first else { group = []; return }
            let lines = group.flatMap(\.pieces)
            // `bare` has no "cancelled" any more, but the class needs to know.
            let bare = group.map { row in row.bare.blanking(row.days.ranges) + (row.isCancelled ? " cancelled" : "") }
            var c = BlockReader.describe(lines, bare, judge, .infinity)
            BlockReader.apply(span.resolved(style: style), span, to: &c)
            let ownDays = top.days.days.isEmpty || (top.isDayLetter && heading != nil) ? nil : top.days.days
            let days = ownDays ?? heading.map { [$0] } ?? []
            if !c.name.isEmpty || !c.choices.isEmpty || !days.isEmpty {
                if ownDays != nil, top.days.unsure || (top.isDayLetter && !usesDayCodes) { c.notes.append(.checkDays) }
                classes.append(c.imported(days: Set(days)))
            }
            group = []
        }
        for row in rows {
            if row.startsUnknownDay {
                finish()
                heading = nil
            }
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
        return ScreenshotTimetable.result(classes)
    }

    // MARK: Name above or beside the time

    private func readNameFirst() -> TimetableImportResult {
        var classes: [ReadClass] = []
        var days: [[Int]] = []                 // of each class
        var section: (day: Int, sure: Bool)?   // the last day heading
        var weekSection: ImportNote?           // "Week A" above several classes
        var name: (text: String, component: String?, isCode: Bool)?
        /// The codes to choose from when it isn't clear which one is the class.
        var choices: [String] = []
        let groups = self.groups
        let judge = CodeJudge(groups)
        /// The first class has one code above its time: what comes after a time is its room.
        let roomsTrail = Set((groups.first ?? []).map(\.name)).count == 1
        /// Course codes and other lines since the last class.
        var pendingCodes: [(code: CourseText.Code, component: String?)] = []
        var pendingTitles: [String] = []
        var pendingWeeks: ImportNote?
        var pendingCancelled = false
        var pendingRoom: String?
        /// Days that wait for their time.
        var waiting: (found: DayText.Found, row: Row)?
        var unplaced: [CourseText.Code] = []
        var aside: [ImportedClass] = []
        var lastTime: (row: Int, box: TextBox)?
        /// A code beside the name of the coming class that is its room.
        var roomAbove: CourseText.Code?

        func takeName(from row: Row) -> Bool {
            let component = CourseText.component(in: row.bare)
            choices = []
            let lead = row.leadingCodes
            let own = lead.isEmpty && (namesTrail || name == nil && pendingCodes.isEmpty) ? row.codes : lead
            let candidates = pendingCodes.map(\.code) + own
            if !candidates.isEmpty {
                var code = own.first ?? candidates[candidates.count - 1]
                switch judge.pick(candidates) {
                case .none: break
                case .one(let course, _, _): code = course
                case .several(let courses): code = own.first ?? courses[courses.count - 1]
                case .ask(let codes):
                    if own.count > 1 || (own.isEmpty && !roomsTrail) { choices = codes.map(\.name) }
                }
                let others = candidates.filter { $0.name != code.name && !choices.contains($0.name) }
                name = (choices.isEmpty ? code.name : "", component ?? pendingCodes.last(where: { $0.code.name == code.name })?.component, true)
                roomAbove = nil
                giveRoom(others, to: code, before: row, judge)
            } else if !usesCodes, let title = row.titles.first {
                name = (title, component, false)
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
                // "Lab Thursday" in notes: of the class above? In a table of courses it is.
                if !usesCodes, component != nil {
                    pendingTitles = []
                    return false
                }
            }
            pendingCodes = []
            pendingTitles = []
            return true
        }

        /// Another code near a class is a room: of the class above when it's closer to that one, else of the
        /// one that follows. A course that never got a time is listed instead.
        func giveRoom(_ codes: [CourseText.Code], to next: CourseText.Code, before row: Row, _ judge: CodeJudge) {
            guard let first = codes.first else { return }
            func isCourse(_ code: CourseText.Code) -> Bool {
                judge.isKnownCourse(code.prefix) || code.prefix == next.prefix || (CourseText.isSubject(code.prefix) && !judge.isRoom(code.prefix))
            }
            unplaced += codes.filter(isCourse)
            guard !isCourse(first) else { return }
            let at = rows.first { r in r.box.minY <= row.box.minY && r.codes.contains { $0.name == first.name } && (classes.last.map { r.box.minY >= $0.box.minY } ?? true) }
            let nextAt = rows.last { r in r.box.minY <= row.box.minY && r.codes.contains { $0.name == next.name } }
            if let i = classes.indices.last, let at, at.box.minY <= (nextAt?.box.minY ?? 0),
               at.box.minY - classes[i].box.maxY <= (nextAt?.box.minY ?? row.box.minY) - at.box.maxY + 1 {
                if classes[i].room == nil { classes[i].room = first.name } else { unplaced.append(first) }
            } else {
                roomAbove = first
            }
        }

        func add(_ found: DayText.Found, _ span: ClockText.Span?, _ row: Row, sureName: Bool) {
            var c = ReadClass(box: row.box)
            if let name {
                c.name = name.text
                if choices.isEmpty, let component = name.component, CourseText.component(in: name.text) == nil { c.name += " " + component }
                c.hasCode = name.isCode
                c.choices = choices
            }
            if !sureName || CourseText.codes(in: c.name).contains(where: { CourseText.roles.doubtful.contains($0.prefix) }) { c.notes.append(.checkName) }
            if row.hardToRead { c.notes.append(.hardToRead) }
            if row.isCancelled || pendingCancelled { c.notes.append(.cancelled) }
            if row.spans.count < 2, CourseText.hasDates(row.text) || CourseText.isOnADate(row.bare) { c.notes.append(.ownDates) }
            if CourseText.isDoubtful(c.name) { c.notes.append(.maybeNotAClass) }
            c.weeks = CourseText.weekNote(row.bare) ?? pendingWeeks ?? weekSection
            c.room = row.room ?? row.codes.dropFirst().first.map(\.name) ?? pendingRoom
            pendingWeeks = nil
            pendingCancelled = false
            pendingRoom = nil
            if row.room == nil, let other = row.codes.first, name?.isCode == true, other.name != name?.text { c.room = other.name }
            if let room = c.room, c.name.hasPrefix(room) || c.choices.contains(room) { c.room = nil }
            if let above = roomAbove, c.room == nil {
                c.room = above.name
                if !judge.isRoom(above.prefix) || !judge.isKnownRoom(above.prefix) { c.notes.append(.tookAsRoom(above.name)) }
            }
            BlockReader.apply(span?.resolved(style: style), span, to: &c)
            if let room = CourseText.roles.doubt(c.room) { c.notes.append(.tookAsRoom(room)) }
            var d = found.days
            // Under "Monday", the "F" in "BIO 201 F 9:00" is a section.
            if d.isEmpty || (found.isOneLetter && section?.sure == true), let section {
                d = [section.day]
                if !section.sure { c.notes.append(.checkDays) }
            } else if found.unsure || (found.isOneLetter && !usesDayCodes) {
                c.notes.append(.checkDays)
            }
            guard !c.name.isEmpty || !c.choices.isEmpty || !d.isEmpty else { return }
            classes.append(c)
            days.append(d)
        }

        /// Days whose time never came.
        func flushWaiting() {
            guard let w = waiting else { return }
            waiting = nil
            add(w.found, nil, w.row, sureName: true)
        }

        /// An exam or office hours: left out, with the name of the course it's about.
        func leaveOut(_ activity: String, _ row: Row, _ span: ClockText.Span?, _ ownDays: [Int]) {
            guard let span else { return }
            var c = ReadClass(box: row.box)
            let course = row.leadingCode?.name ?? pendingCodes.last?.code.name ?? (usesCodes ? name?.text : nil)
            c.name = course.map { $0 + " " + activity } ?? row.titles.first ?? activity
            c.hasCode = true
            c.notes = [.notAClass]
            c.room = row.room
            BlockReader.apply(span.resolved(style: style), span, to: &c)
            aside.append(c.imported(days: Set(ownDays.isEmpty ? section.map { [$0.day] } ?? [] : ownDays)))
        }

        for (index, row) in rows.enumerated() {
            if row.startsUnknownDay { section = nil }
            if let day = row.heading {
                // Under a name that waits for its time it's that class's day; else it's a heading.
                let onCard = !pendingCodes.isEmpty || !pendingTitles.isEmpty
                // A title further above is that of the page.
                let isUnderName = index > 0 && row.box.minY - rows[index - 1].box.maxY < row.box.height * 0.8
                section = (day, !onCard || (section == nil && classes.isEmpty && !isUnderName))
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
            if let activity = row.activity {
                // "Final exam: Dec 14" without a time says nothing about the class.
                leaveOut(activity, row, row.spans.first, row.days.days)
                continue
            }
            guard row.isMeeting else {
                let isNext = classes.last.map { row.box.minY - $0.box.maxY < row.box.height * 1.5 } ?? false
                let hasPending = !pendingCodes.isEmpty || !pendingTitles.isEmpty || !row.codes.isEmpty
                if row.isCancelled, !CourseText.isStatusList(row.text) {
                    if hasPending { pendingCancelled = true } else if isNext, let i = classes.indices.last { classes[i].notes.append(.cancelled) }
                }
                if CourseText.hasDates(row.text), isNext, !hasPending, let i = classes.indices.last { classes[i].notes.append(.ownDates) }
                if namesInline, waiting == nil, let i = classes.indices.last, row.isOnlyCode || !usesCodes || row.isPlaceLike,
                   row.box.minY - classes[i].box.maxY < row.box.height * 1.5 {
                    classes[i].room = classes[i].room ?? row.room ?? row.codes.first?.name ?? row.bare.tidied
                } else if let code = row.codes.first {
                    flushWaiting()
                    pendingCodes.append((code, CourseText.component(in: row.bare)))
                } else if let room = row.room {
                    if pendingCodes.isEmpty, pendingTitles.isEmpty, let i = classes.indices.last {
                        classes[i].room = classes[i].room ?? room
                    } else {
                        pendingRoom = room
                    }
                } else if !usesCodes, let title = row.titles.first, waiting == nil {
                    pendingTitles.append(title)
                }
                if let weeks = CourseText.weekNote(row.bare) {
                    if hasPending {
                        pendingWeeks = weeks
                    } else if isNext, let i = classes.indices.last {
                        classes[i].weeks = weeks
                    } else if weeks == .everyOtherWeek {
                        // A heading for what follows. "Week 3" on its own only says where we are in the term.
                        weekSection = weeks
                    }
                }
                continue
            }

            if row.spans.isEmpty {
                // Only days: their time comes next, or it belongs to the class above.
                if !row.codes.isEmpty || !pendingCodes.isEmpty || !pendingTitles.isEmpty || classes.isEmpty || (!usesCodes && !row.titles.isEmpty)
                    || CourseText.component(in: row.bare) != nil {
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

            // A new course can't use the days that waited for the one before it, and days of its own say that
            // this is something else.
            if waiting != nil, let code = row.leadingCode, code.name != name?.text { flushWaiting() }
            if waiting != nil, !row.days.days.isEmpty || (!usesCodes && row.leadingTitle != nil) { flushWaiting() }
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
                    if from > 0, CourseText.isOnADate(part) {
                        // The column with the date of the exam.
                        leaveOut("exam", row, span, found.days)
                        from = span.range.upperBound
                        continue
                    }
                    if found.days.isEmpty {
                        found = row.days.days.isEmpty ? waiting?.found ?? row.days : row.days
                        if from > 0 { found.unsure = true }
                    }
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
            // Any text with a time ("See you at 5:00 PM") isn't a class. With a start and an end it may well be.
            guard c.hasCode || !d.isEmpty || (c.start != nil && c.end != nil) else { return nil }
            return c.imported(days: Set(d))
        }
        return ScreenshotTimetable.result(imported + aside, unplaced: unplaced.map(\.name))
    }

    /// The codes that stand together above or beside each time.
    private var groups: [[CourseText.Code]] {
        var out: [[CourseText.Code]] = [], pending: [CourseText.Code] = []
        for row in rows where row.activity == nil {
            if row.isMeeting {
                let lead = row.leadingCodes
                let group = pending + (lead.isEmpty && namesTrail ? row.codes : lead)
                if !group.isEmpty { out.append(group) }
                pending = []
            } else {
                pending += row.codes
            }
        }
        return out
    }

    private func leadsWithDay(_ row: Row) -> Bool {
        guard let range = row.days.ranges.first else { return false }
        return row.text.slice(NSRange(location: 0, length: range.location)).allSatisfy(\.isWhitespace)
            && row.days.ranges.count == 1 && range.length > 2
    }
}
