import SwiftUI
import UIKit
import ClassDomain

/// The drawings' tall picture frame: an oval with slightly straight sides.
struct YearbookOval: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let rx = r.width / 2, ry = r.height * 0.46
        let k: CGFloat = 0.5523   // a quarter circle as a curve
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + ry))
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + ry * (1 - k)),
                   control2: CGPoint(x: r.midX - rx * k, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + ry), control1: CGPoint(x: r.midX + rx * k, y: r.minY),
                   control2: CGPoint(x: r.maxX, y: r.minY + ry * (1 - k)))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - ry))
        p.addCurve(to: CGPoint(x: r.midX, y: r.maxY), control1: CGPoint(x: r.maxX, y: r.maxY - ry * (1 - k)),
                   control2: CGPoint(x: r.midX + rx * k, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - ry), control1: CGPoint(x: r.midX - rx * k, y: r.maxY),
                   control2: CGPoint(x: r.minX, y: r.maxY - ry * (1 - k)))
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> YearbookOval { YearbookOval(inset: inset + amount) }
}

/// Somebody's picture as it was when the book was made, in its frame.
struct YearbookPortrait: View {
    var person: Yearbook.Person
    var width: CGFloat
    var height: CGFloat
    var edge: Color

    var body: some View {
        Group {
            if let image = person.picture.flatMap(UIImage.init(data:)) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PersonSilhouette(memberID: person.memberID)
            }
        }
        .frame(width: width, height: height)
        .clipShape(YearbookOval())
        .overlay { YearbookOval().strokeBorder(edge, lineWidth: 4) }
        .accessibilityHidden(true)
    }
}

// MARK: - Cover

/// `13-yearbook-1-cover.jpg`: the Crew's name, which semester, everyone's picture, in a gold frame.
struct YearbookCover: View {
    var book: Yearbook

