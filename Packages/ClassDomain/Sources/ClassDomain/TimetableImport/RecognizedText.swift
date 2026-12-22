import Foundation

/// Where text sits in a picture: any unit, y grows downwards.
public struct TextBox: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var minX: Double { x }
    var maxX: Double { x + width }
    var midX: Double { x + width / 2 }
    var minY: Double { y }
    var maxY: Double { y + height }
    var midY: Double { y + height / 2 }

    func union(_ o: TextBox) -> TextBox {
        let left = min(minX, o.minX), top = min(minY, o.minY)
        return TextBox(x: left, y: top, width: max(maxX, o.maxX) - left, height: max(maxY, o.maxY) - top)
    }

    /// How much of the narrower one is under or above the other, 0…1.
    func overlapX(_ o: TextBox) -> Double {
        let shared = min(maxX, o.maxX) - max(minX, o.minX)
        return max(0, shared) / max(min(width, o.width), 0.001)
    }

    func overlapY(_ o: TextBox) -> Double {
        let shared = min(maxY, o.maxY) - max(minY, o.minY)
        return max(0, shared) / max(min(height, o.height), 0.001)
    }
}

public struct RecognizedWord: Sendable, Hashable {
    public var text: String
    public var box: TextBox

    public init(text: String, box: TextBox) {
        self.text = text
        self.box = box
    }
}

/// One line of recognised text. `words` are optional but help when the recogniser read two columns as
/// one line; without them the words are assumed to be evenly spread.
public struct RecognizedLine: Sendable, Hashable {
    public var text: String
    public var box: TextBox
    /// 0…1.
    public var confidence: Double
    public var words: [RecognizedWord]

    public init(text: String, box: TextBox, confidence: Double = 1, words: [RecognizedWord] = []) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.words = words
    }
}

/// A line, or a part of one, while the timetable is taken apart.
struct TextPiece: Sendable {
    var words: [RecognizedWord]
    var box: TextBox
    var confidence: Double

    var text: String { words.map(\.text).joined(separator: " ") }

    init?(_ line: RecognizedLine) {
        let parts = line.text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !parts.isEmpty, line.box.width > 0, line.box.height > 0 else { return nil }
        box = line.box
        confidence = line.confidence
        if line.words.map(\.text) == parts {
            words = line.words
        } else {
            // Evenly spread letters.
            let letter = line.box.width / Double(parts.reduce(parts.count - 1) { $0 + $1.count })
            var x = line.box.x
            words = parts.map { part in
                let width = Double(part.count) * letter
                defer { x += width + letter }
                return RecognizedWord(text: part, box: TextBox(x: x, y: line.box.y, width: width, height: line.box.height))
            }
        }
    }

    /// A start time and the end time (or, without a dash, the length) under it as one text.
    init(stacking top: TextPiece, over bottom: TextPiece, dash: Bool = true) {
        let dashes = dash ? [RecognizedWord(text: "-", box: top.box)] : []
        self.init(words: top.words + dashes + bottom.words, confidence: min(top.confidence, bottom.confidence))
    }

    fileprivate static let dash = Pattern("^[-–—~]$")
    fileprivate static let subject = Pattern("^[A-Z]{2,5}$", caseInsensitive: false)
    fileprivate static let number = Pattern(#"^\d{2,4}[A-Z]?$"#, caseInsensitive: false)

    fileprivate init(joining top: TextPiece, _ bottom: TextPiece) {
        self.init(words: top.words + bottom.words, confidence: min(top.confidence, bottom.confidence))
    }

    private init(words: [RecognizedWord], confidence: Double) {
        self.words = words
        self.confidence = confidence
        box = words.dropFirst().reduce(words[0].box) { $0.union($1.box) }
    }

    /// In two before word `i`.
    func split(before i: Int) -> (TextPiece, TextPiece) {
        (TextPiece(words: Array(words[..<i]), confidence: confidence), TextPiece(words: Array(words[i...]), confidence: confidence))
    }

    /// Cut at column edges it runs over, when the two sides really are two texts: a wide gap, or a course
    /// or time on each side.
    func split(at edges: [Double], slack: Double) -> [TextPiece] {
        for edge in edges where box.minX < edge - slack && box.maxX > edge + slack {
            let cuts = words.indices.dropFirst().sorted { abs(cut($0) - edge) < abs(cut($1) - edge) }
            for i in cuts where abs(cut(i) - edge) < max(slack * 3, box.height * 2) {
                let gap = words[i].box.minX - words[i - 1].box.maxX
                let (left, right) = split(before: i)
                // Never through "10:15 - 10:35".
                if TextPiece.dash.matches(words[i - 1].text) || TextPiece.dash.matches(words[i].text) { continue }
                if gap > box.height * 0.8 || (left.hasContent && right.hasContent) || left.isOnlyTime {
                    return left.split(at: edges, slack: slack) + right.split(at: edges, slack: slack)
                }
            }
        }
        return [self]
    }

    private func cut(_ i: Int) -> Double { (words[i - 1].box.maxX + words[i].box.minX) / 2 }

    /// "10:15 - 10:35", without anything else: the hours beside a cell.
    private var isOnlyTime: Bool {
        let spans = ClockText.spans(in: text, joinNeighbours: false)
        return !spans.isEmpty && ClockText.blankingTimes(text, joinNeighbours: false).allSatisfy(\.isWhitespace)
    }

    private var hasContent: Bool {
        !CourseText.codes(in: text).isEmpty || !ClockText.spans(in: text, joinNeighbours: false).isEmpty
    }
}

extension Array where Element == TextPiece {
    /// Lines on the same height, each from left to right, top to bottom.
    func inRows() -> [[TextPiece]] {
        var rows: [[TextPiece]] = []
        for piece in sorted(by: { $0.box.midY < $1.box.midY }) {
            if let last = rows.last, last.contains(where: { $0.box.overlapY(piece.box) > 0.6 }),
               abs(last[0].box.midY - piece.box.midY) < 0.7 * Swift.max(last[0].box.height, piece.box.height) {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// Lines that belong together: under each other with hardly any space between.
    func inBlocks() -> [[TextPiece]] {
        let pieces = sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
        var group = Array<Int>(pieces.indices)
        for j in pieces.indices {
            for i in 0..<j {
                let a = pieces[i].box, b = pieces[j].box
                let gap = b.minY - a.maxY
                if a.overlapX(b) >= 0.3, gap < 0.85 * Swift.min(a.height, b.height), gap > -0.6 * Swift.min(a.height, b.height) {
                    let (from, to) = (group[j], group[i])
                    for k in group.indices where group[k] == from { group[k] = to }
                }
            }
        }
        return Dictionary(grouping: pieces.indices, by: { group[$0] }).values
            .map { $0.sorted().map { pieces[$0] }.joiningBrokenCodes() }
            .sorted { ($0[0].box.minY, $0[0].box.minX) < ($1[0].box.minY, $1[0].box.minX) }
    }

    /// "BIO" above "201" in a narrow column is "BIO 201".
    private func joiningBrokenCodes() -> [TextPiece] {
        var out: [TextPiece] = []
        for piece in self {
            if let last = out.last, last.words.count == 1, TextPiece.subject.matches(last.text),
               let number = piece.words.first, TextPiece.number.matches(number.text),
               !CourseText.codes(in: last.text + " " + number.text).isEmpty {
                out[out.count - 1] = TextPiece(joining: last, piece)
            } else {
                out.append(piece)
            }
        }
        return out
    }

    var bounds: TextBox { dropFirst().reduce(self[0].box) { $0.union($1.box) } }
}
