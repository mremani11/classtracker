import SwiftUI
import UIKit

/// A title in the yearbook's slab face, broken into lines like the drawings: lines close together, a word
/// never cut in two, and smaller when a word (or the whole title) wouldn't fit.
struct SlabTitle: View {
    var text: String
    /// As drawn. Grows with the text size.
    var size: CGFloat
    /// The room there is.
    var width: CGFloat
    var maxLines = 4
    var alignment: HorizontalAlignment = .leading

    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        let fitted = SlabFit(text, size: size * min(scale, 1.6), width: width, maxLines: maxLines)
        VStack(alignment: alignment, spacing: -SlabFit.air * fitted.size) {
            ForEach(Array(fitted.lines.enumerated()), id: \.offset) { line in
                Text(line.element)
                    .font(.custom(AppFont.alfaSlabOne, fixedSize: fitted.size))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.vertical, -SlabFit.air * fitted.size / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Where a title breaks and how big it can be.
struct SlabFit: Equatable {
    var lines: [String]
    var size: CGFloat

    /// The face's own lines are 1.37 of its size apart, the drawings' 1.02.
    static let air: CGFloat = 0.35

    init(_ text: String, size: CGFloat, width: CGFloat, maxLines: Int) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let widest = words.map { Self.width($0, size: size) }.max() ?? 0
        var fitting = widest > width && widest > 0 ? size * width / widest * 0.98 : size
        var broken = Self.lines(words, size: fitting, width: width)
        while broken.count > maxLines, fitting > 16 {
            fitting *= 0.9
            broken = Self.lines(words, size: fitting, width: width)
        }
        lines = broken
        self.size = fitting
    }

    static func width(_ text: String, size: CGFloat) -> CGFloat {
        let font = UIFont(name: AppFont.alfaSlabOne, size: size) ?? .boldSystemFont(ofSize: size)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func lines(_ words: [String], size: CGFloat, width: CGFloat) -> [String] {
        var lines: [String] = []
        for word in words {
            if let last = lines.last, Self.width("\(last) \(word)", size: size) <= width {
                lines[lines.count - 1] = "\(last) \(word)"
            } else {
                lines.append(word)
            }
        }
        return lines
    }
}