    var body: some View {
        GeometryReader { geo in
            let space = geo.size.height * 0.14
            ScrollView {
                VStack(spacing: 0) {
                    SlabTitle(text: book.crewName, size: 74, width: max(120, min(geo.size.width - 84, 318)), maxLines: 3, alignment: .center)
                    Text(YearbookCopy.title(book))
                        .font(.figtree(size: 20, relativeTo: .title3))
                        .multilineTextAlignment(.center)
                        .padding(.top, 18)
                    Spacer(minLength: 36)
                    pictures
                }
                .padding(.vertical, max(56, space))
                .frame(maxWidth: .infinity, minHeight: max(0, geo.size.height - 6))
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(3)   // long names scroll inside the frame
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Printed.foil, lineWidth: 3).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
        .foregroundStyle(Printed.onRibbon)
        .background(Printed.ribbon)
    }

    /// Three across as drawn; smaller in a bigger Crew.
    private var pictures: some View {
        let count = book.people.count
        let across = count <= 6 ? 3 : (count <= 12 ? 4 : 5)
        let width: CGFloat = count <= 6 ? 78 : (count <= 12 ? 62 : 48)
        return VStack(spacing: count <= 6 ? 14 : 10) {
            ForEach(Array(book.people.rows(of: across).enumerated()), id: \.offset) { row in
                HStack(spacing: count <= 6 ? 18 : 12) {
                    ForEach(row.element) { person in
                        YearbookPortrait(person: person, width: width, height: width * 92 / 78, edge: Printed.foil)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("With \(book.people.map(\.name).joined(separator: ", "))")
    }
}

// MARK: - Awards

/// `13-yearbook-2-awards.jpg`: everyone, with what they're remembered for.
struct YearbookAwardsPage: View {
    var book: Yearbook
    var width: CGFloat

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let across = typeSize.isAccessibilitySize || book.people.count == 1 ? 1 : 2
        VStack(spacing: 0) {
            // Clear of the ✕ on both sides, so it stays in the middle.
            SlabTitle(text: "Class awards", size: 34, width: width - 108, alignment: .center)
            VStack(spacing: 14) {
                ForEach(Array(book.people.rows(of: across).enumerated()), id: \.offset) { row in
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(row.element) { cell($0) }
                        if row.element.count < across { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
            .padding(.top, 22)
        }
        .padding(.horizontal, 34)
        .frame(width: width)
        .foregroundStyle(Printed.pageInk)
    }

    private func cell(_ person: Yearbook.Person) -> some View {
        VStack(spacing: 0) {
            YearbookPortrait(person: person, width: 108, height: 126, edge: Printed.pageInk)
            Text(person.name)
                .font(.figtree(.callout, .bold))
                .padding(.top, 7)
            Text(YearbookCopy.line(person))
                .font(.figtree(.footnote))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - My page

/// `13-yearbook-3-you.jpg`: my picture, my award and my numbers.
struct YearbookMyPage: View {
    var mine: Yearbook.Mine
    var me: Yearbook.Person
    var width: CGFloat

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            YearbookPortrait(person: me, width: 168, height: 196, edge: Printed.pageInk)
            SlabTitle(text: me.name, size: 42, width: width - 60, maxLines: 3, alignment: .center)
                .padding(.top, 16)
            Text(YearbookCopy.line(me))
                .font(.figtree(.body))
                .padding(.top, 4)
            if let from = mine.countsFrom {
                Text(YearbookCopy.countsFrom(from))
                    .font(.figtree(.footnote))
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(YearbookCopy.facts(mine)) { row($0) }
            }
            .padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 30)
        .frame(width: width)
        .foregroundStyle(Printed.pageInk)
    }

    private func row(_ fact: YearbookCopy.Fact) -> some View {
        // A long name, or very large text: one under the other.
        let isWide = typeSize.isAccessibilitySize || SlabFit.width(fact.value, size: 40) > 130
        let layout = isWide ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Printed.pageRule).frame(height: 2)
            layout {
                SlabTitle(text: fact.value, size: 40, width: width - 60, maxLines: 3)
                    .frame(minWidth: 92, alignment: .leading)
                Text(fact.label)
                    .font(.figtree(.body))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fact.value) \(fact.label)")
    }
}

// MARK: - Every class

/// `13-yearbook-4-every-class.jpg`: a small square for every class, in order. My photo, the course's colour
/// when I took none, and a dashed place for one I missed.
struct YearbookClassesPage: View {
    var mine: Yearbook.Mine
    var name: String
    var photos: [String: UIImage]
    var width: CGFloat

    private static let across = 8
    private static let gap: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Clear of the ✕.
            SlabTitle(text: "Every class \(name) went to", size: 34, width: width - 24 - 54)
            grid.padding(.top, 18)
            legend.padding(.top, 14)
        }
        .padding(.horizontal, 24)
        .frame(width: width, alignment: .leading)
        .foregroundStyle(Printed.pageInk)
    }

    private var grid: some View {
        let side = (width - 48 - Self.gap * CGFloat(Self.across - 1)) / CGFloat(Self.across)
        let colours = Self.colours(mine.classes)
        return VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(Array(mine.classes.rows(of: Self.across).enumerated()), id: \.offset) { row in
                HStack(spacing: Self.gap) {
                    ForEach(row.element) { square in
                        YearbookSquare(isMissed: !square.went, photo: photos[square.id], colour: colours[square.classID] ?? Printed.pageRule)
                            .frame(width: side, height: side * 27.5 / 40.75)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Every class in order, with your photos")
    }

    /// Side by side as drawn, or under each other when the text is large.
    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                went.fixedSize()
                Spacer(minLength: 0)
                missed.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                went
                missed
            }
        }
        .font(.figtree(.callout))
    }

    private var went: some View {
        Text("\(mine.attended) went").font(.figtree(.callout, .bold))
    }

    private var missed: some View {
        HStack(spacing: 8) {
            YearbookSquare(isMissed: true, photo: nil, colour: .clear).frame(width: 20, height: 16).accessibilityHidden(true)
            Text("\(mine.missed) missed")
        }
    }

    /// Each course its own colour, in the order they came.
    private static func colours(_ classes: [Yearbook.Square]) -> [String: Color] {
        var out: [String: Color] = [:]
        for c in classes where out[c.classID] == nil { out[c.classID] = Printed.courses[out.count % Printed.courses.count] }
        return out
    }
}

private struct YearbookSquare: View {
    var isMissed: Bool
    var photo: UIImage?
    var colour: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        if isMissed {
            shape.strokeBorder(Printed.missedLine, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        } else if let photo {
            Color.clear
                .overlay { Image(uiImage: photo).resizable().scaledToFill() }
                .clipShape(shape)
        } else {
            shape.fill(colour)
        }
    }
}

private extension Array {
    /// The same elements, `count` at a time.
    func rows(of count: Int) -> [[Element]] {
        stride(from: 0, to: self.count, by: count).map { Array(self[$0..<Swift.min($0 + count, self.count)]) }
    }
}
