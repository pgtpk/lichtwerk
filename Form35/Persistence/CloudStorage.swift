import Foundation

/// Wo das Archiv liegt: im iCloud-Ordner der App, wenn der Nutzer bei iCloud angemeldet ist, sonst auf dem Gerät.
/// Der Abgleich selbst ist Sache von iOS; die App legt ihre Dateien nur in den richtigen Ordner.
enum StorageLocator {
    static let container = "iCloud.pgtk.lichtwerk"

    /// Der Ordner in iCloud, oder `nil`, wenn iCloud nicht zur Verfügung steht.
    /// Die Anfrage kann beim ersten Mal dauern und läuft deshalb nebenher; nach `timeout` gilt sie als gescheitert.
    static func cloudRoot(timeout: TimeInterval = 4) -> URL? {
        guard FileManager.default.ubiquityIdentityToken != nil else { return nil }
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            result.set(FileManager.default.url(forUbiquityContainerIdentifier: container))
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return result.get()?.appendingPathComponent("Archiv", isDirectory: true)
    }

    /// Ablage in iCloud, wenn möglich, sonst auf dem Gerät. Die lokale Ablage kommt immer mit zurück,
    /// damit ihre Dateien in iCloud umziehen können.
    static func resolve(useCloud: Bool) -> (active: FileStorage?, local: FileStorage?) {
        let local = try? FileStorage.appDefault()
        if useCloud, let root = cloudRoot(), let cloud = try? FileStorage(root: root, isCloud: true) {
            return (cloud, local)
        }
        return (local, local)
    }

    private final class Result: @unchecked Sendable {
        private let lock = NSLock()
        private var url: URL?
        func set(_ value: URL?) { lock.withLock { url = value } }
        func get() -> URL? { lock.withLock { url } }
    }
}

/// Umgang mit Dateien, die in iCloud liegen und auf dem Gerät nur als Verweis vorhanden sein können.
enum CloudFiles {
    /// Ob der Inhalt der Datei auf dem Gerät liegt.
    static func isLocal(_ url: URL) -> Bool {
        // Eine URL merkt sich, was sie einmal gemeldet hat. Ohne frische Werte bliebe „nicht geladen“ für immer stehen.
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let values = try? fresh.resourceValues(forKeys: keys), values.isUbiquitousItem == true else {
            return FileManager.default.fileExists(atPath: url.path)
        }
        return values.ubiquitousItemDownloadingStatus == .current
    }

    /// Ob es die Datei gibt, auf dem Gerät oder als Verweis auf iCloud.
    static func exists(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: url.path) { return true }
        return FileManager.default.fileExists(atPath: placeholder(for: url).path)
    }

    /// Ältere Systeme legen für ausgelagerte Dateien einen Platzhalter `.name.icloud` daneben.
    static func placeholder(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
    }

    /// Holt eine ausgelagerte Datei zurück und wartet, bis sie da ist. Gibt zurück, ob sie auf dem Gerät liegt.
    /// Das Warten belegt keinen Faden: Viele Bilder können gleichzeitig warten, ohne die App aufzuhalten.
    @discardableResult
    static func fetch(_ url: URL, timeout: TimeInterval = 60) async -> Bool {
        if isLocal(url) { return true }
        guard exists(url) else { return false }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(300))
            if isLocal(url) { return true }
        }
        return isLocal(url)
    }

    /// Gibt den Platz einer Datei auf dem Gerät frei, wenn sie vollständig in iCloud liegt.
    @discardableResult
    static func offload(_ url: URL) -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemDownloadingStatusKey]
        guard let values = try? fresh.resourceValues(forKeys: keys), values.isUbiquitousItem == true,
              values.ubiquitousItemIsUploaded == true, values.ubiquitousItemDownloadingStatus == .current
        else { return false }
        return (try? FileManager.default.evictUbiquitousItem(at: url)) != nil
    }

    /// Welche Originale ausgelagert werden dürfen: alle außer den jüngsten `keep`.
    static func candidates(_ shots: [ShotRecord], keep: Int) -> [ShotRecord] {
        Array(shots.sorted { $0.capturedAt > $1.capturedAt }.dropFirst(max(keep, 0)))
    }
}
