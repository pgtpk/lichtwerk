import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

enum LongExposureError: LocalizedError {
    case unreadableFrame
    case sizeMismatch
    case empty
    case encodingFailed

    var errorDescription: String? { "Die Langzeitbelichtung ließ sich nicht zusammenrechnen." }
}

/// Rechnet mehrere Einzelbilder zu einer Langzeitbelichtung zusammen.
///
/// Die Kamera belichtet höchstens so lange, wie ihr Format erlaubt. Längere Zeiten entstehen deshalb
/// aus mehreren aufeinanderfolgenden Aufnahmen, deren Mittelwert in linearem Licht gebildet wird:
/// Bewegtes verwischt, Ruhendes bleibt scharf, das Rauschen sinkt. Zwischen den Einzelbildern liegt
/// eine kurze Pause; schnelle Lichtspuren können deshalb leicht gestrichelt erscheinen.
final class LongExposureStacker {
    /// Längste Seite des Ergebnisses. Hält den Speicherbedarf des Zwischenbilds in Grenzen.
    static let maximumSide = 4032

    private let context = CIContext(options: [.cacheIntermediates: false])
    private var mean: CGImage?
    private(set) var count = 0

    /// Nimmt ein Einzelbild als Datei entgegen, aufrecht gedreht und auf die größte Seite begrenzt.
    func add(_ data: Data) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maximumSide
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw LongExposureError.unreadableFrame }
        try add(frame)
    }

    /// Laufender Mittelwert: neu = alt + (Bild − alt) / Anzahl. Gerechnet in linearem Licht mit halber Gleitkommagenauigkeit.
    func add(_ frame: CGImage) throws {
        guard let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { throw LongExposureError.encodingFailed }
        var image = CIImage(cgImage: frame)
        if let mean {
            guard mean.width == frame.width, mean.height == frame.height else { throw LongExposureError.sizeMismatch }
            let blend = CIFilter.dissolveTransition()
            blend.inputImage = CIImage(cgImage: mean)
            blend.targetImage = image
            blend.time = Float(1.0 / Double(count + 1))
            guard let output = blend.outputImage else { throw LongExposureError.encodingFailed }
            image = output
        }
        let extent = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        guard let rendered = context.createCGImage(image, from: extent, format: .RGBAh, colorSpace: linear) else {
            throw LongExposureError.encodingFailed
        }
        mean = rendered
        count += 1
    }

    /// Das zusammengerechnete Bild als Datei: HEIF, wo das Gerät es schreiben kann, sonst JPEG.
    func finish() throws -> (data: Data, fileExtension: String, width: Int, height: Int) {
        guard let mean else { throw LongExposureError.empty }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3) else { throw LongExposureError.encodingFailed }
        let image = CIImage(cgImage: mean)
        if let heif = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space, options: [:]) {
            return (heif, "heic", mean.width, mean.height)
        }
        if let jpeg = context.jpegRepresentation(of: image, colorSpace: space, options: [:]) {
            return (jpeg, "jpg", mean.width, mean.height)
        }
        throw LongExposureError.encodingFailed
    }
}
