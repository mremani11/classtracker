import SwiftUI
import UIKit

/// Me and someone else, half and half (the Board, and Home when they just passed me).
struct DuelPortraits: View {
    var mine: String?
    var theirs: String?

    var body: some View {
        HStack(spacing: 3) {
            half(mine)
            half(theirs)
        }
        .background(Theme.background)
    }

    @ViewBuilder
    private func half(_ id: String?) -> some View {
        if let id {
            MemberPortrait(memberID: id).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color(uiColor: UIColor(hex: 0x2A2019)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
