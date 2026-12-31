import Foundation

/// Die Abhängigkeiten der App an einer Stelle. Tests und Vorschauen setzen eigene ein.
@MainActor
struct AppEnvironment {
    var session: CameraSession
    /// `nil`, wenn der Dokumentenordner nicht angelegt werden konnte. Die App meldet das beim Auslösen.
    var repository: (any PhotoRepository)?
    var haptics: Haptics

    static func live() -> AppEnvironment {
        let storage = try? FileStorage.appDefault()
        return AppEnvironment(
            session: CameraSession(),
            repository: storage.map { FilePhotoRepository(storage: $0) },
            haptics: Haptics()
        )
    }
}
