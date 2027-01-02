import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum StereoMath {
    /// Der gemeinsame Ausschnitt mehrerer gleich großer Bilder. `offsets` nennt, wo die linke obere Ecke jedes Bilds
    /// im ersten liegt (Bildpunkte, y nach unten). Zurück kommt je Bild der Ausschnitt in dessen eigenen Bildpunkten;
    /// alle sind gleich groß. `nil`, wenn die Bilder sich zu wenig überdecken.
    static func commonCrops(size: CGSize, offsets: [CGPoint]) -> [CGRect]? {
        guard !offsets.isEmpty, size.width > 0, size.height > 0 else { return nil }
        var shared = CGRect(origin: .zero, size: size)
        for offset in offsets {
            shared = shared.intersection(CGRect(origin: CGPoint(x: offset.x.rounded(), y: offset.y.rounded()), size: size))
        }
        guard !shared.isNull, shared.width >= size.width * 0.5, shared.height >= size.height * 0.5 else { return nil }
        return offsets.map { CGRect(x: shared.minX - $0.x.rounded(), y: shared.minY - $0.y.rounded(), width: shared.width, height: shared.height) }
    }

    /// Reihenfolge eines Wackelbilds: hin und zurück, ohne die Enden doppelt zu zeigen.
    static func sweep(count: Int) -> [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }
        return Array(0..<count) + Array((1..<(count - 1)).reversed())
    }
}

/// Setzt Aufnahmen desselben Augenblicks aus benachbarten Blickwinkeln zu einem räumlichen Bild zusammen:
/// als Wackelbild oder als Anaglyphe für eine Rot-Cyan-Brille. Die Bilder werden dafür aufeinander gelegt,
/// sodass das Motiv in der Mitte stehen bleibt und nur der Raum dahinter und davor wandert.
enum StereoComposer {
    /// Wo `floating` im Bild `reference` liegt, in Bildpunkten mit y nach unten. Gemessen in der Bildmitte.
    static func offset(of floating: CGImage, relativeTo reference: CGImage) -> CGPoint? {
        let middle = CGRect(
            x: reference.width / 4, y: reference.height / 4, width: reference.width / 2, height: reference.height / 2
        )
        guard let a = reference.cropping(to: middle), let b = floating.cropping(to: middle) else { return nil }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: b, options: [:])
        let handler = VNImageRequestHandler(cgImage: a, options: [:])
        guard (try? handler.perform([request])) != nil,
              let transform = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform
        else { return nil }
        // Vision zählt von unten.
        return CGPoint(x: transform.tx, y: -transform.ty)
    }

    /// Bringt alle Bilder auf die Größe des ersten, legt sie aufeinander und schneidet auf das Gemeinsame zu.
    /// Lässt sich nichts ausrichten, kommen die Bilder nur gleich groß zurück.
    static func aligned(_ images: [CGImage]) -> [CGImage] {
        guard let first = images.first, images.count > 1 else { return images }
        let size = CGSize(width: first.width, height: first.height)
        let same = images.map { $0.width == first.width && $0.height == first.height ? $0 : (scaled($0, to: size) ?? $0) }
        let offsets = [CGPoint.zero] + same.dropFirst().map { offset(of: $0, relativeTo: first) ?? .zero }
        guard let crops = StereoMath.commonCrops(size: size, offsets: offsets) else { return same }
        return zip(same, crops).map { $0.cropping(to: $1) ?? $0 }
    }

    static func scaled(_ image: CGImage, to size: CGSize) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage()
    }

    private static func pixels(_ image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        guard let context = CGContext(
            data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    /// Anaglyphe: Rot aus dem linken Bild, Grün und Blau aus dem rechten. Beide müssen gleich groß sein.
    static func anaglyph(left: CGImage, right: CGImage) -> CGImage? {
        guard left.width == right.width, left.height == right.height,
              let l = pixels(left), var out = pixels(right)
        else { return nil }
        var index = 0
        while index < out.count {
            out[index] = l[index]
            out[index + 3] = 255
            index += 4
        }
        return out.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(
                data: buffer.baseAddress, width: left.width, height: left.height, bitsPerComponent: 8, bytesPerRow: left.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage()
        }
    }

    /// Wackelbild als GIF in Endlosschleife. Die Bilder werden dafür auf höchstens `longSide` verkleinert.
    static func gif(_ frames: [CGImage], delay: Double = 0.14, longSide: CGFloat = 1080) -> Data? {
        guard let first = frames.first, frames.count > 1 else { return nil }
        let scale = min(1, longSide / CGFloat(max(first.width, first.height)))
        let size = CGSize(width: (CGFloat(first.width) * scale).rounded(), height: (CGFloat(first.height) * scale).rounded())
        let order = StereoMath.sweep(count: frames.count)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, order.count, nil) else { return nil }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let timing = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
        for index in order {
            guard let frame = scale < 1 ? scaled(frames[index], to: size) : frames[index] else { return nil }
            CGImageDestinationAddImage(destination, frame, timing)
        }
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
