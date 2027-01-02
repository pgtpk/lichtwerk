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
    /// Vierteldrehungen im Uhrzeigersinn. Fehlt in älteren Aufnahmen und heißt dann: keine.
    var turns: Int?

    /// Vierteldrehungen, 0…3.
    var quarter: Int { (((turns ?? 0) % 4) + 4) % 4 }
    /// Ob das Bild nach dem Drehen quer statt hoch steht (oder umgekehrt).
    var swapsSides: Bool { quarter % 2 == 1 }

    var isIdentity: Bool { zoom == 1 && x == 0 && y == 0 && rotation == 0 && quarter == 0 }

    var clamped: Reframe {
        Reframe(
            zoom: min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound),
            x: min(max(x, -1), 1), y: min(max(y, -1), 1),
            rotation: min(max(rotation, Self.rotationRange.lowerBound), Self.rotationRange.upperBound),
            turns: quarter == 0 ? nil : quarter
        )
    }

    /// Um eine Vierteldrehung im Uhrzeigersinn weiter.
    var turned: Reframe {
        var next = self
        next.turns = (quarter + 1) % 4
        return next.clamped
    }

    /// Eine Bewegung im gezeigten Bild, umgerechnet in die Richtung des ungedrehten Bilds.
    func sourceDirection(dx: Double, dy: Double) -> (x: Double, y: Double) {
        switch quarter {
        case 1: (dy, -dx)
        case 2: (-dx, -dy)
        case 3: (-dy, dx)
        default: (dx, dy)
        }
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

    /// Spielraum zum Verschieben: der Teil der Quelle, den der (gedrehte) Ausschnitt nicht belegt.
    static func slack(zoom: Double, rotation: Double, aspect: Double) -> (x: Double, y: Double) {
        let angle = rotation * .pi / 180
        let scale = 1 / (zoom * cover(rotation: rotation, aspect: aspect))
        let c = abs(cos(angle))
        let s = abs(sin(angle))
        return (max(1 - (aspect * c + s) * scale / aspect, 0), max(1 - (aspect * s + c) * scale, 0))
    }

    /// Die Abbildung für einen Ausschnitt. `aspect` ist Breite durch Höhe des ungedrehten Bilds.
    /// Der Ausschnitt bleibt immer vollständig im Bild, wie weit er auch verschoben wird.
    static func uniforms(_ raw: Reframe, aspect: Double) -> ReframeUniforms {
        let frame = raw.clamped
        let angle = frame.rotation * .pi / 180
        let scale = 1 / (frame.zoom * cover(rotation: frame.rotation, aspect: aspect))
        let c = cos(angle)
        let s = sin(angle)
        let room = slack(zoom: frame.zoom, rotation: frame.rotation, aspect: aspect)
        let ox = frame.x * room.x / 2
        let oy = frame.y * room.y / 2
        let m00 = c * scale
        let m01 = -s * scale / aspect
        let m10 = aspect * s * scale
        let m11 = c * scale
        let tx = 0.5 + ox - 0.5 * c * scale + 0.5 * s * scale / aspect
        let ty = 0.5 + oy - 0.5 * aspect * s * scale - 0.5 * c * scale
        // Die Vierteldrehung kommt zuletzt: Sie vertauscht nur, welche Ecke der Ausgabe wohin schaut.
        let m: (Double, Double, Double, Double)
        let t: (Double, Double)
        switch frame.quarter {
        case 1:
            m = (-m01, m00, -m11, m10)
            t = (tx + m01, ty + m11)
        case 2:
            m = (-m00, -m01, -m10, -m11)
            t = (tx + m00 + m01, ty + m10 + m11)
        case 3:
            m = (m01, -m00, m11, -m10)
            t = (tx + m00, ty + m10)
        default:
            m = (m00, m01, m10, m11)
            t = (tx, ty)
        }
        return ReframeUniforms(
            m: SIMD4(Float(m.0), Float(m.1), Float(m.2), Float(m.3)),
            t: SIMD4(Float(t.0), Float(t.1), 0, 0)
        )
    }

    /// Ein Ausschnitt, der ein Motiv mit etwas Luft fasst. `subject` liegt im ungedrehten Bild, 0…1, Ursprung oben links.
    /// `nil`, wenn das Motiv das Bild schon füllt.
    static func framing(subject: CGRect, keeping current: Reframe, aspect: Double, margin: Double = 0.16) -> Reframe? {
        let box = subject.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard box.width > 0.02, box.height > 0.02 else { return nil }
        let wanted = min(1, max(Double(box.width), Double(box.height)) * (1 + 2 * margin))
        let turn = cover(rotation: current.rotation, aspect: aspect)
        let zoom = min(max(1 / (wanted * turn), Reframe.zoomRange.lowerBound), Reframe.zoomRange.upperBound)
        guard zoom >= 1.08 else { return nil }
        let room = slack(zoom: zoom, rotation: current.rotation, aspect: aspect)
        var next = current
        next.zoom = zoom
        next.x = room.x > 0 ? (Double(box.midX) - 0.5) / (room.x / 2) : 0
        next.y = room.y > 0 ? (Double(box.midY) - 0.5) / (room.y / 2) : 0
        return next.clamped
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
