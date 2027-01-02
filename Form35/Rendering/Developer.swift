import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

/// Entwickelt gespeicherte Aufnahmen: lädt den Ausschnitt des Originals und rechnet die Filmsimulation darüber.
/// Nichtdestruktiv; dieselbe Aufnahme mit denselben Werten ergibt immer dasselbe Bild.
final class Developer: Sendable {
    /// Längste Seite beim Export. Größere Ausschnitte werden verkleinert, bis gekacheltes Rendern eingebaut ist.
    static let maximumExportSide = 6000

    let renderer: FilmRenderer
    let profiles: ProfileLibrary
    private let originalURL: @Sendable (ShotRecord) -> URL

    init(renderer: FilmRenderer, profiles: ProfileLibrary, originalURL: @escaping @Sendable (ShotRecord) -> URL) {
        self.renderer = renderer
        self.profiles = profiles
        self.originalURL = originalURL
    }

    /// Eine vorbereitete Quelle, damit die Dunkelkammer bei jeder Reglerbewegung nur neu rechnet und nicht neu lädt.
    final class Session: @unchecked Sendable {
        fileprivate let source: MTLTexture
        /// Tiefenkarte des Ausschnitts, sofern die Aufnahme eine mitbringt.
        fileprivate let depthMap: DepthMap?
        fileprivate let depth: MTLTexture?
        let shotID: UUID
        let width: Int
        let height: Int

        private let lock = NSLock()
        private var blurredKey: BokehUniforms?
        private var blurred: MTLTexture?

        fileprivate init(source: MTLTexture, depthMap: DepthMap?, depth: MTLTexture?, shotID: UUID) {
            self.source = source
            self.depthMap = depthMap
            self.depth = depth
            self.shotID = shotID
            width = source.width
            height = source.height
        }

        /// Die Quelle mit Schärfentiefe. Bleibt liegen, solange sich Blende und Schärfeebene nicht ändern,
        /// damit die übrigen Regler nicht jedes Mal neu unscharf rechnen.
        fileprivate func source(with uniforms: BokehUniforms, make: () -> MTLTexture?) -> MTLTexture {
            lock.lock()
            defer { lock.unlock() }
            if blurredKey == uniforms, let blurred { return blurred }
            guard let texture = make() else { return source }
            blurredKey = uniforms
            blurred = texture
            return texture
        }
    }

    func makeSession(for shot: ShotRecord, maxLongSide: Int) async -> Session? {
        let url = originalURL(shot)
        let renderer = renderer
        // Liegt das Original nur in iCloud, wird es erst geholt.
        await CloudFiles.fetch(url)
        return await Task.detached(priority: .userInitiated) {
            guard let image = ImageLoader.load(url: url, crop: shot.crop, maxPixelSize: maxLongSide),
                  let texture = renderer.makeSource(from: image.cgImage)
            else { return nil as Session? }
            let depthMap = shot.hasDepth ? DepthLoader.load(url: url)?.cropped(to: shot.crop) : nil
            let depth = depthMap.flatMap { renderer.makeDepthTexture($0) }
            return Session(source: texture, depthMap: depth == nil ? nil : depthMap, depth: depth, shotID: shot.id)
        }.value
    }

