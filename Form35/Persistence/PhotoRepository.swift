import Foundation

enum StorageError: LocalizedError {
    case lowDiskSpace
    case writeFailed
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .deleteFailed: "Die Aufnahme ließ sich nicht löschen."
        case .lowDiskSpace: "Der Speicher ist fast voll. Die Aufnahme wurde nicht ausgelöst."
        case .writeFailed: "Die Aufnahme ließ sich nicht sichern."
        }
    }
}

/// Dateiablage der App: Originale, Metadaten und Rollen liegen in getrennten Ordnern unter einem Wurzelordner.
struct FileStorage: Sendable {
    /// Unter dieser Reserve wird nicht mehr ausgelöst.
    static let minimumFreeBytes: Int64 = 200 * 1024 * 1024

    let root: URL
    /// Ob die Ablage im iCloud-Ordner der App liegt.
    let isCloud: Bool
    var originals: URL { root.appendingPathComponent("Originals", isDirectory: true) }
    var records: URL { root.appendingPathComponent("Records", isDirectory: true) }
    var rolls: URL { root.appendingPathComponent("Rolls", isDirectory: true) }
    /// Entwickelte Vorschaubilder. In iCloud zeigen sie eine Aufnahme auch dort, wo ihr Original nicht liegt.
    var previews: URL { root.appendingPathComponent("Previews", isDirectory: true) }
    /// Boards der Arbeitsfläche.
    var boards: URL { root.appendingPathComponent("Boards", isDirectory: true) }
    var recipes: URL { root.appendingPathComponent("recipes.json") }

