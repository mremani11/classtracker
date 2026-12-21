import XCTest
@testable import ClassDomain

final class CommentValidationTests: XCTestCase {
    func testTenWordsPassElevenFail() throws {
        XCTAssertEqual(try Comments.validate("one two three four five six seven eight nine ten"),
                       "one two three four five six seven eight nine ten")
        XCTAssertThrowsError(try Comments.validate("one two three four five six seven eight nine ten eleven")) {
            XCTAssertEqual($0 as? CommentValidationError, .tooManyWords(count: 11, limit: 10))
        }
    }

    func testEmojiDoNotCountAsWords() throws {
        XCTAssertEqual(Comments.wordCount("🔥🔥🔥 😂 👍🏽 ❤️ 🇳🇱 👨‍👩‍👧 1️⃣"), 0)
        XCTAssertEqual(Comments.wordCount("one two three four five six seven eight nine ten 🔥 😂 🫡"), 10)
        XCTAssertNoThrow(try Comments.validate("one two three four five six seven eight nine ten 🔥 😂 🫡"))
        // An emoji glued to a word doesn't make it free, and doesn't make it two.
        XCTAssertEqual(Comments.wordCount("great🔥 job"), 2)
    }

    func testPunctuationOnlyTokensAreFreeButNumbersAndContractionsCount() {
        XCTAssertEqual(Comments.wordCount("wait - what !!"), 2)
        XCTAssertEqual(Comments.wordCount("don't skip 10 classes"), 4)
        XCTAssertEqual(Comments.wordCount("café naïve über"), 3)
    }

    func testWhitespaceIsNormalised() throws {
        XCTAssertEqual(try Comments.validate("  hello \n\n  there\t "), "hello there")
        XCTAssertThrowsError(try Comments.validate(" \n ")) { XCTAssertEqual($0 as? CommentValidationError, .empty) }
    }

    func testLinksAreRefused() {
        let links = [
            "look http://example.org", "https://x.y/z ok", "go to www.google", "see foo.com",
            "FOO.COM", "bit.ly/abc", "notes at docs.google.co.uk/x", "mail me a@b.com", "my site.io",
            "ftp://files", "visit sub.domain.net!", "wiki.org.",
        ]
        for text in links {
            XCTAssertThrowsError(try Comments.validate(text), text) {
                XCTAssertEqual($0 as? CommentValidationError, .containsLink, text)
            }
        }
    }

    func testOrdinaryPunctuationIsNotALink() {
        let fine = ["e.g. tomorrow", "see you at 8.30", "U.S. history", "wait...what", "ok.", "3.14 lol",
                    "Mr.Smith said so", "i.e. nope", "end of sentence.Next one"]
        for text in fine { XCTAssertNoThrow(try Comments.validate(text), text) }
    }

    func testTooLong() {
        let long = String(repeating: "a", count: Comments.maxCharacters + 1)
        XCTAssertThrowsError(try Comments.validate(long)) {
            XCTAssertEqual($0 as? CommentValidationError, .tooLong(characters: Comments.maxCharacters + 1,
                                                                    limit: Comments.maxCharacters))
        }
    }

    func testCheckAndMessages() {
        XCTAssertNil(Comments.check("nice 🔥"))
        XCTAssertEqual(Comments.check("foo.com"), .containsLink)
        XCTAssertFalse(CommentValidationError.containsLink.message.isEmpty)
        XCTAssertTrue(CommentValidationError.tooManyWords(count: 12, limit: 10).message.contains("12"))
    }

    func testMakeWrapsTheValidationError() {
        XCTAssertThrowsError(try Comments.make(id: "c", text: "www.x", itemID: "i", authorID: "a", at: later)) {
            XCTAssertEqual($0 as? SocialError, .invalidComment(.containsLink))
        }
    }
}

final class CommentModerationTests: XCTestCase {
    let comment = Comment(id: "c1", itemID: "i", authorID: "sam", text: "hi", createdAt: at(2026, 12, 14, 9))

