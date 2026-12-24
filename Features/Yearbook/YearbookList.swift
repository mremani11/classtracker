import SwiftUI
import ClassDomain

/// My finished yearbooks, on Me under the badges: a small cover each. Nothing until there is one.
struct YearbookList: View {
    var entries: [YearbookCenter.Entry]
    var open: (YearbookCenter.Entry) -> Void

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(entries.count == 1 ? "Your yearbook" : "Your yearbooks")
                    .titleFont(size: 22, relativeTo: .title2)
                    .foregroundStyle(Theme.ink)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(entries) { entry in
                    Button { open(entry) } label: { row(entry) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the yearbook")
                        .accessibilityIdentifier("me.yearbook")
                }
            }
            .padding(.top, 28)
        }
    }

    private func row(_ entry: YearbookCenter.Entry) -> some View {
        HStack(spacing: 14) {
            LogoMark()
                .fill(Theme.accent)
                .frame(width: 14, height: 14 / LogoMark.aspectRatio)
                .frame(width: 44, height: 56)
                .background(Printed.ribbon, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Printed.foil, lineWidth: 1.5).padding(3) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.crewName).font(.figtree(.headline)).foregroundStyle(Theme.ink)
                Text(entry.book.map(YearbookCopy.title) ?? "Ready to open")
                    .font(.figtree(.footnote))
                    .foregroundStyle(Theme.inkMute)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            SVGIcon.chevronRight.stroked(size: 16, lineWidth: 2.2).foregroundStyle(Theme.inkMute)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
