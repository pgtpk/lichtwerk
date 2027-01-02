import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import simd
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
    /// Der Bereich, auf den ausgerichtet wird, in Bildpunkten mit y nach unten: das Motiv, sonst die Bildmitte.
    /// Mindestens knapp die halbe Bildbreite, damit genug Struktur zum Messen da ist.
    static func anchor(in image: CGImage) -> CGRect {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let subject = FrameAnalyzer.subject(in: image) ?? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let w = min(max(subject.width, 0.45), 0.8) * width
        let h = min(max(subject.height, 0.45), 0.8) * height
        let x = min(max(subject.midX * width - w / 2, 0), width - w)
        let y = min(max(subject.midY * height - h / 2, 0), height - h)
        return CGRect(x: x, y: y, width: w, height: h).integral
    }

    /// Wo `floating` im Bild `reference` liegt, in Bildpunkten mit y nach unten. Gemessen im Bereich `region`.
    static func offset(of floating: CGImage, relativeTo reference: CGImage, in region: CGRect? = nil) -> CGPoint? {
        let middle = region ?? CGRect(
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

    /// Die Abbildung mit Drehung, Maßstab und Kippung, die `floating` im Bereich `region` auf `reference` legt.
    /// In Bildpunkten mit y nach oben, wie Vision und Core Image zählen.
    static func homography(of floating: CGImage, relativeTo reference: CGImage, in region: CGRect) -> simd_float3x3? {
        guard let a = reference.cropping(to: region), let b = floating.cropping(to: region) else { return nil }
        let request = VNHomographicImageRegistrationRequest(targetedCGImage: b, options: [:])
        let handler = VNImageRequestHandler(cgImage: a, options: [:])
        guard (try? handler.perform([request])) != nil,
              let warp = (request.results?.first as? VNImageHomographicAlignmentObservation)?.warpTransform
        else { return nil }
        // Vom Ausschnitt ins ganze Bild: hinein verschieben, abbilden, zurück verschieben.
        let ox = Float(region.minX)
        let oy = Float(CGFloat(reference.height) - region.maxY)
        let there = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(ox, oy, 1)))
        let back = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(-ox, -oy, 1)))
        return there * warp * back
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Bildet ein Bild ab und gibt es in unveränderter Größe zurück, dazu den Teil (y nach unten), den es sicher füllt.
    /// `nil`, wenn die Abbildung das Bild unbrauchbar verzerren würde.
    static func warped(_ image: CGImage, by matrix: simd_float3x3) -> (image: CGImage, valid: CGRect)? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint? {
            let p = matrix * SIMD3(Float(x), Float(y), 1)
            guard p.z.isFinite, abs(p.z) > 1e-6, p.z > 0 else { return nil }
            let point = CGPoint(x: CGFloat(p.x / p.z), y: CGFloat(p.y / p.z))
            // Mehr als ein Drittel des Bilds verschoben ist kein Ausrichten mehr.
            guard point.x.isFinite, point.y.isFinite, abs(point.x - x) < w * 0.35, abs(point.y - y) < h * 0.35 else { return nil }
            return point
        }
        guard let bl = map(0, 0), let br = map(w, 0), let tl = map(0, h), let tr = map(w, h),
              let filter = CIFilter(name: "CIPerspectiveTransform")
        else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgPoint: tl), forKey: "inputTopLeft")
        filter.setValue(CIVector(cgPoint: tr), forKey: "inputTopRight")
        filter.setValue(CIVector(cgPoint: br), forKey: "inputBottomRight")
        filter.setValue(CIVector(cgPoint: bl), forKey: "inputBottomLeft")
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        guard let output = filter.outputImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let result = context.createCGImage(output, from: full, format: .RGBA8, colorSpace: space)
        else { return nil }
        let left = max(bl.x, tl.x, 0).rounded(.up)
        let right = min(br.x, tr.x, w).rounded(.down)
        let bottom = max(bl.y, br.y, 0).rounded(.up)
        let top = min(tl.y, tr.y, h).rounded(.down)
        guard right - left > w * 0.5, top - bottom > h * 0.5 else { return nil }
        return (result, CGRect(x: left, y: h - top, width: right - left, height: top - bottom))
    }

    /// Wie verschieden zwei gleich große Bilder im Bereich `region` sind: mittlerer Abstand der Helligkeiten.
    static func difference(_ a: CGImage, _ b: CGImage, in region: CGRect) -> Double {
        func gray(_ image: CGImage) -> [UInt8]? {
            guard let part = image.cropping(to: region) else { return nil }
            let width = 96
            let height = max(8, Int((96 * region.height / max(region.width, 1)).rounded()))
            var pixels = [UInt8](repeating: 0, count: width * height)
            guard let context = CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return nil }
            context.interpolationQuality = .low
            context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
            return pixels
        }
        guard let x = gray(a), let y = gray(b), x.count == y.count, !x.isEmpty else { return .infinity }
        return zip(x, y).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(x.count)
    }

    /// Legt `floating` so auf `reference`, dass das Motiv im Bereich `region` stehen bleibt. Versucht Verschieben
    /// allein und die volle Abbildung in beiden Richtungen und nimmt, was am besten deckt; schlechter als
    /// unverändert wird es so nie.
    static func registered(_ floating: CGImage, to reference: CGImage, in region: CGRect) -> (image: CGImage, valid: CGRect) {
        let full = CGRect(x: 0, y: 0, width: reference.width, height: reference.height)
        var candidates: [simd_float3x3] = []
        if let shift = offset(of: floating, relativeTo: reference, in: region) {
            candidates.append(simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(Float(shift.x), Float(-shift.y), 1))))
        }
        if let warp = homography(of: floating, relativeTo: reference, in: region) {
            candidates.append(warp)
            candidates.append(warp.inverse)
        }
        var best = (image: floating, valid: full)
        var least = difference(reference, floating, in: region)
        for candidate in candidates {
            guard let result = warped(floating, by: candidate) else { continue }
            let rest = difference(reference, result.image, in: region)
            if rest < least {
                least = rest
                best = result
            }
        }
        return best
    }

    /// Bringt alle Bilder auf die Größe des ersten, legt sie am Motiv aufeinander und schneidet auf das Gemeinsame zu.
    /// Lässt sich nichts ausrichten, kommen die Bilder nur gleich groß zurück.
    static func aligned(_ images: [CGImage]) -> [CGImage] {
        guard let first = images.first, images.count > 1 else { return images }
        let size = CGSize(width: first.width, height: first.height)
        let same = images.map { $0.width == first.width && $0.height == first.height ? $0 : (scaled($0, to: size) ?? $0) }
        let region = anchor(in: first)
        var shared = CGRect(origin: .zero, size: size)
        var placed = [first]
        for other in same.dropFirst() {
            let result = registered(other, to: first, in: region)
            placed.append(result.image)
            shared = shared.intersection(result.valid)
        }
        guard !shared.isNull, shared.width >= size.width * 0.5, shared.height >= size.height * 0.5 else { return same }
        return placed.map { $0.cropping(to: shared) ?? $0 }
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

/// Räumliche Ansichten aus einer einzigen Aufnahme mit Tiefenkarte: Was näher liegt als die Schärfeebene, wandert
/// in die eine Richtung, was ferner liegt, in die andere. Die Schärfeebene selbst bleibt stehen.
enum DepthParallax {
    /// Größte Verschiebung als Anteil der Bildbreite.
    static let strength = 0.022

    /// Ansichten von links nach rechts. `focus` ist die normierte Disparität der Ebene, die stehen bleibt.
    static func frames(image: CGImage, depth: DepthMap, focus: Float, count: Int = 5) -> [CGImage] {
        let width = image.width
        let height = image.height
        guard count > 1, width > 1, height > 1 else { return [] }
        var source = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let reader = CGContext(
            data: &source, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return [] }
        reader.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let relief = relief(depth, width: width, height: height, focus: focus)
        return (0..<count).compactMap { index in
            let position = Double(index) / Double(count - 1) * 2 - 1
            let pixels = shifted(source, relief: relief, width: width, height: height, amount: position * strength * Double(width))
            return pixels.withUnsafeBytes { buffer -> CGImage? in
                guard let provider = CGDataProvider(data: Data(buffer) as CFData) else { return nil }
                return CGImage(
                    width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                    decode: nil, shouldInterpolate: true, intent: .defaultIntent
                )
            }
        }
    }

    /// Die Tiefe in der Größe des Bilds, geglättet hochgerechnet: Abstand zur Schärfeebene, −1…1.
    static func relief(_ depth: DepthMap, width: Int, height: Int, focus: Float) -> [Float] {
        let scale = depth.scale
        var out = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let fy = (Float(y) + 0.5) / Float(height) * Float(depth.height) - 0.5
            let y0 = min(max(Int(fy.rounded(.down)), 0), depth.height - 1)
            let y1 = min(y0 + 1, depth.height - 1)
            let ay = min(max(fy - Float(y0), 0), 1)
            for x in 0..<width {
                let fx = (Float(x) + 0.5) / Float(width) * Float(depth.width) - 0.5
                let x0 = min(max(Int(fx.rounded(.down)), 0), depth.width - 1)
                let x1 = min(x0 + 1, depth.width - 1)
                let ax = min(max(fx - Float(x0), 0), 1)
                let top = depth.values[y0 * depth.width + x0] * (1 - ax) + depth.values[y0 * depth.width + x1] * ax
                let bottom = depth.values[y1 * depth.width + x0] * (1 - ax) + depth.values[y1 * depth.width + x1] * ax
                let value = min(max((top * (1 - ay) + bottom * ay) / scale, 0), 1)
                out[y * width + x] = min(max(value - focus, -1), 1)
            }
        }
        return out
    }

    /// Verschiebt jede Zeile je nach Tiefe. Gelesen wird an der Zielstelle; so entstehen keine Löcher.
    static func shifted(_ source: [UInt8], relief: [Float], width: Int, height: Int, amount: Double) -> [UInt8] {
        var out = source
        let reach = Float(amount)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                let position = min(max(Float(x) + reach * relief[row + x], 0), Float(width - 1))
                let x0 = Int(position)
                let x1 = min(x0 + 1, width - 1)
                let a = position - Float(x0)
                let from0 = (row + x0) * 4
                let from1 = (row + x1) * 4
                let to = (row + x) * 4
                for channel in 0..<3 {
                    out[to + channel] = UInt8(Float(source[from0 + channel]) * (1 - a) + Float(source[from1 + channel]) * a + 0.5)
                }
            }
        }
        return out
    }
}