    init(root: URL, isCloud: Bool = false) throws {
        self.root = root
        self.isCloud = isCloud
        for folder in [originals, records, rolls, previews, boards] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// Ablage im Dokumentenordner der App.
    static func appDefault() throws -> FileStorage {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try FileStorage(root: documents.appendingPathComponent("Form35", isDirectory: true))
    }

    var availableBytes: Int64? {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func ensureFreeSpace() throws {
        if let available = availableBytes, available < Self.minimumFreeBytes {
            throw StorageError.lowDiskSpace
        }
    }
}

protocol PhotoRepository: Sendable {
    /// Sichert erst das Original, dann die Metadaten. Beide Schreibvorgänge sind atomar.
    func save(original: Data, record: ShotRecord) async throws
    /// Schreibt geänderte Metadaten. Das Original bleibt unberührt.
    func update(_ record: ShotRecord) async throws
    /// Löscht eine Aufnahme endgültig: Metadaten und Original.
    func delete(_ record: ShotRecord) async throws
    /// Alle lesbaren Aufnahmen, älteste zuerst.
    func loadAll() async -> [ShotRecord]
    func save(_ roll: Roll) async throws
    func loadRolls() async -> [Roll]
    func saveRecipes(_ recipes: [Recipe]) async throws
    func loadRecipes() async -> [Recipe]
    func originalURL(for record: ShotRecord) -> URL
    func ensureFreeSpace() throws
}

/// Ablage auf Dateibasis. Eine Aufnahme gilt erst als vorhanden, wenn Original und Metadaten vollständig geschrieben sind.
/// Jede Datei wird atomar ersetzt; ein Abbruch mitten im Schreiben lässt den alten Stand stehen.
actor FilePhotoRepository: PhotoRepository {
    private let storage: FileStorage
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(storage: FileStorage) {
        self.storage = storage
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.encoder = encoder
        self.decoder = decoder
    }

    func save(original: Data, record: ShotRecord) async throws {
        do {
            try original.write(to: storage.originals.appendingPathComponent(record.originalFile), options: .atomic)
            try write(record, to: recordURL(record))
        } catch {
            throw StorageError.writeFailed
        }
    }

    func update(_ record: ShotRecord) async throws {
        try write(record, to: recordURL(record))
    }

    func delete(_ record: ShotRecord) async throws {
        // Erst die Metadaten: Bricht der Vorgang ab, bleibt höchstens eine Datei ohne Eintrag zurück, nie ein Eintrag ohne Bild.
        let files = [recordURL(record), storage.originals.appendingPathComponent(record.originalFile)]
        for file in files where CloudFiles.exists(file) {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                throw StorageError.deleteFailed
            }
        }
    }

    // MARK: Boards

    func saveBoard(_ board: Board) async throws {
        try write(board, to: storage.boards.appendingPathComponent(board.id.uuidString + ".json"))
    }

    func loadBoards() async -> [Board] {
        let boards: [Board] = readAll(in: storage.boards)
        return boards.sorted { $0.createdAt < $1.createdAt }
    }

    func deleteBoard(_ id: UUID) async {
        try? FileManager.default.removeItem(at: storage.boards.appendingPathComponent(id.uuidString + ".json"))
    }

    /// Zieht Dateien einer lokalen Ablage in diese um. Vorhandenes wird nie überschrieben.
    /// So wandert das bisherige Archiv beim ersten Start mit iCloud dorthin.
    func adopt(_ local: FileStorage) async -> Int {
        guard storage.isCloud, local.root != storage.root else { return 0 }
        var moved = 0
        let folders = [(local.originals, storage.originals), (local.records, storage.records), (local.rolls, storage.rolls)]
        for (from, to) in folders {
            for file in (try? FileManager.default.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] {
                let target = to.appendingPathComponent(file.lastPathComponent)
                guard !CloudFiles.exists(target) else { continue }
                if (try? FileManager.default.setUbiquitous(true, itemAt: file, destinationURL: target)) != nil { moved += 1 }
            }
        }
        if FileManager.default.fileExists(atPath: local.recipes.path), !CloudFiles.exists(storage.recipes) {
            try? FileManager.default.setUbiquitous(true, itemAt: local.recipes, destinationURL: storage.recipes)
        }
        return moved
    }

    /// Gibt den Platz älterer Originale frei, die vollständig in iCloud liegen. Gibt die Zahl zurück.
    func offload(_ records: [ShotRecord]) async -> Int {
        guard storage.isCloud else { return 0 }
        return records.filter { CloudFiles.offload(storage.originals.appendingPathComponent($0.originalFile)) }.count
    }

    func loadAll() async -> [ShotRecord] {
        let records: [ShotRecord] = readAll(in: storage.records)
        return records
            .filter { CloudFiles.exists(storage.originals.appendingPathComponent($0.originalFile)) }
            .sorted { $0.capturedAt < $1.capturedAt }
    }

    func save(_ roll: Roll) async throws {
        try write(roll, to: storage.rolls.appendingPathComponent(roll.id.uuidString + ".json"))
    }

    func loadRolls() async -> [Roll] {
        let rolls: [Roll] = readAll(in: storage.rolls)
        return rolls.sorted { $0.number < $1.number }
    }

    func saveRecipes(_ recipes: [Recipe]) async throws {
        try write(recipes, to: storage.recipes)
    }

    func loadRecipes() async -> [Recipe] {
        guard let data = try? Data(contentsOf: storage.recipes) else { return [] }
        return (try? decoder.decode([Recipe].self, from: data)) ?? []
    }

    nonisolated func originalURL(for record: ShotRecord) -> URL {
        storage.originals.appendingPathComponent(record.originalFile)
    }

    nonisolated func ensureFreeSpace() throws {
        try storage.ensureFreeSpace()
    }

    private func recordURL(_ record: ShotRecord) -> URL {
        storage.records.appendingPathComponent(record.id.uuidString + ".json")
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        do {
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            throw StorageError.writeFailed
        }
    }

    /// Liest jede JSON-Datei eines Ordners; beschädigte Dateien werden übersprungen, die übrigen bleiben lesbar.
    private func readAll<Value: Decodable>(in folder: URL) -> [Value] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // Einträge, die ein anderes Gerät angelegt hat und die noch nicht geladen sind: anfordern, beim nächsten Lesen sind sie da.
        for file in files where file.pathExtension == "icloud" {
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
        }
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? decoder.decode(Value.self, from: data)
        }
    }
}
