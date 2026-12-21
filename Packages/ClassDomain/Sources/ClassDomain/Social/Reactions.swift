import Foundation

/// One member's emoji on one feed item. A member has at most one of each emoji per item,
/// so the id is derived from that triple and the same reaction always has the same id.
public struct Reaction: Codable, Sendable, Hashable, Identifiable {
    public var itemID: String
    public var memberID: String
    public var emoji: String
    public var createdAt: Date

    public init(itemID: String, memberID: String, emoji: String, createdAt: Date) {
        self.itemID = itemID
        self.memberID = memberID
        self.emoji = emoji
        self.createdAt = createdAt
    }

    /// `<itemID>|<memberID>|<emoji>`: stable and unique per (item, member, emoji).
    public var id: String { Self.id(itemID: itemID, memberID: memberID, emoji: emoji) }

    public static func id(itemID: String, memberID: String, emoji: String) -> String {
        "\(itemID)|\(memberID)|\(emoji)"
    }
}

/// What a toggle did.
public enum ReactionChange: Sendable, Hashable {
    case added(Reaction)
    case removed(Reaction)
}

/// How one emoji stands on one item, for the reaction bar.
public struct ReactionCount: Sendable, Hashable, Identifiable {
    public var emoji: String
    /// Who reacted with it, in the order they reacted.
    public var memberIDs: [String]

    public init(emoji: String, memberIDs: [String]) {
        self.emoji = emoji
        self.memberIDs = memberIDs
    }

    public var id: String { emoji }
    public var count: Int { memberIDs.count }
    public func includes(_ memberID: String) -> Bool { memberIDs.contains(memberID) }
}

/// Reaction rules: exactly one emoji; one of each emoji per member per item; tapping the
/// same emoji again removes it. A member may put several *different* emoji on one item.
public enum Reactions {
    /// The emoji to store, or `SocialError.invalidEmoji`.
    public static func validate(emoji: String) throws -> String {
        guard let e = Emoji.single(emoji) else { throw SocialError.invalidEmoji(emoji) }
        return e
    }

    /// Tap behaviour: adds the reaction, or removes it if this member already has that emoji
    /// on that item.
    public static func toggle(_ emoji: String, on itemID: String, by memberID: String,
                              in reactions: [Reaction], at now: Date) throws -> ReactionChange {
        let e = try validate(emoji: emoji)
        let id = Reaction.id(itemID: itemID, memberID: memberID, emoji: e)
        if let existing = reactions.first(where: { $0.id == id }) { return .removed(existing) }
        return .added(Reaction(itemID: itemID, memberID: memberID, emoji: e, createdAt: now))
    }

    /// Applies a change to a list (idempotent: adding a present reaction or removing an absent
    /// one changes nothing).
    public static func applying(_ change: ReactionChange, to reactions: [Reaction]) -> [Reaction] {
        switch change {
        case .added(let r):
            return reactions.contains { $0.id == r.id } ? reactions : reactions + [r]
        case .removed(let r):
            return reactions.filter { $0.id != r.id }
        }
    }

    /// The reaction bar for an item: one entry per emoji, ordered by when the emoji first
    /// appeared (ties: by emoji), members in the order they reacted. Duplicates are ignored.
    public static func counts(for itemID: String, in reactions: [Reaction]) -> [ReactionCount] {
        var seen = Set<String>()
        let mine = reactions
            .filter { $0.itemID == itemID && seen.insert($0.id).inserted }
            .sorted { ($0.createdAt, $0.emoji, $0.memberID) < ($1.createdAt, $1.emoji, $1.memberID) }
        var order: [String] = []
        var byEmoji: [String: [String]] = [:]
        for r in mine {
            if byEmoji[r.emoji] == nil { order.append(r.emoji) }
            byEmoji[r.emoji, default: []].append(r.memberID)
        }
        return order.map { ReactionCount(emoji: $0, memberIDs: byEmoji[$0]!) }
    }
}
