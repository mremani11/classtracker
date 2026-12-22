import Foundation

/// What the codes on one picture are. "SCI 101" can name a class or a room; on its own nobody can tell, but
/// the whole picture often can: "SCI 101" under both "Biology" and "Maths" is a room.
struct CodeRoles: Sendable, Equatable {
    /// Prefixes of rooms. Their codes never name a class.
    var rooms: Set<String> = []
    /// The rooms we aren't sure of: a title came first, but nothing else shows that they are rooms.
    var guessed: Set<String> = []
    /// Prefixes that are taken for courses, but could be rooms: worth a look.
    var doubtful: Set<String> = []

    init() {}

    init(_ pieces: [TextPiece], isGrid: Bool) {
        let blocks = pieces.inBlocks(), rows = pieces.inRows()
        /// Per prefix: how often a title came first, how often the code, and the titles of each code.
        var titleFirst: [String: Int] = [:], codeFirst: [String: Int] = [:], alone: Set<String> = []
        var titles: [String: Set<String>] = [:], fits: Set<String> = []
        for piece in pieces {
            for code in CourseText.codes(in: piece.text) {
                let before = piece.text.slice(NSRange(location: 0, length: code.range.location))
                let after = piece.text.slice(NSRange(location: code.range.upperBound, length: (piece.text as NSString).length - code.range.upperBound))
                func isPiece(_ p: TextPiece) -> Bool { p.box == piece.box }
                // What stands before and after it in its cell; in a list also beside it and on the rows around it.
                var earlier = [before], later = [after]
                if let block = blocks.first(where: { $0.contains(where: isPiece) }), let i = block.firstIndex(where: isPiece) {
                    earlier += block[..<i].reversed().prefix(3).map(\.text)
                    later += block[(i + 1)...].prefix(3).map(\.text)
                }
                if !isGrid, let r = rows.firstIndex(where: { $0.contains(where: isPiece) }), let i = rows[r].firstIndex(where: isPiece) {
                    earlier += rows[r][..<i].reversed().map(\.text)
                    later += rows[r][(i + 1)...].map(\.text)
                    if rows[r].count == 1, r > 0, piece.box.minY - rows[r - 1].bounds.maxY < piece.box.height * 1.6 { earlier += rows[r - 1].map(\.text) }
                }
                if let title = earlier.lazy.compactMap(Self.title).first {
                    titleFirst[code.prefix, default: 0] += 1
                    titles[code.name, default: []].insert(TimetableImport.nameKey(title))
                    if Self.isShort(code.prefix, for: title) { fits.insert(code.prefix) }
                } else if let title = later.lazy.compactMap(Self.title).first {
                    codeFirst[code.prefix, default: 0] += 1
                    titles[code.name, default: []].insert(TimetableImport.nameKey(title))
                    if Self.isShort(code.prefix, for: title) { fits.insert(code.prefix) }
                } else {
                    alone.insert(code.prefix)
                }
            }
        }
        let prefixes = Set(titleFirst.keys).union(codeFirst.keys).union(alone)
        let namesClasses = prefixes.contains { CourseText.isSubject($0) || fits.contains($0) }
        for p in prefixes where !fits.contains(p) {
            let hasSeveral = titles.contains { $0.value.count > 1 && $0.key.uppercased().hasPrefix(p + " ") }
            let first = titleFirst[p, default: 0], last = codeFirst[p, default: 0]
            if hasSeveral && first > 0 || (!namesClasses && !alone.contains(p) && first > 0 && first >= last) {
                rooms.insert(p)
                if !hasSeveral { guessed.insert(p) }
            } else if hasSeveral || (first > 0 && !alone.contains(p)) || (!CourseText.isSubject(p) && last > 0) {
                doubtful.insert(p)
            }
        }
    }

    /// The room, when we should say that we took it for one.
    func doubt(_ room: String?) -> String? {
        guard !guessed.isEmpty, let room, CourseText.allCodes(in: room).contains(where: { guessed.contains($0.prefix) }) else { return nil }
        return room
    }

    /// Words that could be the name of a class, without times, days, codes and people.
    private static func title(_ text: String) -> String? {
        guard DayText.heading(text) == nil else { return nil }
        let spans = ClockText.spans(in: text, joinNeighbours: false).map(\.range)
        let bare = text.blanking(spans + CourseText.codes(in: text).map(\.range))
        let words = CourseText.withoutSection(bare.blanking(DayText.days(in: bare, allowCodes: true).ranges))
        guard !CourseText.isNoise(CourseText.withoutComponent(words)), CourseText.room(in: words) == nil, CourseText.weekNote(words) == nil,
              !CourseText.isCancelled(words) else { return nil }
        return words
    }

    /// "BIO" for "Introduction to Biology", "CS" for "Computer Science".
    private static func isShort(_ prefix: String, for title: String) -> Bool {
        let words = title.uppercased().split { !$0.isLetter }.map(String.init)
        let start = String(prefix.prefix(3))
        return words.contains { $0.hasPrefix(start) } || String(words.compactMap(\.first)).contains(prefix)
    }

    /// The pieces with the rooms cut out of lines like "Biology SCI 101" or "Biology Room 12", so each is a
    /// text of its own.
    func cuttingOutRooms(_ pieces: [TextPiece]) -> [TextPiece] { pieces.flatMap(cut) }

    private func cut(_ piece: TextPiece) -> [TextPiece] {
        guard let range = CourseText.allCodes(in: piece.text).first(where: { rooms.contains($0.prefix) })?.range
                ?? CourseText.numberedRoom(in: piece.text) else { return [piece] }
        // The words the room covers.
        var at = 0, first: Int?, last = 0
        for (i, word) in piece.words.enumerated() {
            let end = at + (word.text as NSString).length
            if end > range.location, at < range.upperBound {
                first = first ?? i
                last = i
            }
            at = end + 1
        }
        guard let first else { return [piece] }
        var out: [TextPiece] = [], middle = piece
        if last + 1 < piece.words.count {
            let (head, tail) = middle.split(before: last + 1)
            out += cut(tail)
            middle = head
        }
        if first > 0 {
            let (head, room) = middle.split(before: first)
            out.append(head)
            middle = room
        }
        return out + [middle]
    }
}
