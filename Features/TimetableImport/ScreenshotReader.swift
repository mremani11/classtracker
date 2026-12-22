import UIKit
import Vision
import ImageIO
import ClassDomain

/// Reads the text in a picture on the phone with Apple's text recognition (Vision). Nothing is uploaded
/// and the picture isn't kept: only the words and where they are go on to `ScreenshotTimetable`.
enum ScreenshotReader {
    enum ReadError: Error { case notAPicture }

    /// The classes in a screenshot.
    static func classes(in data: Data) async throws -> TimetableImportResult {
        try await Task.detached(priority: .userInitiated) {
            ScreenshotTimetable.read(try lines(in: data))
        }.value
    }

    /// Recognised lines with their positions in pixels, y down.
    static func lines(in data: Data) throws -> [RecognizedLine] {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else { throw ReadError.notAPicture }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Course codes and times aren't words: language correction would "fix" them.
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation), options: [:])
            .perform([request])
        let sideways = [.left, .right, .leftMirrored, .rightMirrored].contains(image.imageOrientation)
        let width = Double(sideways ? cgImage.height : cgImage.width)
        let height = Double(sideways ? cgImage.width : cgImage.height)
        return (request.results ?? []).compactMap { line($0, width: width, height: height) }
    }

    private static func line(_ observation: VNRecognizedTextObservation, width: Double, height: Double) -> RecognizedLine? {
        guard let best = observation.topCandidates(1).first else { return nil }
        /// Vision counts from the bottom left, 0…1.
        func box(_ r: CGRect) -> TextBox {
            TextBox(x: Double(r.minX) * width, y: (1 - Double(r.maxY)) * height,
                    width: Double(r.width) * width, height: Double(r.height) * height)
        }
        let text = best.string
        var words: [RecognizedWord] = []
        for part in text.split(whereSeparator: \.isWhitespace) {
            guard let found = try? best.boundingBox(for: part.startIndex..<part.endIndex) else {
                words = []
                break
            }
            words.append(RecognizedWord(text: String(part), box: box(found.boundingBox)))
        }
        return RecognizedLine(text: text, box: box(observation.boundingBox), confidence: Double(best.confidence), words: words)
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