    /// Rechnet die Aufnahme mit ihren aktuellen Werten. `before` zeigt das Original ohne Film und Objektiv.
    func render(_ session: Session, shot: ShotRecord, before: Bool = false) async -> SendableImage? {
        let renderer = renderer
        let film = profiles.film(shot.filmID)
        let lens = before ? LensProfile.neutral : profiles.lens(shot.lensID)
        let settings = before ? DevelopmentSettings.neutral : shot.settings
        return await Task.detached(priority: .userInitiated) {
            var source = session.source
            // Erst das Objektiv mit seiner Schärfentiefe, dann der Film.
            if !before, let map = session.depthMap, let depth = session.depth {
                let point = CGPoint(x: settings.focusX ?? 0.5, y: settings.focusY ?? 0.5)
                let focus = map.normalized(map.disparity(at: point))
                if let bokeh = BokehMath.uniforms(
                    aperture: settings.aperture, lens: lens, focus: focus, width: session.width, height: session.height
                ) {
                    source = session.source(with: bokeh) {
                        renderer.bokeh(source: session.source, depth: depth, uniforms: bokeh)
                    }
                }
            }
            // Dann der Ausschnitt: Gemaltes Licht bezieht sich auf das Bild, wie es danach steht.
            if !before, let frame = settings.reframe, !frame.isIdentity {
                let aspect = Double(session.width) / Double(max(session.height, 1))
                source = renderer.reframe(
                    source: source, uniforms: ReframeMath.uniforms(frame, aspect: aspect), swapsSides: frame.swapsSides
                ) ?? source
            }
            // Danach das gemalte Licht, dann der Film.
            if !before, let mask = settings.light, !mask.isNeutral {
                source = renderer.light(source: source, mask: mask) ?? source
            }
            // Nach einer Vierteldrehung steht das Bild quer; der Film rechnet in der neuen Lage.
            var view = RenderView.still(
                outputSize: CGSize(width: source.width, height: source.height),
                sourceWidth: session.width
            )
            view.bypass = before
            let uniforms = FilmMath.uniforms(film: film, lens: lens, settings: settings, seed: shot.seed, view: view)
            return renderer.render(source: source, uniforms: uniforms, width: source.width, height: source.height)
                .map(SendableImage.init(cgImage:))
        }.value
    }

    /// Die Aufnahme klein und ohne Ausschnitt und gemaltes Licht: die Vorlage, an der der Ausschnitt vorgeschlagen wird.
    func analysisImage(for shot: ShotRecord) async -> SendableImage? {
        await unframedImage(for: shot, maxLongSide: 512)
    }

    /// Entwickelt ohne Ausschnitt und gemaltes Licht: So deckt sich das Bild mit seiner Tiefenkarte.
    func unframedImage(for shot: ShotRecord, maxLongSide: Int) async -> SendableImage? {
        var plain = shot
        plain.settings.reframe = nil
        plain.settings.light = nil
        return await image(for: plain, maxLongSide: maxLongSide)
    }

    /// Räumliche Ansichten einer Aufnahme mit Tiefenkarte. Leer, wenn sie keine hat.
    func depthFrames(for shot: ShotRecord, maxLongSide: Int = 1080) async -> [SendableImage] {
        guard shot.hasDepth, let image = await unframedImage(for: shot, maxLongSide: maxLongSide) else { return [] }
        let url = originalURL(shot)
        return await Task.detached(priority: .userInitiated) {
            guard let map = DepthLoader.load(url: url)?.cropped(to: shot.crop) else { return [] }
            let point = CGPoint(x: shot.settings.focusX ?? 0.5, y: shot.settings.focusY ?? 0.5)
            let focus = map.normalized(map.disparity(at: point))
            return DepthParallax.frames(image: image.cgImage, depth: map, focus: focus).map(SendableImage.init(cgImage:))
        }.value
    }

    /// Lädt und entwickelt in einem Schritt, für Miniaturen und Export.
    func image(for shot: ShotRecord, maxLongSide: Int) async -> SendableImage? {
        guard let session = await makeSession(for: shot, maxLongSide: maxLongSide) else { return nil }
        return await render(session, shot: shot)
    }
}

/// Entwickelte Miniaturen auf der Platte, damit die Übersicht beim nächsten Öffnen sofort steht.
/// Der Dateiname enthält einen Fingerabdruck der Entwicklung; ändert sie sich, entsteht eine neue Datei
/// und die alte derselben Aufnahme und Größe wird entfernt.
enum ThumbnailStore {
    /// Wird erhöht, wenn sich Film- oder Objektivprofile ändern; alte Miniaturen gelten dann nicht mehr.
    static let revision = 3
    /// Größere Bilder lohnen die Platte nicht.
    static let maximumSize = 1200

