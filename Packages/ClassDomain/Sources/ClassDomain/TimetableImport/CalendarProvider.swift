import Foundation

/// Whose calendar it is, as far as the phone tells. iOS doesn't say "Google": it gives a kind of account and
/// a name, which the user can change. When it isn't clear, it's `other`, never a guess.
public enum CalendarProvider: Sendable, Hashable {
    case google, outlook, other

    public enum AccountKind: Sendable, Hashable {
        /// Google, iCloud and others.
        case calDAV
        /// Outlook and school or work accounts.
        case exchange
        case other
    }

    /// - Parameters:
    ///   - account: the account's name in iOS Settings ("Gmail", "iCloud", "School").
    ///   - calendars: the names of its calendars. Google calls the first one after the e-mail address.
    public init(kind: AccountKind, account: String, calendars: [String]) {
        let name = account.lowercased()
        func has(_ words: [String], in text: String) -> Bool { words.contains { text.contains($0) } }
        if name == "icloud" {
            self = .other
        } else if has(["google", "gmail"], in: name) {
            self = .google
        } else if kind == .exchange || (kind == .calDAV && has(["outlook", "hotmail", "microsoft", "office 365", "exchange"], in: name)) {
            self = .outlook
        } else if kind == .calDAV, calendars.contains(where: { has(["@gmail.", "@googlemail.", "calendar.google.com"], in: $0.lowercased()) }) {
            self = .google
        } else {
            self = .other
        }
    }
}
