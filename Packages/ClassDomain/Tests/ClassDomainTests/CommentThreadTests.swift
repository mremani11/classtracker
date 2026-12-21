import XCTest
import ClassDomain

/// One comment per person per post (10 words), one reply from the post's author per comment,
/// edits, and photo captions.
final class CommentThreadTests: XCTestCase {
    let t = at(2026, 12, 14, 9)

    func testOneCommentPerPersonPerPostEvenAfterDeleting() throws {
        let first = try Comments.make(id: "c1", text: "nice", itemID: "photo:p", authorID: "sam", at: t)
        XCTAssertThrowsError(try Comments.make(id: "c2", text: "again", itemID: "photo:p", authorID: "sam",
                                               existing: [first], at: t)) {
            XCTAssertEqual($0 as? SocialError, .alreadyCommented("c1"))
        }
        let deleted = try Comments.delete(first, by: "sam", at: t)
        XCTAssertThrowsError(try Comments.make(id: "c2", text: "again", itemID: "photo:p", authorID: "sam",
                                               existing: [deleted], at: t)) {
            XCTAssertEqual($0 as? SocialError, .alreadyCommented("c1"))
        }
        // Other people, and other posts, are fine.
        XCTAssertNoThrow(try Comments.make(id: "c3", text: "hi", itemID: "photo:p", authorID: "jo", existing: [first], at: t))
        XCTAssertNoThrow(try Comments.make(id: "c4", text: "hi", itemID: "photo:q", authorID: "sam", existing: [first], at: t))
        // A reply of mine doesn't use up my comment slot.
        let myReply = Comment(id: "r", itemID: "photo:p", authorID: "sam", text: "ty", createdAt: t, replyToID: "x")
        XCTAssertNoThrow(try Comments.make(id: "c5", text: "hi", itemID: "photo:p", authorID: "sam", existing: [myReply], at: t))
    }

    func testTenWordLimitStillApplies() {
        XCTAssertThrowsError(try Comments.make(id: "c", text: "one two three four five six seven eight nine ten eleven",
                                               itemID: "i", authorID: "a", at: t)) {
            XCTAssertEqual($0 as? SocialError, .invalidComment(.tooManyWords(count: 11, limit: 10)))
        }
    }

    func testOnlyThePostAuthorRepliesOncePerComment() throws {
        let comment = Comment(id: "c1", itemID: "photo:p", authorID: "jo", text: "front row??", createdAt: t)
        XCTAssertThrowsError(try Comments.reply(id: "r", text: "hey", to: comment, by: "kim", postAuthorID: "sam", at: t)) {
            XCTAssertEqual($0 as? SocialError, .notPostAuthor)
        }
        XCTAssertThrowsError(try Comments.reply(id: "r", text: "hey", to: comment, by: "sam", postAuthorID: nil, at: t)) {
            XCTAssertEqual($0 as? SocialError, .notPostAuthor, "system posts take no replies")
        }
        let reply = try Comments.reply(id: "r1", text: "always 😎", to: comment, by: "sam", postAuthorID: "sam", at: t)
        XCTAssertEqual(reply.replyToID, "c1")
        XCTAssertEqual(reply.itemID, "photo:p")
        XCTAssertTrue(reply.isReply)
        XCTAssertThrowsError(try Comments.reply(id: "r2", text: "again", to: comment, by: "sam", postAuthorID: "sam",
                                                existing: [comment, reply], at: t)) {
            XCTAssertEqual($0 as? SocialError, .alreadyReplied("c1"))
        }
        // Deleting the reply doesn't free it either.
        let gone = try Comments.delete(reply, by: "sam", at: t)
        XCTAssertThrowsError(try Comments.reply(id: "r2", text: "again", to: comment, by: "sam", postAuthorID: "sam",
                                                existing: [comment, gone], at: t)) {
            XCTAssertEqual($0 as? SocialError, .alreadyReplied("c1"))
        }
    }