    private static let directory: URL? = {
        // Nicht im Cache-Ordner: Den räumt iOS bei knappem Platz, und dann müssten ausgelagerte Originale
        // nur für die Übersicht zurückgeholt werden. Von der Sicherung des Geräts ist der Ordner ausgenommen.
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        var url = support.appendingPathComponent("form35-miniaturen", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    /// Fingerabdruck der Entwicklung, über Programmstarts hinweg gleich.
    static func fingerprint(_ shot: ShotRecord) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = (try? encoder.encode(shot.settings)) ?? Data()
        data.append(Data("|\(shot.filmID)|\(shot.lensID)|\(shot.crop.x),\(shot.crop.y),\(shot.crop.width),\(shot.crop.height)|\(revision)".utf8))
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func prefix(_ shot: ShotRecord, size: Int) -> String { "\(shot.id.uuidString)-\(size)-" }

    static func fileName(_ shot: ShotRecord, size: Int) -> String { prefix(shot, size: size) + fingerprint(shot) + ".jpg" }

    static func read(_ shot: ShotRecord, size: Int) -> CGImage? {
        guard size <= maximumSize, let url = directory?.appendingPathComponent(fileName(shot, size: size)) else { return nil }
        return image(at: url)
    }

    private static func image(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    // MARK: Vorschau in iCloud

    /// Größe der Vorschau, die mit dem Archiv in iCloud liegt.
    static let previewSize = 600

    private static let cloud = CloudFolder()

    /// Der Ordner für Vorschaubilder in iCloud; `nil`, wenn das Archiv auf dem Gerät liegt.
    static func usePreviewFolder(_ url: URL?) { cloud.set(url) }

    static func previewURL(_ shot: ShotRecord) -> URL? {
        cloud.get()?.appendingPathComponent(fileName(shot, size: previewSize))
    }

    /// Ob für den jetzigen Stand der Entwicklung eine Vorschau in iCloud liegt.
    static func previewExists(_ shot: ShotRecord) -> Bool {
        previewURL(shot).map(CloudFiles.exists) ?? false
    }

    /// Die Vorschau aus iCloud, bei Bedarf erst geladen. Sie ist klein und deshalb schnell da.
    static func readPreview(_ shot: ShotRecord) async -> SendableImage? {
        guard let url = previewURL(shot), await CloudFiles.fetch(url, timeout: 20) else { return nil }
        return image(at: url).map(SendableImage.init(cgImage:))
    }

    static func writePreview(_ image: CGImage, shot: ShotRecord) {
        guard let folder = cloud.get() else { return }
        write(image, shot: shot, size: previewSize, into: folder)
    }

    private final class CloudFolder: @unchecked Sendable {
        private let lock = NSLock()
        private var url: URL?
        func set(_ value: URL?) { lock.withLock { url = value } }
        func get() -> URL? { lock.withLock { url } }
    }

    static func write(_ image: CGImage, shot: ShotRecord, size: Int) {
        guard size <= maximumSize, let directory else { return }
        write(image, shot: shot, size: size, into: directory)
    }

    private static func write(_ image: CGImage, shot: ShotRecord, size: Int, into directory: URL) {
        let name = fileName(shot, size: size)
        let stale = prefix(shot, size: size)
        for old in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where old.hasPrefix(stale) && old != name {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(old))
        }
        let url = directory.appendingPathComponent(name)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    /// Entfernt alle Miniaturen einer Aufnahme.
    static func remove(shotID: UUID) {
        for folder in [directory, cloud.get()].compactMap({ $0 }) {
            for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where old.hasPrefix(shotID.uuidString) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(old))
            }
        }
    }
}

/// Entwickelte Miniaturen im Speicher. Der Schlüssel enthält die Entwicklungswerte; geänderte Aufnahmen rechnen neu.
@MainActor
final class ThumbnailCache {
    private var images: [String: CGImage] = [:]
    private var order: [String] = []
    private let limit = 240

    static func key(_ shot: ShotRecord, size: Int) -> String {
        "\(shot.id.uuidString)-\(size)-\(shot.settings.hashValue)-\(shot.filmID)-\(shot.lensID)"
    }

    func image(for key: String) -> CGImage? { images[key] }

    func store(_ image: CGImage, for key: String) {
        if images[key] == nil { order.append(key) }
        images[key] = image
        while order.count > limit {
            images[order.removeFirst()] = nil
        }
    }
}
