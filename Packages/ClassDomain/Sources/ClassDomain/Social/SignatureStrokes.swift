import Foundation

/// A finger signature on the bet (stage 8): strokes of points normalised to the unit square
/// (0…1 on both axes, origin top-left), so it redraws at any size.
///
/// **Encoding** (`encoded()`), big-endian, at most `maxEncodedBytes`:
///
/// | bytes | meaning |
/// | --- | --- |
/// | 1 | `formatVersion` (1) |
/// | 2 | stroke count |
/// | per stroke: 2 | point count (≥ 1) |
/// | per point: 2 + 2 | x and y, scaled to 0…65 535 |
///
/// So a point costs 4 bytes: about 1 990 points fit. Draw screens should call `fitting()` before
/// signing, which thins long strokes so the signature always fits.
public struct SignatureStrokes: Sendable, Hashable {
    public struct Point: Sendable, Hashable {
        public let x: Double
        public let y: Double

        /// Clamped into 0…1 (NaN becomes 0) and snapped to the encoding's 65 535-step grid, so a
        /// signature decoded from its bytes equals the one that was drawn.
        public init(x: Double, y: Double) {
            self.x = Self.snap(x)
            self.y = Self.snap(y)
        }

        static func snap(_ v: Double) -> Double {
            let clamped = v.isNaN ? 0 : min(max(v, 0), 1)
            return (clamped * SignatureStrokes.scale).rounded() / SignatureStrokes.scale
        }
    }

    public enum EncodingError: Error, Sendable, Hashable {
        /// The encoding would be `bytes` long, over `limit`.
        case tooLarge(bytes: Int, limit: Int)
        /// The bytes are not a signature this build can read.
        case malformed
    }

    public static let formatVersion: UInt8 = 1
    /// The app's cap on the encoded form. The Firestore rules allow up to 8 192 bytes.
    public static let maxEncodedBytes = 8_000
    static let scale = 65_535.0

    /// Non-empty strokes, in drawing order.
    public private(set) var strokes: [[Point]]

    /// Empty strokes are dropped.
    public init(strokes: [[Point]]) {
        self.strokes = strokes.filter { !$0.isEmpty }
    }

    public var isEmpty: Bool { strokes.isEmpty }

    /// The length of `encoded()`, without encoding.
    public var encodedSize: Int {
        3 + strokes.reduce(0) { $0 + 2 + 4 * $1.count }
    }

    /// The compact bytes. Throws `EncodingError.tooLarge` over `maxEncodedBytes`.
    public func encoded() throws -> Data {
        let size = encodedSize
        guard size <= Self.maxEncodedBytes else {
            throw EncodingError.tooLarge(bytes: size, limit: Self.maxEncodedBytes)
        }
        var data = Data(capacity: size)
        data.append(Self.formatVersion)
        Self.append(UInt16(strokes.count), to: &data)
        for stroke in strokes {
            Self.append(UInt16(stroke.count), to: &data)
            for p in stroke {
                Self.append(UInt16((p.x * Self.scale).rounded()), to: &data)
                Self.append(UInt16((p.y * Self.scale).rounded()), to: &data)
            }
        }
        return data
    }

    /// Reads `encoded()` bytes. Throws `EncodingError` on anything else (unknown version,
    /// truncated or trailing bytes, an empty stroke, over `maxEncodedBytes`).
    public init(encoded data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count <= Self.maxEncodedBytes else {
            throw EncodingError.tooLarge(bytes: bytes.count, limit: Self.maxEncodedBytes)
        }
        var index = 0
        func u8() throws -> UInt8 {
            guard index < bytes.count else { throw EncodingError.malformed }
            defer { index += 1 }
            return bytes[index]
        }
        func u16() throws -> UInt16 {
            let hi = UInt16(try u8()), lo = UInt16(try u8())
            return hi << 8 | lo
        }
        guard try u8() == Self.formatVersion else { throw EncodingError.malformed }
        let strokeCount = Int(try u16())
        var strokes: [[Point]] = []
        strokes.reserveCapacity(strokeCount)
        for _ in 0..<strokeCount {
            let pointCount = Int(try u16())
            guard pointCount > 0 else { throw EncodingError.malformed }
            var stroke: [Point] = []
            stroke.reserveCapacity(pointCount)
            for _ in 0..<pointCount {
                let x = Double(try u16()) / Self.scale, y = Double(try u16()) / Self.scale
                stroke.append(Point(x: x, y: y))
            }
            strokes.append(stroke)
        }
        guard index == bytes.count else { throw EncodingError.malformed }
        self.strokes = strokes
    }

    /// A copy that fits `maxEncodedBytes`: itself when it already fits; otherwise every stroke
    /// is thinned (every n-th point, always keeping its first and last), and if even that is too
    /// big, the last strokes are dropped.
    public func fitting() -> SignatureStrokes {
        if encodedSize <= Self.maxEncodedBytes { return self }
        let longest = strokes.map(\.count).max() ?? 0
        var step = 2
        while step < longest {
            let thinned = SignatureStrokes(strokes: strokes.map { Self.thin($0, step: step) })
            if thinned.encodedSize <= Self.maxEncodedBytes { return thinned }
            step += 1
        }
        // Only first and last points left in each stroke: keep the strokes that fit.
        var kept = SignatureStrokes(strokes: [])
        for stroke in strokes {
            let ends = Self.thin(stroke, step: max(stroke.count, 2))
            guard kept.encodedSize + 2 + 4 * ends.count <= Self.maxEncodedBytes else { break }
            kept.strokes.append(ends)
        }
        return kept
    }

    /// Every `step`-th point, plus the last one.
    static func thin(_ stroke: [Point], step: Int) -> [Point] {
        guard stroke.count > 2, step > 1 else { return stroke }
        var out = stride(from: 0, to: stroke.count, by: step).map { stroke[$0] }
        if let last = stroke.last, (stroke.count - 1) % step != 0 { out.append(last) }
        return out
    }

    static func append(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value >> 8))
        data.append(UInt8(value & 0xFF))
    }
}

/// Encoded as its compact bytes (base64 in JSON).
extension SignatureStrokes: Codable {
    public init(from decoder: Decoder) throws {
        try self.init(encoded: try decoder.singleValueContainer().decode(Data.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(try encoded())
    }
}
