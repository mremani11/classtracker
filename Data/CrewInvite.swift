import Foundation

/// The invitation "Share invite code" sends: the code, and every tap from a fresh install to being in the
/// Crew. The screens take their words from here, so the steps can't name a button that isn't there.
enum CrewInvite {
    /// The button on Setup, the first screen after installing.
    static let setupContinue = "Continue"
    static let setupSkip = "Skip for now"
    /// The row in Me → Settings.
    static let settingsRow = "Join or start a Crew"
    static let saveName = "Save name"
    static let joinSection = "Join a friend’s Crew"
    static let joinButton = "Join Crew"

    static func text(crew: String, code: String) -> String {
        """
        Join my Tendance Crew “\(crew)”. The code is \(InviteCode.display(code)).

        1. Open Tendance. The first time, tap “\(setupContinue)” or “\(setupSkip)”.
        2. Tap the person at the right end of the bar at the bottom, then the round button at the top right.
        3. Tap “\(settingsRow)”. The first time, type your name and tap “\(saveName)”.
        4. Scroll down to “\(joinSection)”, type the code and tap “\(joinButton)”.
        """
    }
}
