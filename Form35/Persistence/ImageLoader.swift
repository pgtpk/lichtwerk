import AVFoundation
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

/// Liest die Tiefenkarte, die die Kamera in die Originaldatei gelegt hat.
enum DepthLoader {
    /// Die Karte als Disparität, aufrecht gedreht wie das Bild. `nil`, wenn die Datei keine Tiefe enthält.
    static func load(url: URL) -> DepthMap? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let raw = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDisparity)
            ?? CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDepth)
        guard let info = raw as? [AnyHashable: Any],
              var depth = try? AVDepthData(fromDictionaryRepresentation: info)
        else { return nil }
        if depth.depthDataType != kCVPixelFormatType_DisparityFloat32 {
            depth = depth.converting(toDepthDataType: kCVPixelFormatType_DisparityFloat32)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let number = properties?[kCGImagePropertyOrientation] as? NSNumber,
           let orientation = CGImagePropertyOrientation(rawValue: number.uint32Value), orientation != .up {
            depth = depth.applyingExifOrientation(orientation)
        }
        let buffer = depth.depthDataMap
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer), width > 0, height > 0 else { return nil }
        var values = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            for x in 0..<width {
                let value = row[x]
                // Lücken der Messung zählen als unendlich fern.
                values[y * width + x] = value.isFinite ? max(value, 0) : 0
            }
        }
        return DepthMap(width: width, height: height, values: values)
    }
}
