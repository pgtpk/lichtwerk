import CoreGraphics
import Foundation

/// Das Protokoll zwischen iPhone (Kamera) und iPad (Monitor). Versioniert: Geräte mit verschiedener Version
/// verbinden sich nicht, statt einander falsch zu verstehen.
enum LiveProtocol {
    static let version = 3
    /// Name des Dienstes im lokalen Netz.
    static let service = "form35-live"
    /// So lange wartet der Monitor auf die Bestätigung eines Befehls.
    static let commandTimeout: TimeInterval = 3
    /// So viele Kameras führt ein Studio gleichzeitig.
    static let maximumCameras = 4
    /// Vorlauf des gemeinsamen Auslösens: So lange haben die Befehle Zeit, alle Kameras zu erreichen.
    static let releaseLead: TimeInterval = 0.45
}

/// Ein Wert der Kamera, wie er im Leuchtrahmen steht, mit seiner Skala.
struct LiveValue: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var text: String
    var manual: Bool
    var adjustable: Bool
    var index: Int
    var labels: [String]
}

/// Der Zustand der Kamera, den der Monitor anzeigt.
struct CameraStatus: Codable, Equatable, Sendable {
    var values: [LiveValue]
    var filmID: String
    var filmName: String
    var lensID: String
    var lensName: String
    var filter: String
    var aperture: Double
    var capturing: Bool
    var front: Bool
    /// Neigung des iPhones um die Blickachse, in Grad. `nil`, wenn sie nicht gemessen wird.
    var roll: Double?
}

/// Was der Monitor von der Kamera verlangen kann.
enum LiveCommand: Codable, Equatable, Sendable {
    case shutter
    /// Gemeinsames Auslösen: zu diesem Zeitpunkt auf der Uhr der Kamera. Die Aufnahmen tragen dieselbe Gruppe.
    case shutterAt(clock: Double, group: UUID)
    case setIndex(value: String, index: Int)
    case toggleAuto(value: String)
    case flip
    /// Lupe: Die Kamera schickt nur noch die Umgebung dieses Punkts, in voller Schärfe. Lage im Rahmen, 0…1.
    case loupe(x: Double, y: Double)
    case loupeOff
    /// Livebild an oder aus: Schaut am Studio gerade niemand zu, ruht es, die Verbindung bleibt.
    case stream(Bool)
}

enum LiveMessage: Codable, Equatable, Sendable {
    case hello(version: Int, name: String)
    case status(CameraStatus)
    /// Ein Befehl mit eigener Kennung: Kommt er doppelt oder verspätet an, wird er nur einmal ausgeführt.
    case command(id: UUID, LiveCommand)
    case done(id: UUID)
    /// Eine neue Aufnahme, entwickelt und verkleinert, zur sofortigen Ansicht.
    case shot(id: UUID, frame: Int, preview: Data, group: UUID?)
    /// Die Daten einer Aufnahme; ihr Original folgt als Datei unter dem Namen ihrer Kennung.
    case record(Data)
    /// Uhrenabgleich: Der Monitor fragt, die Kamera nennt ihre Uhr.
    case ping(id: UUID)
    case pong(id: UUID, clock: Double)
    case bye
}

/// Was über die Leitung geht: ein Livebild (zeitkritisch, darf verloren gehen) oder eine Nachricht (zuverlässig).
enum LivePacket: Equatable, Sendable {
    case frame(Data)
    case message(LiveMessage)

    private static let frameTag: UInt8 = 1
    private static let messageTag: UInt8 = 2

    func encoded() -> Data? {
        switch self {
        case .frame(let jpeg):
            return Data([Self.frameTag]) + jpeg
        case .message(let message):
            guard let body = try? JSONEncoder().encode(message) else { return nil }
            return Data([Self.messageTag]) + body
        }
    }

    static func decode(_ data: Data) -> LivePacket? {
        guard let tag = data.first else { return nil }
        let body = data.dropFirst()
        switch tag {
        case frameTag:
            return body.isEmpty ? nil : .frame(Data(body))
        case messageTag:
            return (try? JSONDecoder().decode(LiveMessage.self, from: Data(body))).map(LivePacket.message)
        default:
            return nil
        }
    }

    var isFrame: Bool {
        if case .frame = self { return true }
        return false
    }
}

/// Merkt sich die zuletzt ausgeführten Befehle, damit ein wiederholter nicht zweimal wirkt.
struct CommandLedger: Sendable {
    private var seen: [UUID] = []
    private let capacity: Int

