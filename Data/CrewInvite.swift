import Foundation
import ClassDomain

/// The invitation "Send the invite" shares, and the words the joining screens and Settings have in common.
/// Links that open the app need the paid developer account, so for now it's the code as text.
enum CrewInvite {
    /// The row in Me → Settings → More.
    static let settingsRow = "Join or start a Crew"
    static let startCrew = "Start a Crew"
    static let haveCode = "I have a code"

    /// `from`: whoever sends it, which can be any member.
    static func text(from sender: String, crew: String, code: String) -> String {
        "\(sender.isEmpty ? "I" : sender) saved you a seat in \(crew). Open Tendance and type \(InviteCode.display(code))"
    }
}
