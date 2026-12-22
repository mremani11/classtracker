import XCTest
@testable import ClassDomain

/// The bet's finger signature (stage 8): normalised strokes in a small binary encoding.
final class SignatureStrokesTests: XCTestCase {
    private func wave(points: Int, offset: Double = 0) -> [SignatureStrokes.Point] {
        (0..<points).map { i in
            let t = Double(i) / Double(max(points - 1, 1))
            return .init(x: t, y: 0.5 + 0.4 * sin(t * 12 + offset))
        }
    }

    func testEncodeDecodeRoundTrip() throws {
        let strokes = SignatureStrokes(strokes: [wave(points: 40), [.init(x: 0.25, y: 0.75)], wave(points: 7, offset: 1)])
        let data = try strokes.encoded()
        XCTAssertEqual(data.first, SignatureStrokes.formatVersion)
        let back = try SignatureStrokes(encoded: data)
        XCTAssertEqual(back.strokes.count, 3)
        XCTAssertEqual(back.strokes.map(\.count), [40, 1, 7])
        for (a, b) in zip(strokes.strokes.joined(), back.strokes.joined()) {
            XCTAssertEqual(a.x, b.x, accuracy: 1.0 / 65_535)
            XCTAssertEqual(a.y, b.y, accuracy: 1.0 / 65_535)
        }
        // Encoding the decoded strokes again gives the same bytes.
        XCTAssertEqual(try back.encoded(), data)
    }

    func testARoundTripIsExact() throws {
        // Points snap to the encoding's grid when made, so what friends load equals what was signed.
        let strokes = SignatureStrokes(strokes: [wave(points: 60, offset: 0.3)])
        XCTAssertEqual(try SignatureStrokes(encoded: strokes.encoded()), strokes)
    }

    func testPointsAreClampedIntoTheBox() throws {
        let strokes = SignatureStrokes(strokes: [[.init(x: -0.2, y: 1.7), .init(x: .nan, y: 0.5)]])
        let back = try SignatureStrokes(encoded: strokes.encoded())
        XCTAssertEqual(back.strokes[0][0], .init(x: 0, y: 1))
        XCTAssertEqual(back.strokes[0][1].x, 0)
    }

    func testEmptyStrokesAreDropped() throws {
        let strokes = SignatureStrokes(strokes: [[], wave(points: 3), []])
        XCTAssertEqual(strokes.strokes.count, 1)
        XCTAssertTrue(SignatureStrokes(strokes: []).isEmpty)
    }

    func testSizeCap() throws {
        XCTAssertLessThanOrEqual(SignatureStrokes.maxEncodedBytes, 8 * 1024)
        let huge = SignatureStrokes(strokes: [wave(points: 2_500)])
        XCTAssertGreaterThan(huge.encodedSize, SignatureStrokes.maxEncodedBytes)
        XCTAssertThrowsError(try huge.encoded()) {
            XCTAssertEqual($0 as? SignatureStrokes.EncodingError, .tooLarge(bytes: huge.encodedSize,
                                                                             limit: SignatureStrokes.maxEncodedBytes))
        }
        // Thinning keeps the shape (every stroke, its first and last points) and fits.
        let thin = huge.fitting()
        XCTAssertLessThanOrEqual(thin.encodedSize, SignatureStrokes.maxEncodedBytes)
        XCTAssertNoThrow(try thin.encoded())
        XCTAssertEqual(thin.strokes.first?.first, huge.strokes.first?.first)
        XCTAssertEqual(thin.strokes.first?.last, huge.strokes.first?.last)
        // Small ones are left alone.
        let small = SignatureStrokes(strokes: [wave(points: 50)])
        XCTAssertEqual(small.fitting(), small)
    }

    func testManyStrokesStillFit() throws {
        let many = SignatureStrokes(strokes: (0..<3_000).map { i in [.init(x: Double(i % 100) / 100, y: 0.5)] })
        let thin = many.fitting()
        XCTAssertLessThanOrEqual(thin.encodedSize, SignatureStrokes.maxEncodedBytes)
        XCTAssertFalse(thin.isEmpty)
    }

    func testBadBytesAreRefused() {
        XCTAssertThrowsError(try SignatureStrokes(encoded: Data()))
        XCTAssertThrowsError(try SignatureStrokes(encoded: Data([9, 0, 1, 0, 1, 0, 0, 0, 0])), "unknown version")
        XCTAssertThrowsError(try SignatureStrokes(encoded: Data([1, 0, 1, 0, 2, 0, 0, 0, 0])), "truncated")
        XCTAssertThrowsError(try SignatureStrokes(encoded: Data([1, 0, 0, 7])), "trailing bytes")
        XCTAssertThrowsError(try SignatureStrokes(encoded: Data(repeating: 1, count: SignatureStrokes.maxEncodedBytes + 1)))
    }

    func testCodableUsesTheCompactBytes() throws {
        let strokes = SignatureStrokes(strokes: [wave(points: 5)])
        let back = try JSONDecoder().decode(SignatureStrokes.self, from: JSONEncoder().encode(strokes))
        XCTAssertEqual(try back.encoded(), try strokes.encoded())
    }

    // MARK: On the signature

    func testOldDateOnlySignaturesStillLoad() throws {
        let old = Data(#"{"memberID":"sam","signedAt":0,"effectiveFrom":100}"#.utf8)
        let s = try JSONDecoder().decode(AgreementSignature.self, from: old)
        XCTAssertEqual(s.memberID, "sam")
        XCTAssertNil(s.strokes)
    }

    func testASignatureCarriesItsStrokes() throws {
        let strokes = SignatureStrokes(strokes: [wave(points: 20)])
        let s = AgreementSignature(memberID: "sam", signedAt: at(2026, 12, 15), effectiveFrom: at(2026, 12, 21),
                                   strokes: strokes)
        let back = try JSONDecoder().decode(AgreementSignature.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.strokes?.strokes.count, 1)
    }

    func testSigningWithStrokes() throws {
        let settings = GroupSettings(agreement: Agreement(text: "Coffee"), season: nil)
        let strokes = SignatureStrokes(strokes: [wave(points: 20)])
        let s = try XCTUnwrap(Bet.sign(by: "sam", memberIDs: ["sam"], existing: [], settings: settings,
                                       strokes: strokes, at: at(2026, 12, 15), calendar: newYork))
        XCTAssertEqual(s.strokes, strokes)
        let huge = SignatureStrokes(strokes: [wave(points: 2_500)])
        XCTAssertThrowsError(try Bet.sign(by: "sam", memberIDs: ["sam"], existing: [], settings: settings,
                                          strokes: huge, at: at(2026, 12, 15), calendar: newYork)) {
            XCTAssertEqual($0 as? SocialError, .signatureTooLarge)
        }
    }
}
