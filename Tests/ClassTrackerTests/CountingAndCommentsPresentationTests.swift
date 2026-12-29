import XCTest
import ClassDomain
import ClassSync
@testable import ClassTracker

/// Status capsules ("How a class counts"), the one-comment composer and the caption field.
final class CountingAndCommentsPresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_768_298_400) // 2026-01-13 10:00 UTC
    private var end: Date { start.addingTimeInterval(50 * 60) }
    private var later: Date { start.addingTimeInterval(3 * 86_400) }

    private func session(present: Int, status: SessionStatus, photo: String? = nil, note: String? = nil,
                         cancelled: Bool = false, test: Bool = false) -> SessionSummary {
        SessionSummary(id: "bio:20260113", memberID: "me", classID: "bio", classLabel: "Bio", scheduledStart: start,
                       scheduledEnd: end, minutesPresent: present, status: status, isTest: test,
                       isCancelled: cancelled, photoID: photo, resolutionNote: note)
    }

    // MARK: Status capsules

    func testCapsulesFollowHowAClassCounts() {
        XCTAssertEqual(SessionCapsule.of(session(present: 45, status: .verified), at: later), .attended(photo: false),
                       "location alone")
        XCTAssertEqual(SessionCapsule.of(session(present: 0, status: .missed, photo: "p"), at: later), .verifiedSeal,
                       "photo alone, no location: Verified")
        XCTAssertEqual(SessionCapsule.of(session(present: 0, status: .unverified, photo: "p"), at: end), .verifiedSeal,
                       "an Unsure class settled by its photo")
        XCTAssertEqual(SessionCapsule.of(session(present: 45, status: .verified, photo: "p"), at: later), .verifiedSeal,
                       "location and photo")
        XCTAssertEqual(SessionCapsule.of(session(present: 30, status: .lateCheckIn), at: later), .lateCheckIn)
        XCTAssertEqual(SessionCapsule.of(session(present: 30, status: .lateCheckIn, photo: "p"), at: later), .verifiedSeal)
        XCTAssertEqual(SessionCapsule.of(session(present: 0, status: .unverified), at: end), .needsProof)
        XCTAssertEqual(SessionCapsule.of(session(present: 0, status: .unverified), at: later), .missed, "24 h passed")
        XCTAssertEqual(SessionCapsule.of(session(present: 0, status: .unverified, note: "phone died"), at: later),
                       .attended(photo: false))
        XCTAssertEqual(SessionCapsule.of(session(present: 5, status: .missed), at: later), .missed)
        XCTAssertEqual(SessionCapsule.of(session(present: 10, status: .verified), at: later), .missed, "under half")
        XCTAssertEqual(SessionCapsule.of(session(present: 0, status: .missed, cancelled: true), at: later), .cancelled)
        XCTAssertEqual(SessionCapsule.of(session(present: 45, status: .verified, photo: "p", test: true), at: later),
                       .verifiedSeal, "test classes read as if they scored")
    }

    func testAClassThatIsOffAsksNothingAndNeverCounts() {
        var off = session(present: 0, status: .unverified)
        off.notOnThisWeek = true
        for time in [start, end, later] {
            XCTAssertEqual(SessionCapsule.of(off, at: time), .off)
            let text = SessionExplanation.text(for: off, at: time)
            XCTAssertFalse(text.contains("Were you there?"), text)
            XCTAssertFalse(text.contains("Missed"), text)
        }
    }

    func testEveryCapsuleHasAWordAndASymbol() {
        let all: [SessionCapsule] = [.verifiedSeal, .attended(photo: true), .attended(photo: false), .lateCheckIn,
                                     .needsProof, .missed, .cancelled, .off]
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count, "never colour alone")
        XCTAssertTrue(all.allSatisfy { !$0.title.isEmpty })
        XCTAssertEqual(SessionCapsule.needsProof.title, "Unsure")
    }

    func testExplanationsMentionPhotoAndAskWereYouThere() {
        let photoOnly = SessionExplanation.text(for: session(present: 0, status: .missed, photo: "p"), at: later)
        XCTAssertTrue(photoOnly.contains("photo"))
        XCTAssertTrue(photoOnly.contains("Verified ✓"))
        XCTAssertTrue(SessionExplanation.text(for: session(present: 45, status: .verified, photo: "p"), at: later)
            .contains("Verified ✓"))
        XCTAssertTrue(SessionExplanation.text(for: session(present: 0, status: .unverified), at: end)
            .contains("Were you there?"))
        XCTAssertTrue(SessionExplanation.text(for: session(present: 0, status: .unverified), at: later)
            .contains("Missed"))
        XCTAssertTrue(SessionExplanation.text(for: session(present: 5, status: .missed), at: later)
            .contains("Nothing is posted"))
    }

    /// Whoever opens the app for the first time after the 24 hours is told why.
    func testAMissThatCameByItselfSaysWhy() {
        let text = SessionExplanation.text(for: session(present: 12, status: .unverified), at: later)
        XCTAssertTrue(text.contains("no answer by"), text)
        XCTAssertTrue(text.contains("12 of 50 minutes"), text)
        XCTAssertFalse(SessionExplanation.text(for: session(present: 0, status: .unverified), at: later).contains("Location"))
    }

    func testAMissISaidMyselfIsNotCalledNoAnswer() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "said-missed-tests"))
        defer { defaults.removePersistentDomain(forName: "said-missed-tests") }
        let answers = ResolutionStore(defaults: defaults, key: "answers"), missed = session(present: 12, status: .unverified)
        XCTAssertTrue(answers.resolveMissed(missed.id, classEnd: end, at: end.addingTimeInterval(60)))
        XCTAssertTrue(SessionExplanation.text(for: missed, at: end.addingTimeInterval(120), answers: answers).contains("add a note before"))
        let text = SessionExplanation.text(for: missed, at: later, answers: answers)
        XCTAssertTrue(text.contains("You said you missed this class"), text)
        XCTAssertFalse(text.contains("no answer"), text)
    }

    // MARK: Comments

    private func comment(_ id: String, by author: String, on item: String = "photo:sam_p", replyTo: String? = nil,
                         deleted: Bool = false) -> Comment {
        Comment(id: id, itemID: item, authorID: author, text: "hi", createdAt: start, replyToID: replyTo,
                deletedAt: deleted ? start : nil)
    }

    func testComposerBecomesYouveCommented() {
        let item = "photo:sam_p"
        XCTAssertEqual(CommentComposer.state(itemID: item, me: "alex", comments: []), .write)
        XCTAssertEqual(CommentComposer.state(itemID: item, me: nil, comments: []), .write)
        let mine = comment("c1", by: "alex")
        XCTAssertEqual(CommentComposer.state(itemID: item, me: "alex", comments: [comment("c0", by: "sam"), mine]),
                       .commented(mine))
        XCTAssertEqual(CommentComposer.state(itemID: "photo:other", me: "alex", comments: [mine]), .write)
        XCTAssertEqual(CommentComposer.state(itemID: item, me: "alex", comments: [comment("c1", by: "alex", deleted: true)]),
                       .deleted, "one per post: deleting doesn't free the slot")
        // My reply on my own post isn't my comment.
        XCTAssertEqual(CommentComposer.state(itemID: item, me: "sam", comments: [comment("r", by: "sam", replyTo: "c1")]),
                       .write)
    }

    func testOnlyThePhotographerSeesReplyOncePerComment() {
        let thread = CommentThread(comment: comment("c1", by: "alex"))
        XCTAssertTrue(CommentComposer.canReply(to: thread, me: "sam", postAuthorID: "sam"))
        XCTAssertFalse(CommentComposer.canReply(to: thread, me: "riley", postAuthorID: "sam"))
        XCTAssertFalse(CommentComposer.canReply(to: thread, me: "sam", postAuthorID: nil), "system posts")
        XCTAssertFalse(CommentComposer.canReply(to: CommentThread(comment: comment("c2", by: "sam")), me: "sam",
                                                postAuthorID: "sam"), "not to myself")
        let answered = CommentThread(comment: comment("c1", by: "alex"), reply: comment("r", by: "sam", replyTo: "c1"))
        XCTAssertFalse(CommentComposer.canReply(to: answered, me: "sam", postAuthorID: "sam"))
    }

    func testCounterTurnsOrangeAtNineAndRedAtTen() {
        XCTAssertEqual(CounterLevel(words: 8, limit: 10), .normal)
        XCTAssertEqual(CounterLevel(words: 9, limit: 10), .warning)
        XCTAssertEqual(CounterLevel(words: 10, limit: 10), .limit)
        XCTAssertEqual(CounterLevel(words: 12, limit: 10), .limit)
    }

    // MARK: Captions

    func testCaptionDraft() {
        var draft = CaptionDraft()
        XCTAssertTrue(draft.isValid, "a caption is optional")
        XCTAssertNil(draft.caption)
        XCTAssertNil(draft.inlineMessage)
        draft.text = "  front   row again 😎 "
        XCTAssertEqual(draft.wordCount, 3)
        XCTAssertEqual(draft.caption, "front row again 😎")
        XCTAssertEqual(draft.counterText, "3/10")
        draft.text = "one two three four five six seven eight nine ten eleven"
        XCTAssertFalse(draft.isValid)
        XCTAssertNil(draft.caption)
        XCTAssertEqual(draft.counterLevel, .limit)
        draft.text = "notes at bit.ly"
        XCTAssertFalse(draft.isValid)
        XCTAssertEqual(draft.inlineMessage, "No links in captions.")
        XCTAssertEqual(SocialErrorText.message(for: SocialError.invalidCaption(.containsLink)), "No links in captions.")
        XCTAssertEqual(SocialErrorText.message(for: SocialError.alreadyCommented("c")),
                       "One comment per post. You can still edit yours.")
    }

    func testReactionQuickRowIncludesTeasingEmoji() {
        XCTAssertTrue(ReactionBarModel.quick.contains("😂"))
    }
}
