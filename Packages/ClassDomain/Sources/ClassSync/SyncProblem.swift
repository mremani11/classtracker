import Foundation

/// What went wrong between this phone and the Crews' server, in words anyone can use. Made from the error's
/// domain and code, so nothing from the server or the system ever reaches a screen. `code` and `ownerHint` are
/// for whoever set the server up (Debug settings, docs/firebase.md).
public struct SyncProblem: Error, LocalizedError, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// No network, or the server can't be reached.
        case offline
        /// Something in the server's settings isn't switched on yet. Only the owner can fix it.
        case setupOff
        /// The server's rules refused it.
        case noPermission
        /// The free plan's limit for today.
        case dailyLimit
        /// Too many new phones from one network at once.
        case tooManyTries
        case unknown
    }

    public let kind: Kind
    /// Short and technical: "AUTH-17085", "DB-7". "-KEY" behind it: the API key was refused; "-API": the
    /// service is switched off in Google Cloud. Firebase's own number doesn't tell those apart.
    public let code: String

    public static let authDomain = "FIRAuthErrorDomain"
    public static let databaseDomain = "FIRFirestoreErrorDomain"

    /// - Parameter details: everything the error says about itself. Only looked through, never shown.
    public init(domain: String, code: Int, details: String = "") {
        switch domain {
        case Self.authDomain:
            self.code = "AUTH-\(code)" + (code == 17999 ? Self.suffix(details) : "")
            kind = Self.signingIn(code, details)
        case Self.databaseDomain:
            self.code = "DB-\(code)" + (code == 7 ? Self.suffix(details) : "")
            kind = Self.database(code, details)
        case NSURLErrorDomain:
            self.code = "NET\(code)"
            kind = .offline
        default:
            self.code = "\(domain) \(code)"
            kind = .unknown
        }
    }

    private static func suffix(_ details: String) -> String {
        func has(_ signs: [String]) -> Bool { signs.contains { details.contains($0) } }
        // "Requests from this iOS client application com.classtracker.app.ABCDE12345 are blocked."
        if has(["are blocked", "_BLOCKED", "API_KEY_INVALID", "API key not valid"]) { return "-KEY" }
        if has(["SERVICE_DISABLED", "has not been used in project"]) { return "-API" }
        return ""
    }

    /// FirebaseAuth's codes (`AuthErrorCode`).
    private static func signingIn(_ code: Int, _ details: String) -> Kind {
        switch code {
        case 17020: return .offline
        case 17006,         // OPERATION_NOT_ALLOWED: this way of signing in is off
             17085,         // ADMIN_ONLY_OPERATION: new people can't be added
             17023, 17028:  // the API key is wrong, or restricted to other apps
            return .setupOff
        case 17010, 17052: return .tooManyTries
        case 17005, 17011, 17017, 17021: return .noPermission   // this phone's account was switched off or deleted
        case 17999:   // anything FirebaseAuth has no code for; the server's own word is in the details
            let isMissing = details.contains("CONFIGURATION_NOT_FOUND") || details.contains("PROJECT_NOT_FOUND")
            return isMissing || !suffix(details).isEmpty ? .setupOff : .unknown
        default: return .unknown
        }
    }

    /// Firestore's codes (`FirestoreErrorCode`).
    private static func database(_ code: Int, _ details: String) -> Kind {
        switch code {
        case 4, 14: return .offline
        case 5, 9:   // also a missing document; only a missing database is about the setup
            return details.contains("database (") || details.contains("Datastore Mode") ? .setupOff : .unknown
        case 7: return suffix(details).isEmpty ? .noPermission : .setupOff
        case 8: return .dailyLimit
        case 16: return .noPermission
        default: return .unknown
        }
    }

    /// What happened, and what to do.
    public var message: String {
        switch kind {
        case .offline: return "You’re offline, or the server can’t be reached. Check your connection and try again."
        case .setupOff: return "Crews aren’t switched on yet. Tell the person who gave you the app, then try again."
        case .noPermission: return "The server didn’t allow that. Try again. If it keeps happening, tell the person who gave you the app."
        case .dailyLimit: return "Today’s free limit is used up. Try again tomorrow."
        case .tooManyTries: return "Too many tries from this network. Try again in an hour."
        case .unknown: return "That didn’t work. Try again in a moment. If it keeps happening, tell the person who gave you the app."
        }
    }

    public var errorDescription: String? { message }

    /// For the owner: where to look.
    public var ownerHint: String {
        switch kind {
        case .offline:
            return "No connection. If the phone is online: the Firestore database may be missing, or today’s free limit is used up."
        case .setupOff:
            switch code {
            case "AUTH-17006", "AUTH-17085":
                return "Firebase → Authentication: turn on Anonymous under Sign-in method, and allow sign-up under Settings → User actions."
            case "AUTH-17023", "AUTH-17028", "AUTH-17999-KEY", "DB-7-KEY":
                return "The API key was refused. Google Cloud console → APIs & Services → Credentials → the iOS key: set both Application restrictions and API restrictions to none. Still refused: make the build again with a new plist."
            case "AUTH-17999-API":
                return "Google Cloud console → APIs & Services: enable the Identity Toolkit API."
            case "AUTH-17999": return "Firebase → Authentication isn’t set up. Tap Get started, then turn on Anonymous."
            default: return "Firebase → Firestore Database: the database isn’t there or isn’t switched on."
            }
        case .noPermission:
            return code.hasPrefix("AUTH") ? "This phone’s account was disabled or deleted under Firebase → Authentication → Users."
                : "The Firestore rules refused it. Paste firebase/firestore.rules again."
        case .dailyLimit: return "Firestore’s free limit for today is used up."
        case .tooManyTries: return "Firebase limits new anonymous accounts per network and hour."
        case .unknown: return "Not a known case. The log has the whole error."
        }
    }
}