    func testOnlyTheAuthorDeletes() throws {
        XCTAssertThrowsError(try Comments.delete(comment, by: "alex", at: later)) {
            XCTAssertEqual($0 as? SocialError, .notCommentAuthor)
        }
        let deleted = try Comments.delete(comment, by: "sam", at: later)
        XCTAssertTrue(deleted.isDeleted)
        XCTAssertEqual(deleted.deletedAt, later)
        XCTAssertThrowsError(try Comments.delete(deleted, by: "sam", at: later)) {
            XCTAssertEqual($0 as? SocialError, .commentDeleted)
        }
    }

    func testAnyoneReportsOnce() throws {
        let once = try Comments.report(comment, by: "alex", at: later)
        let twice = try Comments.report(once, by: "alex", at: later.adding(minutes: 5))
        XCTAssertEqual(once, twice)
        XCTAssertTrue(twice.isReported(by: "alex"))
        let byAuthor = try Comments.report(twice, by: "sam", at: later)
        XCTAssertEqual(byAuthor.reports.map(\.memberID), ["alex", "sam"])
        XCTAssertThrowsError(try Comments.report(try Comments.delete(comment, by: "sam", at: later), by: "alex", at: later)) {
            XCTAssertEqual($0 as? SocialError, .commentDeleted)
        }
    }
}

final class ReactionTests: XCTestCase {
    let t = at(2026, 12, 14, 9)

    func testToggleAddsThenRemoves() throws {
        var reactions: [Reaction] = []
        let first = try Reactions.toggle("🔥", on: "item", by: "alex", in: reactions, at: t)
        guard case .added(let r) = first else { return XCTFail("expected add") }
        reactions = Reactions.applying(first, to: reactions)
        XCTAssertEqual(reactions, [r])
        let second = try Reactions.toggle("🔥", on: "item", by: "alex", in: reactions, at: t.adding(minutes: 1))
        XCTAssertEqual(second, .removed(r))
        reactions = Reactions.applying(second, to: reactions)
        XCTAssertTrue(reactions.isEmpty)
    }

    func testOneOfEachEmojiPerMemberPerItem() throws {
        var reactions: [Reaction] = []
        for (member, emoji, item) in [("alex", "🔥", "a"), ("alex", "😂", "a"), ("sam", "🔥", "a"), ("alex", "🔥", "b")] {
            reactions = Reactions.applying(try Reactions.toggle(emoji, on: item, by: member, in: reactions, at: t), to: reactions)
        }
        XCTAssertEqual(reactions.count, 4)
        // Adding a duplicate directly is a no-op.
        let dup = Reaction(itemID: "a", memberID: "alex", emoji: "🔥", createdAt: t.adding(minutes: 9))
        XCTAssertEqual(Reactions.applying(.added(dup), to: reactions).count, 4)

        let counts = Reactions.counts(for: "a", in: reactions + [dup])
        XCTAssertEqual(counts.map(\.emoji), ["🔥", "😂"])
        XCTAssertEqual(counts[0].memberIDs, ["alex", "sam"])
        XCTAssertEqual(counts[0].count, 2)
        XCTAssertTrue(counts[1].includes("alex"))
    }

    func testOnlyASingleEmoji() {
        for bad in ["", "a", "🔥🔥", "ok 👍", "1", "#"] {
            XCTAssertThrowsError(try Reactions.validate(emoji: bad), bad) {
                XCTAssertEqual($0 as? SocialError, .invalidEmoji(bad))
            }
        }
        for good in ["👍🏽", "❤️", "🇳🇱", "👨‍👩‍👧", " 🔥 "] {
            XCTAssertNoThrow(try Reactions.validate(emoji: good), good)
        }
    }

    func testIDIsStable() {
        let r = Reaction(itemID: "i", memberID: "m", emoji: "🔥", createdAt: t)
        XCTAssertEqual(r.id, "i|m|🔥")
    }
}
