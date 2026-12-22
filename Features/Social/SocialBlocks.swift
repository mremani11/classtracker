import SwiftUI

/// Quoted text on `raised` with a thin bar in `tint` down its left side.
struct QuoteBlock: View {
    var text: String
    var tint: Color

    var body: some View {
        Text(text)
            .font(.figtree(.callout))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4).padding(.vertical, 8)
            }
    }
}
