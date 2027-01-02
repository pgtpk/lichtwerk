import Foundation
import Observation
import UIKit

/// Die Abhängigkeiten und der bereichsübergreifende Zustand der App.
@MainActor
@Observable
final class AppModel {
    enum Tab: String, CaseIterable, Identifiable, Sendable {
        case camera, darkroom, archive, canvas, live

        var id: String { rawValue }

        var title: String {
            switch self {
            case .camera: "Camera"
            case .darkroom: "Darkroom"
            case .archive: "Archive"
            case .canvas: "Canvas"
            case .live: "Live"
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
    /// Auf dem iPad ist form35 Dunkelkammer und Archiv; die Kamera bleibt dem iPhone.
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    /// Die Bereiche, die es auf diesem Gerät gibt.
    var tabs: [Tab] { Self.isPad ? [.archive, .darkroom, .canvas, .live] : [.camera, .darkroom, .archive] }

    /// Suche im Archiv: gesetzte Bausteine (Tags, Alben, Zeiträume) und die laufende Eingabe.
    var archiveTokens: [SearchToken] = []
    var archiveQuery = ""
    /// Ob das Archiv in iCloud liegt.
    let usesCloud: Bool
    private let localStorage: FileStorage?
    private let fileRepository: FilePhotoRepository?
    /// Zeitraum, auf den das Archiv eingegrenzt ist.
    var archivePeriod = ArchivePeriod.all
    private var publishing = false
    private var previewAttempted = Set<UUID>()
    private var savingFavorites = false
    private var photosDenied = false
    private var saveAttempted = Set<UUID>()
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
    /// Die Boards der Arbeitsfläche auf dem iPad.
    let boards: BoardStore
    /// iPhone: lässt sich von einem iPad als Kamera finden, wenn es erlaubt ist.
    let liveHost: LiveHost?
    /// iPad: Monitor für die Kamera des iPhones.
    let liveMonitor: LiveMonitor
    private let repository: (any PhotoRepository)?

    init() {
        Pref.registerDefaults()
        let profiles = ProfileLibrary.load()
        // Unter Tests bleibt alles auf dem Gerät.
        let located = StorageLocator.resolve(useCloud: !Self.isRunningTests)
        let storage = located.active
        let fileRepository = storage.map { FilePhotoRepository(storage: $0) }
        let repository: (any PhotoRepository)? = fileRepository
        usesCloud = storage?.isCloud == true
        ThumbnailStore.usePreviewFolder(storage?.isCloud == true ? storage?.previews : nil)
        localStorage = located.local
        self.fileRepository = fileRepository
        boards = BoardStore(repository: fileRepository)
        let renderer = FilmRenderer()
        let library = Library(profiles: profiles, repository: repository)
        self.repository = repository
        self.renderer = renderer
        self.library = library
        let session = CameraSession(renderer: renderer)
        let camera = CameraModel(session: session, repository: repository, library: library, haptics: Haptics())
        self.camera = camera
        let developer: Developer?
        if let renderer, let repository {
            developer = Developer(renderer: renderer, profiles: profiles) { repository.originalURL(for: $0) }
        } else {
            developer = nil
        }
        self.developer = developer
        liveHost = Self.isPad ? nil : LiveHost(
            camera: camera, library: library, developer: developer, frames: session.liveFrames,
            originalURL: { repository?.originalURL(for: $0) }
        )
        liveMonitor = LiveMonitor(renderer: renderer, profiles: profiles)
        // Der Ort kommt nur in die Aufnahme, wenn das Icon „Ort“ eingeschaltet ist.
        let location = location
        camera.placeProvider = {
            UserDefaults.standard.bool(forKey: Pref.showLocation) ? location.place : nil
        }
        liveMonitor.deliver = { [weak self] delivery in await self?.importLive(delivery) }
        if Self.isPad {
            // Das iPad öffnet mit der Übersicht des Archivs.
            tab = .archive
            archiveGrid = true
        }
    }

    /// Macht das iPhone für ein iPad sichtbar oder nimmt es wieder aus dem Netz, je nach Einstellung.
    func applyLivePreference() {
        guard let liveHost, !Self.isRunningTests else { return }
        if UserDefaults.standard.bool(forKey: Pref.liveAllowed) {
            liveHost.start()
        } else {
            liveHost.stop()
        }
    }

    /// Nimmt eine Aufnahme, die eine Kamera über die Live-Verbindung geschickt hat, ins Archiv des Studios:
    /// Original und Daten, dazu das Album der Sitzung und die Kamera als Tag. Ein gemeinsames iCloud-Konto braucht es nicht.
    private func importLive(_ delivery: LiveMonitor.Delivery) async {
        let file = delivery.file
        defer { try? FileManager.default.removeItem(at: file) }
        // Liegt die Aufnahme schon im Archiv (dasselbe iCloud-Konto), kommt sie nicht ein zweites Mal.
        guard let repository, !library.shots.contains(where: { $0.id == delivery.record.id }) else { return }
        let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file) }.value
        guard let data else { return }
        var record = delivery.record
        let album = library.addAlbum("Session " + Date().formatted(.dateTime.day(.twoDigits).month(.twoDigits).year())) ?? "Session"
        record.tags = ShotTags.adding("Kamera \(delivery.camera)", to: ShotTags.adding(album, to: record.tags))
        record.savedToPhotos = nil
        if let group = delivery.group { record.pairID = group }
        do {
            try await repository.save(original: data, record: record)
            library.add(record)
        } catch {
            library.notice = "Eine Aufnahme der Kamera ließ sich nicht sichern."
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
        if shot.map({ ArchiveSearch.matches($0, tokens: archiveTokens, draft: archiveQuery, profiles: library.profiles) }) != true {
            archiveQuery = ""
            archiveTokens = []
        }
        if shot.map({ ArchiveTime.contains(archivePeriod, $0.capturedAt) }) != true {
            archivePeriod = .all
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
                // Ausgelagerte Originale werden für die Erkennung nicht eigens aus iCloud geholt.
                guard CloudFiles.isLocal(url) else { continue }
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

    // MARK: - iCloud

    /// Beim Start: Zieht das bisherige Archiv in iCloud um, falls es noch auf dem Gerät liegt.
    func prepareStorage() async {
        guard usesCloud, let fileRepository, let localStorage else { return }
        let moved = await fileRepository.adopt(localStorage)
        if moved > 0 { library.notice = "Das Archiv liegt jetzt in iCloud." }
    }

    /// Legt für jede Aufnahme, deren Original hier liegt, eine entwickelte Vorschau in iCloud ab.
    /// Damit steht die Übersicht auf jedem Gerät, auch wo das Original fehlt. Danach wird ausgelagert.
    func publishPreviews() {
        guard usesCloud, !publishing, !Self.isRunningTests, let developer else { return }
        publishing = true
        Task {
            for shot in library.shots.reversed() where !previewAttempted.contains(shot.id) {
                guard !ThumbnailStore.previewExists(shot), isOriginalLocal(shot) else { continue }
                previewAttempted.insert(shot.id)
                guard let image = await developer.image(for: shot, maxLongSide: ThumbnailStore.previewSize) else { continue }
                await Task.detached(priority: .utility) { ThumbnailStore.writePreview(image.cgImage, shot: shot) }.value
            }
            publishing = false
            offloadOriginals()
        }
    }

    /// Nimmt ältere Originale vom Gerät, sobald sie vollständig in iCloud liegen. Die jüngsten bleiben,
    /// und ebenso jede Aufnahme, für die noch keine Vorschau in iCloud liegt.
    func offloadOriginals() {
        guard usesCloud, let fileRepository, UserDefaults.standard.bool(forKey: Pref.cloudOffload) else { return }
        let candidates = CloudFiles.candidates(library.shots, keep: Pref.cloudKeepLocal).filter(ThumbnailStore.previewExists)
        guard !candidates.isEmpty else { return }
        Task.detached(priority: .utility) { _ = await fileRepository.offload(candidates) }
    }

    /// Ob das Original einer Aufnahme auf dem Gerät liegt.
    func isOriginalLocal(_ shot: ShotRecord) -> Bool {
        repository.map { CloudFiles.isLocal($0.originalURL(for: shot)) } ?? false
    }

    /// Entwickelt eine Aufnahme in voller Größe des Ausschnitts und schreibt sie als Datei zum Teilen oder Sichern.
    func exportFile(_ shot: ShotRecord, format: ExportFormat) async -> URL? {
        guard let developer else { return nil }
        let film = library.profiles.film(shot.filmID)
        let lens = library.profiles.lens(shot.lensID)
        let roll = library.roll(for: shot)
        let longSide = min(max(shot.cropPixelSize.width, shot.cropPixelSize.height), Developer.maximumExportSide)
        // Ortsstempel nur, wenn er eingeschaltet ist und die Aufnahme einen Ort trägt.
        let defaults = UserDefaults.standard
        let stampText = defaults.bool(forKey: Pref.stampOnExport)
            ? shot.place?.text(withCoordinates: defaults.bool(forKey: Pref.showCoordinates)) : nil
        let developed = await developer.image(for: shot, maxLongSide: longSide)
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let developed else { return nil }
            let metadata = Exporter.metadata(shot: shot, film: film, lens: lens)
            let image = stampText.map { Exporter.stamp(developed.cgImage, text: $0) } ?? developed.cgImage
            guard let data = try? Exporter.data(image: image, format: format, metadata: metadata) else { return nil }
            return try? Exporter.writeTemporary(data, name: Exporter.fileName(shot: shot, roll: roll, format: format))
        }.value
    }

    /// Das unveränderte Original als Datei zum Teilen, mit sprechendem Namen. Liegt es nur in iCloud, wird es geholt.
    func originalFile(_ shot: ShotRecord) async -> URL? {
        guard let source = repository?.originalURL(for: shot) else { return nil }
        await CloudFiles.fetch(source)
        let roll = library.roll(for: shot)
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let data = try? Data(contentsOf: source) else { return nil }
            return try? Exporter.writeTemporary(data, name: Exporter.originalFileName(shot: shot, roll: roll))
        }.value
    }

    /// Sichert Favoriten, die noch nicht dort liegen, entwickelt in die Fotos-App. Jede Aufnahme nur einmal;
    /// wer das Herz entfernt und wieder setzt, bekommt kein zweites Bild.
    func saveFavoritesToPhotos() {
        guard !savingFavorites, !photosDenied, !Self.isRunningTests else { return }
        savingFavorites = true
        Task {
            while let shot = library.shots.last(where: { $0.favorite && $0.savedToPhotos == nil && !saveAttempted.contains($0.id) }) {
                saveAttempted.insert(shot.id)
                guard let url = await exportFile(shot, format: .heif) else { continue }
                let outcome = await PhotoSaver.save(fileAt: url)
                if outcome == .saved {
                    await library.markSavedToPhotos(shot.id)
                } else if outcome == .denied {
                    photosDenied = true
                    library.notice = "form35 darf nicht in Fotos sichern. Das lässt sich in den iOS-Einstellungen erlauben."
                    break
                }
            }
            savingFavorites = false
        }
    }

    func show(_ tab: Tab) {
        chromeHidden = false
        self.tab = tab
    }
}
