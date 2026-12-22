import Foundation

/// Size caps for a shared in-class photo and its optional selfie (stage 5). The Firestore rules
/// enforce the same two maxima on the photo document's `data` and `selfie` bytes, so a photo
/// over budget is refused by the server too. Compress to fit before publishing.
public enum PhotoBudget {
    /// The main photo's JPEG, at most (rules: `data.size() <= 150000`).
    public static let maxMainBytes = 150_000
    /// The selfie's JPEG, at most (rules: `selfie.size() <= 40000`).
    public static let maxSelfieBytes = 40_000
    /// What a selfie should aim for (a small inset picture): about 20 KB.
    public static let targetSelfieBytes = 20_000

    /// Throws `SocialError.emptyPhoto`, `.photoTooLarge` or `.selfieTooLarge` when a part is
    /// empty or over its cap. `selfie` nil means no selfie.
    public static func check(main: Data, selfie: Data?) throws {
        guard !main.isEmpty else { throw SocialError.emptyPhoto }
        guard main.count <= maxMainBytes else {
            throw SocialError.photoTooLarge(bytes: main.count, limit: maxMainBytes)
        }
        guard let selfie else { return }
        guard !selfie.isEmpty else { throw SocialError.emptyPhoto }
        guard selfie.count <= maxSelfieBytes else {
            throw SocialError.selfieTooLarge(bytes: selfie.count, limit: maxSelfieBytes)
        }
    }
}