    init(capacity: Int = 64) {
        self.capacity = capacity
    }

    /// `true`, wenn der Befehl neu ist und ausgeführt werden soll.
    mutating func admit(_ id: UUID) -> Bool {
        guard !seen.contains(id) else { return false }
        seen.append(id)
        if seen.count > capacity { seen.removeFirst(seen.count - capacity) }
        return true
    }
}

/// Geräte, denen einmal vertraut wurde. Ein gekoppeltes iPad verbindet sich danach ohne Rückfrage, eine bekannte
/// Kamera wird vom Studio von selbst wieder verbunden.
struct LiveTrust: @unchecked Sendable {
    struct Device: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
    }

    // UserDefaults ist für gleichzeitigen Zugriff gebaut.
    private let defaults: UserDefaults
    private let key: String

    init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    /// iPads, die sich mit dieser Kamera verbinden dürfen.
    static let monitors = LiveTrust(key: "form35.live.trusted")
    /// Kameras, die dieses Studio von selbst wieder verbindet.
    static let cameras = LiveTrust(key: "form35.live.cameras")

    private var stored: [String: String] { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }

    var devices: [Device] {
        stored.map { Device(id: $0.key, name: $0.value) }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    func contains(_ id: String) -> Bool { stored[id] != nil }

    func add(id: String, name: String) {
        guard !id.isEmpty else { return }
        var all = stored
        all[id] = name
        defaults.set(all, forKey: key)
    }

    func remove(_ id: String) {
        var all = stored
        all[id] = nil
        defaults.set(all, forKey: key)
    }
}

/// Gleicht die Uhr einer Kamera mit der des Monitors ab. Von mehreren Messungen gilt die mit dem kürzesten Weg:
/// Dort ist am wenigsten unklar, wann die Kamera geantwortet hat.
struct ClockSync: Equatable, Sendable {
    /// Uhr der Kamera minus Uhr des Monitors, in Sekunden.
    private(set) var offset: Double?
    /// Laufzeit hin und zurück der besten Messung.
    private(set) var roundTrip = Double.infinity
    private(set) var samples = 0

    mutating func add(sent: Double, received: Double, remote: Double) {
        let trip = received - sent
        guard trip >= 0 else { return }
        samples += 1
        if trip < roundTrip {
            roundTrip = trip
            offset = remote - (sent + received) / 2
        }
    }

    /// Ein Zeitpunkt des Monitors auf der Uhr der Kamera.
    func remote(for local: Double) -> Double? {
        offset.map { local + $0 }
    }
}

enum LiveMath {
    /// Vergrößerung der Lupe.
    static let loupeFactor: CGFloat = 4

    /// Der Teil des Rahmens, den die Lupe zeigt: gleiche Proportion, um den Punkt, nie über den Rand.
    static func loupeRect(frame: CGRect, point: CGPoint, factor: CGFloat = loupeFactor) -> CGRect {
        let width = frame.width / max(factor, 1)
        let height = frame.height / max(factor, 1)
        let centreX = frame.minX + min(max(point.x, 0), 1) * frame.width
        let centreY = frame.minY + min(max(point.y, 0), 1) * frame.height
        let x = min(max(centreX - width / 2, frame.minX), frame.maxX - width)
        let y = min(max(centreY - height / 2, frame.minY), frame.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Neigung eines hochkant gehaltenen Geräts aus der Schwerkraft, in Grad. 0 heißt: gerade.
    /// Liegt das Gerät flach, gibt es keine sinnvolle Neigung.
    static func roll(gravityX: Double, gravityY: Double) -> Double? {
        guard (gravityX * gravityX + gravityY * gravityY).squareRoot() > 0.35 else { return nil }
        let degrees = atan2(gravityX, -gravityY) * 180 / .pi
        return (degrees * 2).rounded() / 2
    }

    /// Anteil der ausgefressenen Bildpunkte und ihre Lage. `pixels` sind Helligkeiten 0…255.
    static func clipped(_ pixels: [UInt8], threshold: UInt8 = 250) -> (share: Double, mask: [Bool]) {
        guard !pixels.isEmpty else { return (0, []) }
        let mask = pixels.map { $0 >= threshold }
        let count = mask.reduce(0) { $0 + ($1 ? 1 : 0) }
        return (Double(count) / Double(pixels.count), mask)
    }
}
