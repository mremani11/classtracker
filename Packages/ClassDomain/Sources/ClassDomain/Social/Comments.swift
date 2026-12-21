import Foundation

/// A comment on a feed item.
///
/// Deleting keeps a tombstone (`deletedAt`) rather than removing the record, so phones that
/// sync later converge on "deleted" instead of resurrecting it. Screens hide deleted comments.
public struct Comment: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// The feed item (`FeedItem.id`) this comment is on.
    public var itemID: String
    public var authorID: String
    /// Validated, whitespace-normalised text (see `Comments.validate`).
    public var text: String
    public var createdAt: Date
    /// Set when the author deleted it.
    public var deletedAt: Date?
    /// One entry per member who reported it (a member reports a comment at most once).
    public var reports: [CommentReport]

    public init(id: String, itemID: String, authorID: String, text: String, createdAt: Date,
                deletedAt: Date? = nil, reports: [CommentReport] = []) {
        self.id = id
        self.itemID = itemID
        self.authorID = authorID
        self.text = text
        self.createdAt = createdAt
        self.deletedAt = deletedAt
        self.reports = reports
    }

    public var isDeleted: Bool { deletedAt != nil }
    public var isReported: Bool { !reports.isEmpty }
    public func isReported(by memberID: String) -> Bool { reports.contains { $0.memberID == memberID } }
}

public struct CommentReport: Codable, Sendable, Hashable {
    public var memberID: String
    public var reportedAt: Date

    public init(memberID: String, reportedAt: Date) {
        self.memberID = memberID
        self.reportedAt = reportedAt
    }
}

/// Comment rules: at most 10 words (emoji don't count), no links, only the author deletes,
/// anyone in the group reports.
public enum Comments {
    public static let maxWords = 10
    /// Hard cap on length so ten words can't be ten paragraphs. Counted in characters
    /// (grapheme clusters), so an emoji is one.
    public static let maxCharacters = 160

    /// Trims the text, collapses runs of whitespace (newlines included) to one space, and
    /// checks the rules. Returns the text to store.
    public static func validate(_ raw: String) throws -> String {
        let text = normalise(raw)
        if text.isEmpty { throw CommentValidationError.empty }
        if text.count > maxCharacters {
            throw CommentValidationError.tooLong(characters: text.count, limit: maxCharacters)
        }
        if LinkDetector.containsLink(text) { throw CommentValidationError.containsLink }
        let words = wordCount(text)
        if words > maxWords { throw CommentValidationError.tooManyWords(count: words, limit: maxWords) }
        return text
    }

    /// Whether `raw` would be accepted, with the error to show if not. Handy while typing.
    public static func check(_ raw: String) -> CommentValidationError? {
        do { _ = try validate(raw); return nil } catch let e as CommentValidationError { return e } catch { return .empty }
    }

    /// Words, as the limit counts them: whitespace-separated tokens holding at least one
    /// letter or digit that is not part of an emoji. So `"🔥🔥"`, `"!!"` and `"-"` are free,
    /// while `"great🔥"`, `"10"` and `"don't"` are one word each.
    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { token in
            token.contains { ($0.isLetter || $0.isNumber) && !Emoji.isEmoji($0) }
        }.count
    }

    static func normalise(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A new comment, validated.
    public static func make(id: String, text: String, itemID: String, authorID: String, at now: Date) throws -> Comment {
        let valid: String
        do { valid = try validate(text) } catch let e as CommentValidationError { throw SocialError.invalidComment(e) }
        return Comment(id: id, itemID: itemID, authorID: authorID, text: valid, createdAt: now)
    }

    /// Only the author can delete; deleting twice is refused.
    public static func delete(_ comment: Comment, by memberID: String, at now: Date) throws -> Comment {
        guard comment.authorID == memberID else { throw SocialError.notCommentAuthor }
        guard !comment.isDeleted else { throw SocialError.commentDeleted }
        var c = comment
        c.deletedAt = now
        return c
    }

    /// Anyone in the group can report any live comment, their own included. Reporting again
    /// is a no-op (returns the comment unchanged). Reports are only recorded: nothing is
    /// hidden automatically, screens decide how to show a reported comment.
    public static func report(_ comment: Comment, by memberID: String, at now: Date) throws -> Comment {
        guard !comment.isDeleted else { throw SocialError.commentDeleted }
        guard !comment.isReported(by: memberID) else { return comment }
        var c = comment
        c.reports.append(CommentReport(memberID: memberID, reportedAt: now))
        return c
    }
}

/// Emoji detection shared by comments (emoji don't count as words) and reactions.
public enum Emoji {
    /// True for a character that renders as an emoji: anything starting with an
    /// emoji-presentation scalar (😀, 🔥, flags, skin-tone and ZWJ sequences), or an
    /// emoji-capable scalar followed by modifiers such as U+FE0F (❤️, 1️⃣).
    /// Plain digits, `#` and `*` (which Unicode also tags as emoji) are not.
    public static func isEmoji(_ c: Character) -> Bool {
        let scalars = c.unicodeScalars
        guard let first = scalars.first else { return false }
        if first.properties.isEmojiPresentation { return true }
        return first.properties.isEmoji && scalars.count > 1
    }

    /// The single emoji in `text` (surrounding whitespace ignored), or nil if it is anything else.
    public static func single(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count == 1, let c = t.first, isEmoji(c) else { return nil }
        return t
    }
}

/// Link detection for comments. Conservative on purpose: it blocks anything that looks like a
/// link, at the price of rare false positives (`lol.jk` reads as a domain).
public enum LinkDetector {
    /// Longer TLDs that count as a bare domain. Any two-letter TLD (country codes, plus `co`,
    /// `io`, `me`, `gg` …) always counts.
    static let tlds = [
        "com", "net", "org", "edu", "gov", "mil", "int", "info", "biz", "app", "dev", "xyz", "site",
        "online", "link", "live", "store", "shop", "club", "blog", "page", "tech", "news", "art", "fun",
        "top", "icu", "vip", "wiki", "cloud", "space", "website", "lol", "pro", "name", "mobi", "asia",
        "tel", "travel", "media", "studio", "social", "chat", "email", "world", "today", "life", "game",
        "games", "one", "ink", "xxx", "porn", "sex", "bet", "casino", "click", "download", "stream",
    ]

    static let pattern: String = {
        let scheme = #"\b[a-z][a-z0-9+.\-]*://"#
        let www = #"\bwww\."#
        let label = #"[\p{L}\p{N}](?:[\p{L}\p{N}\-]{0,62}[\p{L}\p{N}])?"#
        let tld = "(?:" + tlds.joined(separator: "|") + #"|[a-z]{2})"#
        let domain = #"(?<![\p{L}\p{N}\-])(?:"# + label + #"\.)+"# + tld + #"(?![\p{L}\p{N}])"#
        return "(?i)(?:" + scheme + "|" + www + "|" + domain + ")"
    }()

    /// True for `http://…`, `https://…` (any `scheme://`), `www.…`, and bare domains like
    /// `foo.com`, `foo.co.uk/path`, `bit.ly` or an e-mail address's domain.
    public static func containsLink(_ text: String) -> Bool {
        // Built per call: comments are rare, and NSRegularExpression is not Sendable.
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
