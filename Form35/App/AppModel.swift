import Foundation
import Observation

/// Die Abhängigkeiten und der bereichsübergreifende Zustand der App.
@MainActor
@Observable
final class AppModel {
    enum Tab: String, CaseIterable, Identifiable, Sendable {
        case camera, films, darkroom, archive

        var id: String { rawValue }

        var title: String {
            switch self {
            case .camera: "Camera"
            case .films: "Films"
            case .darkroom: "Darkroom"
            case .archive: "Archive"
            }
        }
    }

    /// Unter Unit-Tests startet die App weder Kamera noch Startseite; die Tests laufen im selben Prozess.
    static let isRunningTests = NSClassFromString("XCTestCase") != nil

    var tab: Tab = .camera
    /// Vollbildsucher; blendet die Leiste aus.
    var fullscreen = false
    /// Aufnahme, die die Dunkelkammer zeigt.
    var darkroomShotID: UUID?
    /// Aufnahme, die das Archiv in der Einzelansicht zeigt.
    var archiveShotID: UUID?

    let camera: CameraModel
    let library: Library
    let renderer: FilmRenderer?
    let developer: Developer?
    let thumbnails = ThumbnailCache()
    private let repository: (any PhotoRepository)?

    init() {
        let profiles = ProfileLibrary.load()
        let storage = try? FileStorage.appDefault()
        let repository: (any PhotoRepository)? = storage.map { FilePhotoRepository(storage: $0) }
        let renderer = FilmRenderer()
        let library = Library(profiles: profiles, repository: repository)
        self.repository = repository
        self.renderer = renderer
        self.library = library
        camera = CameraModel(
            session: CameraSession(renderer: renderer),
            repository: repository,
            library: library,
            haptics: Haptics()
        )
        if let renderer, let repository {
            developer = Developer(renderer: renderer, profiles: profiles) { repository.originalURL(for: $0) }
        } else {
            developer = nil
        }
    }

    func originalURL(for shot: ShotRecord) -> URL? {
        repository?.originalURL(for: shot)
    }

    /// Die erste anstehende Meldung aus Kamera oder Bibliothek.
    var notice: String? { camera.notice ?? library.notice }

    func clearNotice() {
        camera.notice = nil
        library.notice = nil
    }

    func openInDarkroom(_ shot: ShotRecord) {
        darkroomShotID = shot.id
        archiveShotID = nil
        tab = .darkroom
    }

    func openInArchive(_ shot: ShotRecord) {
        archiveShotID = shot.id
        tab = .archive
    }
}