    func testRepliesGoOnSomeoneElsesLiveTopLevelComment() throws {
        let mine = Comment(id: "c0", itemID: "photo:p", authorID: "sam", text: "me", createdAt: t)
        XCTAssertThrowsError(try Comments.reply(id: "r", text: "x", to: mine, by: "sam", postAuthorID: "sam", at: t)) {
            XCTAssertEqual($0 as? SocialError, .cannotReplyToThat)
        }
        let reply = Comment(id: "r0", itemID: "photo:p", authorID: "jo", text: "x", createdAt: t, replyToID: "c9")
        XCTAssertThrowsError(try Comments.reply(id: "r", text: "x", to: reply, by: "sam", postAuthorID: "sam", at: t)) {
            XCTAssertEqual($0 as? SocialError, .cannotReplyToThat)
        }
        let deleted = Comment(id: "c1", itemID: "photo:p", authorID: "jo", text: "x", createdAt: t, deletedAt: t)
        XCTAssertThrowsError(try Comments.reply(id: "r", text: "x", to: deleted, by: "sam", postAuthorID: "sam", at: t)) {
            XCTAssertEqual($0 as? SocialError, .commentDeleted)
        }
        let live = Comment(id: "c2", itemID: "photo:p", authorID: "jo", text: "x", createdAt: t)
        XCTAssertThrowsError(try Comments.reply(id: "r", text: "visit evil.com", to: live, by: "sam", postAuthorID: "sam", at: t)) {
            XCTAssertEqual($0 as? SocialError, .invalidComment(.containsLink))
        }
    }

    func testOnlyTheAuthorEditsALiveComment() throws {
        let c = Comment(id: "c1", itemID: "i", authorID: "sam", text: "hi", createdAt: t)
        XCTAssertThrowsError(try Comments.edit(c, text: "hey", by: "jo", at: later)) {
            XCTAssertEqual($0 as? SocialError, .notCommentAuthor)
        }
        let edited = try Comments.edit(c, text: "  hey   there 🔥 ", by: "sam", at: later)
        XCTAssertEqual(edited.text, "hey there 🔥")
        XCTAssertEqual(edited.editedAt, later)
        XCTAssertTrue(edited.isEdited)
        XCTAssertEqual(edited.createdAt, t)
        XCTAssertThrowsError(try Comments.edit(c, text: "www.x.com", by: "sam", at: later)) {
            XCTAssertEqual($0 as? SocialError, .invalidComment(.containsLink))
        }
        XCTAssertThrowsError(try Comments.edit(try Comments.delete(c, by: "sam", at: t), text: "x", by: "sam", at: later)) {
            XCTAssertEqual($0 as? SocialError, .commentDeleted)
        }
    }

    func testCommentWithReplyRoundTripsAndOldOnesDecode() throws {
        let c = Comment(id: "r", itemID: "i", authorID: "a", text: "t", createdAt: t, replyToID: "c", editedAt: later)
        XCTAssertEqual(try JSONDecoder().decode(Comment.self, from: JSONEncoder().encode(c)), c)
        let old = #"{"id":"c","itemID":"i","authorID":"a","text":"t","createdAt":0,"reports":[]}"#
        let decoded = try JSONDecoder().decode(Comment.self, from: Data(old.utf8))
        XCTAssertNil(decoded.replyToID)
        XCTAssertNil(decoded.editedAt)
    }

    func testCaptionsFollowTheCommentRules() throws {
        XCTAssertNil(try Captions.validate(nil))
        XCTAssertNil(try Captions.validate("   \n "), "blank = no caption")
        XCTAssertEqual(try Captions.validate("  front   row 😎 "), "front row 😎")
        XCTAssertEqual(try Captions.validate("one two three four five six seven eight nine ten 🔥🔥"),
                       "one two three four five six seven eight nine ten 🔥🔥")
        XCTAssertThrowsError(try Captions.validate("one two three four five six seven eight nine ten eleven")) {
            XCTAssertEqual($0 as? SocialError, .invalidCaption(.tooManyWords(count: 11, limit: 10)))
        }
        XCTAssertThrowsError(try Captions.validate("see bit.ly")) {
            XCTAssertEqual($0 as? SocialError, .invalidCaption(.containsLink))
            XCTAssertEqual(($0 as? SocialError)?.message, "No links in captions.")
        }
        XCTAssertNil(Captions.check(""))
        XCTAssertEqual(Captions.check("foo.com"), .containsLink)
        XCTAssertEqual(Captions.maxWords, 10)
    }
}
