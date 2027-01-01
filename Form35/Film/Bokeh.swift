import CoreGraphics
import Foundation
import simd

/// Die Tiefenkarte einer Aufnahme: Disparität in 1/m, zeilenweise von oben links, aufrecht wie das Bild.
/// Größere Werte liegen näher an der Kamera. Die Karte ist deutlich gröber als das Foto.
struct DepthMap: Equatable, Sendable {
    let width: Int
    let height: Int
    let values: [Float]

    init?(width: Int, height: Int, values: [Float]) {
        guard width > 0, height > 0, values.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.values = values
    }

    /// Derselbe Ausschnitt, der auch aus dem Foto geschnitten wird.
    func cropped(to crop: CropRect) -> DepthMap {
        let x0 = min(max(Int((crop.x * Double(width)).rounded()), 0), width - 1)
        let y0 = min(max(Int((crop.y * Double(height)).rounded()), 0), height - 1)
        let w = min(max(Int((crop.width * Double(width)).rounded()), 1), width - x0)
        let h = min(max(Int((crop.height * Double(height)).rounded()), 1), height - y0)
        var out = [Float]()
        out.reserveCapacity(w * h)
        for y in y0..<(y0 + h) {
            out.append(contentsOf: values[(y * width + x0)..<(y * width + x0 + w)])
        }
        return DepthMap(width: w, height: h, values: out) ?? self
    }

    /// Disparität an einer Stelle des Bilds (0…1), als Median eines kleinen Felds, damit ein Ausreißer nichts verschiebt.
    func disparity(at point: CGPoint) -> Float {
        let cx = min(max(Int(point.x * CGFloat(width)), 0), width - 1)
        let cy = min(max(Int(point.y * CGFloat(height)), 0), height - 1)
        let reach = max(1, min(width, height) / 40)
        var window = [Float]()
        for y in max(0, cy - reach)...min(height - 1, cy + reach) {
            for x in max(0, cx - reach)...min(width - 1, cx + reach) {
                window.append(values[y * width + x])
            }
        }
        window.sort()
        return window[window.count / 2]
    }

    /// Bezugswert für die Normierung: die größte Disparität, mindestens 1/m.
    /// Die Untergrenze verhindert, dass eine flache, ferne Szene künstlich Tiefe bekommt.
    var scale: Float { max(values.max() ?? 1, 1) }

    func normalized(_ value: Float) -> Float { min(max(value / scale, 0), 1) }

    /// Die Karte als Bytes 0…255 für die Textur.
    func normalizedBytes() -> [UInt8] {
        let scale = scale
        return values.map { UInt8((min(max($0 / scale, 0), 1) * 255).rounded()) }
    }
}

/// Parameter für den Unschärfe-Durchgang. Zwei `float4`, in Reihenfolge und Typ wie im Shader.
struct BokehUniforms: Equatable {
    /// Schärfeebene (normierte Disparität), größter Radius als Anteil der Bildbreite, Toleranz, Verstärkung.
    var a = SIMD4<Float>()
    /// Seitenverhältnis Breite/Höhe, Randbetonung der Scheiben, Betonung der Lichter, Bildbreite in Pixeln.
    var b = SIMD4<Float>()
}

/// Die Rechnung hinter der Schärfentiefe. Der Shader rechnet dasselbe je Bildpunkt.
enum BokehMath {
    /// Größter Unschärfekreis bei ganz offener Blende, als Anteil der Bildbreite.
    static let maximumRadius = 0.035
    /// So weit darf ein Punkt von der Schärfeebene abweichen und bleibt scharf (normierte Disparität).
    static let tolerance = 0.03
    /// Ab einer Abweichung von 1/gain ist die größte Unschärfe erreicht.
    static let gain = 2.0

    /// Wie weit die Blende die Unschärfe öffnet: 1 bei ƒ1.4, praktisch 0 bei ƒ16.
    static func amount(aperture: Double?) -> Double {
        let stop = max(aperture ?? LensProfile.referenceAperture, 1.4)
        return min(max((1.4 / stop - 0.0875) / 0.9125, 0), 1)
    }

    /// Radius des Unschärfekreises als Anteil der Bildbreite.
    static func radius(disparity: Double, focus: Double, aperture: Double?) -> Double {
        let away = max(abs(disparity - focus) - tolerance, 0)
        return min(away * gain, 1) * maximumRadius * amount(aperture: aperture)
    }

    /// Parameter für den Shader, oder `nil`, wenn bei dieser Blende und Bildgröße nichts sichtbar unscharf würde.
    static func uniforms(aperture: Double?, lens: LensProfile, focus: Float, width: Int, height: Int) -> BokehUniforms? {
        let radius = maximumRadius * amount(aperture: aperture)
        guard width > 0, height > 0, radius * Double(width) >= 0.75 else { return nil }
        // Kontrastreiche Objektive zeichnen Scheiben mit hellem Rand, überstrahlende lassen Lichter stärker leuchten.
        let rim = lens.id == LensProfile.neutral.id ? 0 : min(max(0.3 + 2 * lens.microcontrast, 0), 1.2)
        let glow = 2 + 8 * lens.bloom
        return BokehUniforms(
            a: SIMD4(focus, Float(radius), Float(tolerance), Float(gain)),
            b: SIMD4(Float(width) / Float(height), Float(rim), Float(glow), Float(width))
        )
    }
}
