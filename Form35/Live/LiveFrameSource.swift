import CoreImage
import CoreVideo
import Foundation

/// Macht aus dem Sucherbild der Kamera kleine JPEG-Bilder für den Monitor: nur der Leuchtrahmen,
/// einige Male pro Sekunde, und nur solange ein Monitor verbunden ist.
final class LiveFrameSource: @unchecked Sendable {
    /// Längste Seite des übertragenen Bilds.
    static let longSide: CGFloat = 720
    private static let interval: TimeInterval = 0.11

    private let queue = DispatchQueue(label: "form35.live.frames", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var enabled = false
    private var busy = false
    private var lastRun: TimeInterval = 0
    private var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var handler: (@Sendable (Data) -> Void)?

    func setHandler(_ handler: @escaping @Sendable (Data) -> Void) {
        lock.withLock { self.handler = handler }
    }

    func setEnabled(_ value: Bool) {
        lock.withLock { enabled = value }
    }

    /// Der Leuchtrahmen im Sensorbild (0…1, Ursprung oben links).
    func setCrop(_ rect: CGRect) {
        lock.withLock { crop = rect }
    }

    /// Wird für jedes Sucherbild aufgerufen. Läuft noch eine Umwandlung, wird das Bild übersprungen:
    /// Der Monitor bekommt lieber weniger Bilder als veraltete.
    func consider(_ pixelBuffer: CVPixelBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        let job: (crop: CGRect, handler: (@Sendable (Data) -> Void)?)? = lock.withLock {
            guard enabled, !busy, now - lastRun >= Self.interval else { return nil }
            busy = true
            lastRun = now
            return (crop, handler)
        }
        guard let job else { return }
        let frame = Frame(buffer: pixelBuffer)
        queue.async {
            let data = Self.encode(frame.buffer, crop: job.crop, context: self.context)
            self.lock.withLock { self.busy = false }
            if let data { job.handler?(data) }
        }
    }

    /// Schneidet den Rahmen aus, verkleinert und packt als JPEG.
    static func encode(_ buffer: CVPixelBuffer, crop: CGRect, context: CIContext) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer)
        let extent = image.extent
        // Core Image zählt von unten, der Rahmen von oben.
        let rect = CGRect(
            x: extent.minX + crop.minX * extent.width,
            y: extent.minY + (1 - crop.maxY) * extent.height,
            width: crop.width * extent.width, height: crop.height * extent.height
        ).intersection(extent)
        guard rect.width >= 2, rect.height >= 2 else { return nil }
        let scale = min(1, longSide / max(rect.width, rect.height))
        let output = image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return context.jpegRepresentation(
            of: output, colorSpace: space,
            options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.55]
        )
    }

    private struct Frame: @unchecked Sendable {
        let buffer: CVPixelBuffer
    }
}
