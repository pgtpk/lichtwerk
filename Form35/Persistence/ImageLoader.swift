import CoreGraphics
import Foundation
import ImageIO

/// CGImage ist unveränderlich; die Hülle erlaubt die Übergabe zwischen Tasks.
struct SendableImage: @unchecked Sendable {
    let cgImage: CGImage
}

enum ImageLoader {
    /// Lädt ein verkleinertes, aufrecht gedrehtes Bild und schneidet es auf den gespeicherten Ausschnitt zu.
    /// `maxPixelSize` gilt für die lange Seite des Ergebnisses. Vergrößert wird nie.
    static func load(url: URL, crop: CropRect?, maxPixelSize: Int) -> SendableImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let scale = crop.map { 1 / max($0.height, $0.width, 0.01) } ?? 1
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(Double(maxPixelSize) * scale)
        ]
        guard let full = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        guard let crop else { return SendableImage(cgImage: full) }
        let rect = CGRect(
            x: crop.x * Double(full.width),
            y: crop.y * Double(full.height),
            width: crop.width * Double(full.width),
            height: crop.height * Double(full.height)
        ).integral
        guard let cropped = full.cropping(to: rect) else { return nil }
        return SendableImage(cgImage: cropped)
    }
}
