import CoreGraphics
import Foundation
import Vision

/// Schaut sich eine Aufnahme an, um den Ausschnitt vorzuschlagen: Schieflage aus den Kanten, Motiv über Vision.
/// Beides läuft auf dem Gerät.
enum FrameAnalyzer {
    /// Helligkeiten eines Bilds, verkleinert, zeilenweise von oben.
    static func luminance(of image: CGImage, longSide: Int = 320) -> (pixels: [UInt8], width: Int, height: Int)? {
        let scale = Double(longSide) / Double(max(image.width, image.height, 1))
        let width = max(16, Int((Double(image.width) * scale).rounded()))
        let height = max(16, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (pixels, width, height)
    }

    static func tilt(of image: CGImage) -> Double? {
        guard let gray = luminance(of: image) else { return nil }
        return Straighten.tilt(pixels: gray.pixels, width: gray.width, height: gray.height)
    }

    /// Wo das Motiv liegt, 0…1 mit Ursprung oben links. `nil`, wenn Vision keines findet.
    static func subject(in image: CGImage) -> CGRect? {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil,
              let objects = (request.results?.first)?.salientObjects, !objects.isEmpty
        else { return nil }
        let union = objects.map(\.boundingBox).reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull else { return nil }
        // Vision zählt von unten.
        return CGRect(x: union.minX, y: 1 - union.maxY, width: union.width, height: union.height)
    }
}
