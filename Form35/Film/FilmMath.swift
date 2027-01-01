import CoreGraphics
import Foundation
import simd

/// Parameterblock für die Shader. Besteht nur aus `float4`, damit Swift und Metal dieselbe Speicherbelegung haben.
struct RenderUniforms {
    var srcRect = SIMD4<Float>(0, 0, 1, 1)   // Ausgabe → Quelle: Ursprung, Größe
    var sensor = SIMD4<Float>(0, 0, 1, 1)    // Sensorfläche in der Quelle; außerhalb bleibt es schwarz
    var frame = SIMD4<Float>(0, 0, 1, 1)     // Leuchtrahmen in der Ausgabe
    var wbExp = SIMD4<Float>(1, 1, 1, 1)     // Weißabgleich × Objektivtönung, Belichtungsfaktor
    var lens = SIMD4<Float>()                // Verzeichnung, Farbsaum, Randunschärfe, Vignette
    var contrast = SIMD4<Float>(1, 1, 1, 0)  // Steilheit je Kanal, monochrom
    var offset = SIMD4<Float>(0, 0, 0, 1)    // Kanalversatz, Sättigung
    var mono = SIMD4<Float>(0.3, 0.5, 0.2, 0) // Kanalgewichte, Fuß
    var tone = SIMD4<Float>(0.8, 0, 1, 0)    // Schulter, Schwarzpunkt, Weißpunkt, Mip-Stufe Mikrokontrast
    var shadowTint = SIMD4<Float>()          // Tönung, Schattenregler
    var highlightTint = SIMD4<Float>()       // Tönung, Lichterregler
    var grain = SIMD4<Float>(0, 1500, 1, 0.5) // Amplitude, Zellen je Rahmenbreite, Korrelation, Dichteabhängigkeit
    var halation = SIMD4<Float>(1, 1, 1, 0)  // Farbe, Stärke
    var misc = SIMD4<Float>()                // Halo-Radius, Bloom, Mikrokontrast, Seed
    var view = SIMD4<Float>()                // Abdunklung, Peaking, Zebra, Vorher-Ansicht
    var size = SIMD4<Float>(1, 1, 1, 1.5)    // Rahmenbreite in Pixeln, Seitenverhältnis Ausgabe, Breite Lichtertextur, Rahmenverhältnis
    var matrix0 = SIMD4<Float>(1, 0, 0, 0)
    var matrix1 = SIMD4<Float>(0, 1, 0, 0)
    var matrix2 = SIMD4<Float>(0, 0, 1, 0)
    var lens2 = SIMD4<Float>(0, 0, 1, 0)     // Wirbel, Streulicht, Weite des Scheins, Form des Randabfalls
}

/// Wie die Ausgabe auf Quelle und Rahmen abgebildet wird.
struct RenderView: Equatable, Sendable {
    var srcRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var sensor = CGRect(x: 0, y: 0, width: 1, height: 1)
    var frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    var outputSize: CGSize
    /// Breite des Rahmens in Pixeln der Quelle; bestimmt die Unschärfestufe für den Mikrokontrast.
    var frameSourcePixels: Double
    var dim: Double = 0
    var peaking = false
    var zebra = false
    var bypass = false

    /// Entwickelte Aufnahme: Die Quelle ist bereits der gespeicherte Ausschnitt.
    static func still(outputSize: CGSize, sourceWidth: Int) -> RenderView {
        RenderView(
            sensor: CGRect(x: -1, y: -1, width: 3, height: 3),
            outputSize: outputSize,
            frameSourcePixels: Double(sourceWidth)
        )
    }

    /// Sucher: Die Quelle ist das ganze Sensorbild, die Ausgabe zeigt Rahmen und Kontext.
    /// `viewport` ist die von Bedienelementen freie Fläche, normiert auf die Ausgabe.
    static func preview(geometry: ViewfinderGeometry, viewport: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                        sourceSize: CGSize, outputSize: CGSize, dim: Double, peaking: Bool, zebra: Bool) -> RenderView {
        let aspect = outputSize.width / max(outputSize.height, 1)
        let layout = geometry.fullBleed(viewAspect: aspect, viewport: viewport)
        return RenderView(
            srcRect: layout.visible,
            frame: layout.frame,
            outputSize: outputSize,
            frameSourcePixels: Double(geometry.frameInSensor.width * sourceSize.width),
            dim: dim,
            peaking: peaking,
            zebra: zebra
        )
    }
}

