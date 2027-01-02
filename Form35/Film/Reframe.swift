import CoreGraphics
import Foundation
import simd

/// Ausschnitt und Drehung in der Entwicklung. Das Seitenverhältnis bleibt das des Kleinbilds.
struct Reframe: Codable, Hashable, Sendable {
    static let zoomRange = 1.0...3.0
    static let rotationRange = -15.0...15.0

    /// Vergrößerung; 1 zeigt das ganze Bild.
    var zoom = 1.0
    /// Lage des Ausschnitts, −1…1 von Rand zu Rand des Spielraums.
    var x = 0.0
    var y = 0.0
    /// Drehung in Grad, im Uhrzeigersinn.
    var rotation = 0.0

    var isIdentity: Bool { zoom == 1 && x == 0 && y == 0 && rotation == 0 }

    var clamped: Reframe {
        Reframe(
            zoom: min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound),
            x: min(max(x, -1), 1), y: min(max(y, -1), 1),
            rotation: min(max(rotation, Self.rotationRange.lowerBound), Self.rotationRange.upperBound)
        )
    }
}

/// Parameter für den Ausschnitt-Durchgang: eine Abbildung von der Ausgabe auf die Quelle. Zwei `float4` wie im Shader.
struct ReframeUniforms: Equatable {
    /// Matrix zeilenweise: (m00, m01, m10, m11).
    var m = SIMD4<Float>(1, 0, 0, 1)
    /// Verschiebung (tx, ty).
    var t = SIMD4<Float>(0, 0, 0, 0)

    /// Wohin ein Punkt der Ausgabe (0…1) in der Quelle fällt.
    func source(for point: CGPoint) -> CGPoint {
        let u = Float(point.x)
        let v = Float(point.y)
        return CGPoint(x: CGFloat(m.x * u + m.y * v + t.x), y: CGFloat(m.z * u + m.w * v + t.y))
    }
}

enum ReframeMath {
    /// Beim Drehen wird so weit vergrößert, dass keine leere Ecke entsteht.
    static func cover(rotation degrees: Double, aspect: Double) -> Double {
        let angle = abs(degrees) * .pi / 180
        return cos(angle) + max(aspect, 1 / aspect) * sin(angle)
    }

    /// Die Abbildung für einen Ausschnitt. `aspect` ist Breite durch Höhe des Bilds.
    /// Der Ausschnitt bleibt immer vollständig im Bild, wie weit er auch verschoben wird.
    static func uniforms(_ raw: Reframe, aspect: Double) -> ReframeUniforms {
        let frame = raw.clamped
        let angle = frame.rotation * .pi / 180
        let scale = 1 / (frame.zoom * cover(rotation: frame.rotation, aspect: aspect))
        let c = cos(angle)
        let s = sin(angle)
        // Ausdehnung des gedrehten Ausschnitts in der Quelle; der Rest ist Spielraum zum Verschieben.
        let extentX = (aspect * abs(c) + abs(s)) * scale / aspect
        let extentY = (aspect * abs(s) + abs(c)) * scale
        let ox = frame.x * max(1 - extentX, 0) / 2
        let oy = frame.y * max(1 - extentY, 0) / 2
        return ReframeUniforms(
            m: SIMD4(Float(c * scale), Float(-s * scale / aspect), Float(aspect * s * scale), Float(c * scale)),
            t: SIMD4(
                Float(0.5 + ox - 0.5 * c * scale + 0.5 * s * scale / aspect),
                Float(0.5 + oy - 0.5 * aspect * s * scale - 0.5 * c * scale), 0, 0
            )
        )
    }
}

/// Helligkeitsverteilung eines Bilds, für die Anzeige neben den Reglern.
enum Histogram {
    /// Anteile je Helligkeitsstufe, die häufigste Stufe ist 1. Von dunkel nach hell.
    static func luminance(of image: CGImage, bins: Int = 64) -> [Double] {
        let width = 96
        let height = 144
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard bins > 0, let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return [] }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var counts = [Double](repeating: 0, count: bins)
        for value in pixels { counts[min(Int(value) * bins / 256, bins - 1)] += 1 }
        let peak = counts.max() ?? 0
        return peak > 0 ? counts.map { $0 / peak } : counts
    }
}
