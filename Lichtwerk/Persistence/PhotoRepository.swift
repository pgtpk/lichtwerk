import Foundation

enum StorageError: LocalizedError {
    case lowDiskSpace
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .lowDiskSpace: "Der Speicher ist fast voll. Die Aufnahme wurde nicht ausgelöst."
        case .writeFailed: "Die Aufnahme ließ sich nicht sichern."
        }
    }
}

/// Dateiablage der App: Originale und ihre Metadaten liegen in getrennten Ordnern unter einem Wurzelordner.
struct FileStorage: Sendable {
    /// Unter dieser Reserve wird nicht mehr ausgelöst.
    static let minimumFreeBytes: Int64 = 200 * 1024 * 1024

    let root: URL
    var originals: URL { root.appendingPathComponent("Originals", isDirectory: true) }
    var records: URL { root.appendingPathComponent("Records", isDirectory: true) }

    init(root: URL) throws {
        self.root = root
        for folder in [originals, records] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// Ablage im Dokumentenordner der App.
    static func appDefault() throws -> FileStorage {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try FileStorage(root: documents.appendingPathComponent("Lichtwerk", isDirectory: true))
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
    /// Alle lesbaren Aufnahmen, älteste zuerst.
    func loadAll() async -> [ShotRecord]
    func originalURL(for record: ShotRecord) -> URL
    func ensureFreeSpace() throws
}

/// Ablage auf Dateibasis. Eine Aufnahme gilt erst als vorhanden, wenn Original und Metadaten vollständig geschrieben sind.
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
        let originalURL = storage.originals.appendingPathComponent(record.originalFile)
        let recordURL = storage.records.appendingPathComponent(record.id.uuidString + ".json")
        do {
            try original.write(to: originalURL, options: .atomic)
            try encoder.encode(record).write(to: recordURL, options: .atomic)
        } catch {
            throw StorageError.writeFailed
        }
    }

    func loadAll() async -> [ShotRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: storage.records, includingPropertiesForKeys: nil)) ?? []
        var result: [ShotRecord] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let record = try? decoder.decode(ShotRecord.self, from: data),
                  FileManager.default.fileExists(atPath: storage.originals.appendingPathComponent(record.originalFile).path)
            else { continue }
            result.append(record)
        }
        return result.sorted { $0.capturedAt < $1.capturedAt }
    }

    nonisolated func originalURL(for record: ShotRecord) -> URL {
        storage.originals.appendingPathComponent(record.originalFile)
    }

    nonisolated func ensureFreeSpace() throws {
        try storage.ensureFreeSpace()
    }
}
