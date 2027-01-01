import UIKit
import Vision

/// Reads a receipt photo on the phone. Nothing is uploaded, and nothing is saved until you check it.
enum ReceiptScanner {
    static func read(_ image: UIImage) async -> ReceiptFigures {
        guard let cgImage = image.cgImage else { return ReceiptFigures() }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([request])
            let words = (request.results ?? []).compactMap { box -> (text: String, box: CGRect)? in
                box.topCandidates(1).first.map { ($0.string, box.boundingBox) }
            }
            return ReceiptParser.parse(rows(words))
        }.value
    }

    /// Text on the same height is one row: the label on the left, its amount on the right.
    private static func rows(_ words: [(text: String, box: CGRect)]) -> [String] {
        var rows: [[(text: String, box: CGRect)]] = []
        for word in words.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.first, abs(last.box.midY - word.box.midY) < max(last.box.height, word.box.height) * 0.5 {
                rows[rows.count - 1].append(word)
            } else {
                rows.append([word])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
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
