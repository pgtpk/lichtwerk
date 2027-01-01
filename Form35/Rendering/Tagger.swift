import CoreGraphics
import Foundation
@preconcurrency import Vision

/// Erkennt Motive mit der Bilderkennung des Geräts. Nichts verlässt das iPhone.
enum Tagger {
    /// Tags für ein Bild, oder `nil`, wenn die Erkennung nicht laufen konnte.
    static func classify(_ image: CGImage) -> [String]? {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        // Nur Treffer, bei denen die Erkennung selten danebenliegt.
        let hits = (request.results ?? [])
            .filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) }
            .map { (identifier: $0.identifier, confidence: $0.confidence) }
        return ShotTags.pick(from: hits)
    }

    /// Alle Begriffe, die die Bilderkennung dieses Systems kennt.
    static func knownIdentifiers() -> [String] {
        (try? VNClassifyImageRequest().supportedIdentifiers()) ?? []
    }
}
