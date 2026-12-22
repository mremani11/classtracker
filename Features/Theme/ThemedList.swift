import SwiftUI

extension View {
    /// A `List` or `Form` on the Tendance background instead of the system grouped grey.
    /// Pair with `.cardRows()` on its sections.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
    }

    /// Rows of a list section on `card`.
    func cardRows() -> some View {
        listRowBackground(Theme.card)
    }

    /// A card: `card` behind, 24 pt corners (design README, Shape).
    func cardBackground(cornerRadius: CGFloat = 24) -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
