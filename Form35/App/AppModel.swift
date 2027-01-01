import Foundation
import Observation

/// Die Abhängigkeiten und der bereichsübergreifende Zustand der App.
@MainActor
@Observable
final class AppModel {
    enum Tab: String, CaseIterable, Identifiable, Sendable {
        case camera, darkroom, archive

        var id: String { rawValue }

        var title: String {
            switch self {
            case .camera: "Camera"
            case .darkroom: "Darkroom"
            case .archive: "Archive"
            }
        }
    }

    /// Unter Unit-Tests startet die App weder Kamera noch Startseite; die Tests laufen im selben Prozess.
    static let isRunningTests = NSClassFromString("XCTestCase") != nil

    var tab: Tab = .camera
    /// Das Filmmenü, das von rechts hereinfährt.
    var filmDrawerOpen = false
    /// Aufnahme, die die Dunkelkammer zeigt.
    var darkroomShotID: UUID?
    /// Aufnahme, die das Archiv zeigt. `nil` heißt: die zuletzt aufgenommene.
    var archiveShotID: UUID?
    /// Kachelansicht statt Einzelbild.
    var archiveGrid = false
    /// Das Archiv zeigt nur Favoriten, in den Kacheln wie beim Blättern.
    var archiveFavoritesOnly = false
    /// Das Archiv zeigt nur Aufnahmen mit diesem Tag.
    var archiveTag: String?
    private var tagging = false
    private var tagAttempted = Set<UUID>()
    /// Im Archiv blendet ein Tipp auf das Bild alle Bedienelemente aus.
    var chromeHidden = false

    let camera: CameraModel
    let library: Library
    let renderer: FilmRenderer?
    let developer: Developer?
    let thumbnails = ThumbnailCache()
    let location = LocationService()
    private let repository: (any PhotoRepository)?

    init() {
        Pref.registerDefaults()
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
        // Der Ort kommt nur in die Aufnahme, wenn das Icon „Ort“ eingeschaltet ist.
        let location = location
        camera.placeProvider = {
            UserDefaults.standard.bool(forKey: Pref.showLocation) ? location.place : nil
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
        chromeHidden = false
        tab = .darkroom
    }

    func openInArchive(_ shot: ShotRecord?) {
        archiveShotID = shot?.id
        // Eine Aufnahme, die kein Favorit ist, wäre im Favoritenfilter nicht zu sehen.
        if shot?.favorite != true { archiveFavoritesOnly = false }
        if let tag = archiveTag, shot.map({ ShotTags.has(tag, shot: $0, profiles: library.profiles) }) != true {
            archiveTag = nil
        }
        archiveGrid = false
        chromeHidden = false
        tab = .archive
    }

    /// Vergibt im Hintergrund Tags für Aufnahmen, die noch keine haben, die neueste zuerst.
    /// Die Erkennung läuft auf dem Gerät; jede Aufnahme wird je Sitzung höchstens einmal versucht.
    func tagPending() {
        guard !tagging, !Self.isRunningTests, let repository else { return }
        tagging = true
        Task {
            while let shot = library.shots.last(where: { $0.tags == nil && !tagAttempted.contains($0.id) }) {
                tagAttempted.insert(shot.id)
                let url = repository.originalURL(for: shot)
                let crop = shot.crop
                let found = await Task.detached(priority: .utility) { () -> [String]? in
                    guard let image = ImageLoader.load(url: url, crop: crop, maxPixelSize: 512) else { return nil }
                    return Tagger.classify(image.cgImage)
                }.value
                // Inzwischen von Hand vergebene Tags gehen vor.
                guard let found, library.shots.first(where: { $0.id == shot.id })?.tags == nil else { continue }
                await library.setTags(found, for: shot.id)
            }
            tagging = false
        }
    }

    func show(_ tab: Tab) {
        chromeHidden = false
        self.tab = tab
    }
}
