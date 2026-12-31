import CoreGraphics
import Foundation
import Metal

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
        let shotID: UUID
        let width: Int
        let height: Int

        fileprivate init(source: MTLTexture, shotID: UUID) {
            self.source = source
            self.shotID = shotID
            width = source.width
            height = source.height
        }
    }

    func makeSession(for shot: ShotRecord, maxLongSide: Int) async -> Session? {
        let url = originalURL(shot)
        let renderer = renderer
        return await Task.detached(priority: .userInitiated) {
            guard let image = ImageLoader.load(url: url, crop: shot.crop, maxPixelSize: maxLongSide),
                  let texture = renderer.makeSource(from: image.cgImage)
            else { return nil as Session? }
            return Session(source: texture, shotID: shot.id)
        }.value
    }

    /// Rechnet die Aufnahme mit ihren aktuellen Werten. `before` zeigt das Original ohne Film und Objektiv.
    func render(_ session: Session, shot: ShotRecord, before: Bool = false) async -> SendableImage? {
        let renderer = renderer
        let film = profiles.film(shot.filmID)
        let lens = before ? LensProfile.neutral : profiles.lens(shot.lensID)
        let settings = before ? DevelopmentSettings.neutral : shot.settings
        return await Task.detached(priority: .userInitiated) {
            var view = RenderView.still(
                outputSize: CGSize(width: session.width, height: session.height),
                sourceWidth: session.width
            )
            view.bypass = before
            let uniforms = FilmMath.uniforms(film: film, lens: lens, settings: settings, seed: shot.seed, view: view)
            return renderer.render(source: session.source, uniforms: uniforms, width: session.width, height: session.height)
                .map(SendableImage.init(cgImage:))
        }.value
    }

    /// Lädt und entwickelt in einem Schritt, für Miniaturen und Export.
    func image(for shot: ShotRecord, maxLongSide: Int) async -> SendableImage? {
        guard let session = await makeSession(for: shot, maxLongSide: maxLongSide) else { return nil }
        return await render(session, shot: shot)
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