/// Die Rechnung hinter der Filmsimulation. Sucher und Export gehen durch dieselbe Funktion.
enum FilmMath {
    /// Tonwertkurve: log10-Belichtung relativ zu Mittelgrau → Ausgabewert 0…1. Identisch mit dem Shader.
    static func tone(_ logExposure: Double, contrast: Double, toe: Double, shoulder: Double, black: Double, white: Double) -> Double {
        let linear = 0.459 * exp(1.0466 * contrast * logExposure)
        let withToe = linear * (1 - toe * exp(-linear * linear / 0.045))
        func roll(_ v: Double) -> Double {
            v < shoulder ? v : shoulder + (1 - shoulder) * tanh((v - shoulder) / (1 - shoulder))
        }
        return black + (white - black) * roll(withToe) / roll(1.12)
    }

    /// Kanalgewichte für Schwarz-Weiß mit Farbfilter, auf Summe 1 normiert.
    static func monoWeights(film: FilmProfile, filter: ColorFilter) -> SIMD3<Float> {
        let raw = zip(film.monoWeights, filter.weights).map { $0 * $1 }
        let sum = max(raw.reduce(0, +), 0.0001)
        return SIMD3(Float(raw[0] / sum), Float(raw[1] / sum), Float(raw[2] / sum))
    }

    static func uniforms(film: FilmProfile, lens profile: LensProfile, settings: DevelopmentSettings, seed: UInt32, view: RenderView) -> RenderUniforms {
        let lens = profile.stopped(to: settings.aperture)
        var u = RenderUniforms()
        func rect(_ r: CGRect) -> SIMD4<Float> { SIMD4(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height)) }
        func triple(_ v: [Double], _ w: Double) -> SIMD4<Float> { SIMD4(Float(v[0]), Float(v[1]), Float(v[2]), Float(w)) }

        u.srcRect = rect(view.srcRect)
        u.sensor = rect(view.sensor)
        u.frame = rect(view.frame)

        let stops = settings.exposure + film.baseExposureOffset + settings.push
        let t = settings.temperature
        u.wbExp = SIMD4(
            Float((1 + 0.22 * t) * lens.transmission[0]),
            Float(lens.transmission[1]),
            Float((1 - 0.22 * t) * lens.transmission[2]),
            Float(pow(2, stops))
        )
        u.lens = SIMD4(
            Float(lens.distortion), Float(lens.chromaticAberration), Float(lens.edgeSoftness),
            Float(max(0, lens.vignetting + settings.vignette))
        )

        u.lens2 = SIMD4(
            Float(lens.swirl ?? 0), Float(lens.veil ?? 0), Float(max(lens.glowRadius ?? 1, 0.2)),
            Float(min(max(lens.falloff ?? 0, 0), 1))
        )
        let gain = lens.contrast * (1 + 0.12 * settings.grade) * (1 + film.pushResponse * settings.push)
        u.contrast = triple(film.contrast.map { $0 * gain }, film.isMonochrome ? 1 : 0)
        u.offset = triple(film.channelOffset, film.saturation * settings.saturation)
        let weights = monoWeights(film: film, filter: settings.filter)
        u.mono = SIMD4(weights.x, weights.y, weights.z, Float(film.toe))
        u.tone = SIMD4(
            Float(film.shoulder),
            Float(film.blackPoint - settings.black * 0.08),
            Float(film.whitePoint),
            Float(log2(max(1, 0.008 * view.frameSourcePixels)))
        )
        u.shadowTint = triple(film.shadowTint, settings.shadows)
        u.highlightTint = triple(film.highlightTint, settings.highlights)
        u.grain = SIMD4(
            Float(film.grain.amplitude * settings.grain * (1 + 0.25 * max(settings.push, 0))),
            Float(1500 / film.grain.size),
            Float(film.grain.channelCorrelation),
            Float(film.grain.densityResponse)
        )
        u.halation = triple(film.halation.color, film.halation.intensity * settings.halation)
        u.misc = SIMD4(
            Float(film.halation.radius), Float(lens.bloom * 0.5),
            Float(lens.microcontrast + settings.microcontrast), Float(seed % 16_000_000)
        )
        u.view = SIMD4(Float(view.dim), view.peaking ? 1 : 0, view.zebra ? 1 : 0, view.bypass ? 1 : 0)
        u.size = SIMD4(
            Float(view.frame.width * view.outputSize.width),
            Float(view.outputSize.width / max(view.outputSize.height, 1)),
            1, 1.5
        )
        let m = film.colorMatrix.map { Float($0) }
        u.matrix0 = SIMD4(m[0], m[1], m[2], 0)
        u.matrix1 = SIMD4(m[3], m[4], m[5], 0)
        u.matrix2 = SIMD4(m[6], m[7], m[8], 0)
        return u
    }
}
