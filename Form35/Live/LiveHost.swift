import CoreMotion
import Foundation
import ImageIO
import Observation
import UIKit
import UniformTypeIdentifiers

/// Die Kameraseite der Verbindung: Das iPhone lässt sich von einem iPad finden, fragt vor jeder Verbindung,
/// schickt Livebild, Zustand und neue Aufnahmen und führt die Befehle des Monitors aus.
@MainActor
@Observable
final class LiveHost {
    enum State: Equatable {
        case off
        case waiting
        case asking(String)
        case connected(String)
    }

    private(set) var state = State.off

    private let camera: CameraModel
    private let library: Library
    private let developer: Developer?
    private let frames: LiveFrameSource
    private let motion = CMMotionManager()
    private var link: LiveLink?
    private var respond: (@Sendable (Bool) -> Void)?
    private var ledger = CommandLedger()
    private var ticker: Task<Void, Never>?
    private var lastStatus: CameraStatus?
    private var lastShotID: UUID?
    private var loupe: CGPoint?
    /// Gruppe, zu der die nächste Aufnahme gehört: gemeinsames Auslösen mehrerer Kameras.
    private var nextGroup: UUID?
    private let originalURL: (ShotRecord) -> URL?
    private var asking: (id: String, name: String)?
    /// Gekoppelte iPads, für die Einstellungen.
    private(set) var trusted = LiveTrust.monitors.devices

    init(camera: CameraModel, library: Library, developer: Developer?, frames: LiveFrameSource,
         originalURL: @escaping (ShotRecord) -> URL?) {
        self.originalURL = originalURL
        self.camera = camera
        self.library = library
        self.developer = developer
        self.frames = frames
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    /// Macht das iPhone im lokalen Netz sichtbar.
    func start() {
        guard link == nil else { return }
        let link = LiveLink(role: .camera, name: UIDevice.current.name, deviceID: LiveLink.deviceID())
        link.setHandler { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        frames.setHandler { [weak link] data in link?.send(.frame(data)) }
        self.link = link
        link.start()
        state = .waiting
    }

    func stop() {
        link?.send(.message(.bye))
        link?.stop()
        link = nil
        respond = nil
        ended()
        state = .off
    }

    /// Die App geht in den Hintergrund: Die Leitung ruht ohne Abschied, das Studio verbindet sich beim Zurückkommen von selbst.
    func suspend() {
        guard link != nil else { return }
        link?.stop()
        link = nil
        respond?(false)
        respond = nil
        ended()
        state = .off
    }

    /// Nimmt einem iPad das Vertrauen wieder; es muss danach neu bestätigt werden.
    func forget(_ id: String) {
        LiveTrust.monitors.remove(id)
        trusted = LiveTrust.monitors.devices
    }

    /// Antwort auf die Frage, ob sich der Monitor verbinden darf.
    func answer(_ accept: Bool) {
        respond?(accept)
        respond = nil
        if accept, let asking {
            // Einmal bestätigt, bleibt das iPad gekoppelt.
            LiveTrust.monitors.add(id: asking.id, name: asking.name)
            trusted = LiveTrust.monitors.devices
        }
        asking = nil
        if !accept, case .asking = state { state = .waiting }
    }

    /// Trennt den Monitor, bleibt aber sichtbar.
    func disconnect() {
        link?.send(.message(.bye))
        link?.disconnect()
    }

    private func handle(_ event: LiveLink.Event) {
        switch event {
        case .invitation(let name, let id, let respond):
            // Ein gekoppeltes iPad kommt ohne Rückfrage herein, auch nach einem Abriss.
            if LiveTrust.monitors.contains(id) {
                respond(true)
                return
            }
            guard !isConnected else {
                respond(false)
                return
            }
            self.respond?(false)
            self.respond = respond
            asking = (id, name)
            state = .asking(name)
        case .connecting:
            break
        case .connected(let peer):
            state = .connected(peer.name)
            began()
        case .disconnected, .failed:
            guard link != nil else { return }
            ended()
            state = .waiting
        case .packet(_, .message(let message)):
            receive(message)
        case .packet(_, .frame), .found, .file:
            break
        }
    }

    private func began() {
        ledger = CommandLedger()
        lastStatus = nil
        loupe = nil
        nextGroup = nil
        lastShotID = newestShot?.id
        link?.send(.message(.hello(version: LiveProtocol.version, name: UIDevice.current.name)))
        if motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive {
            motion.deviceMotionUpdateInterval = 0.2
            motion.startDeviceMotionUpdates()
        }
        frames.setEnabled(true)
        // Solange ein Studio zuschaut, schläft das iPhone nicht ein.
        UIApplication.shared.isIdleTimerDisabled = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func ended() {
        ticker?.cancel()
        ticker = nil
        frames.setEnabled(false)
        UIApplication.shared.isIdleTimerDisabled = false
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
    }

    private var newestShot: ShotRecord? {
        library.shots.max { $0.capturedAt < $1.capturedAt }
    }

    /// Hält Ausschnitt und Zustand aktuell und meldet neue Aufnahmen.
    private func tick() {
        let frame = camera.geometry.frameInSensor
        frames.setCrop(loupe.map { LiveMath.loupeRect(frame: frame, point: $0) } ?? frame)

        let status = currentStatus
        if status != lastStatus {
            lastStatus = status
            link?.send(.message(.status(status)))
        }
        if let shot = newestShot, shot.id != lastShotID, !camera.isCapturing {
            lastShotID = shot.id
            send(shot, group: nextGroup)
            nextGroup = nil
        }
    }

    private var currentStatus: CameraStatus {
        let gravity = motion.deviceMotion?.gravity
        return CameraStatus(
            values: FrameValue.allCases.map { value in
                LiveValue(
                    id: value.rawValue, title: value.title, text: camera.text(for: value),
                    manual: camera.isManual(value), adjustable: camera.isAdjustable(value),
                    index: camera.index(for: value), labels: camera.labels(for: value)
                )
            },
            filmID: library.film.id, filmName: library.film.name,
            lensID: library.lens.id, lensName: library.lens.name,
            filter: library.effectiveFilter.rawValue,
            aperture: library.aperture,
            capturing: camera.isCapturing,
            front: camera.setup.position == .front,
            roll: gravity.flatMap { LiveMath.roll(gravityX: $0.x, gravityY: $0.y) }
        )
    }

    /// Erst die entwickelte Vorschau zum sofortigen Ansehen, dann Daten und Original für das Archiv des Studios.
    /// So braucht es kein gemeinsames iCloud-Konto.
    private func send(_ shot: ShotRecord, group: UUID?) {
        guard let developer else { return }
        let original = originalURL(shot)
        Task { [weak self] in
            if let image = await developer.image(for: shot, maxLongSide: 1400), let data = Self.jpeg(image.cgImage) {
                self?.link?.send(.message(.shot(id: shot.id, frame: shot.frameNumber, preview: data, group: group)))
            }
            guard let original, let record = try? JSONEncoder().encode(shot) else { return }
            self?.link?.send(.message(.record(record)))
            self?.link?.sendFile(at: original, name: shot.id.uuidString)
        }
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private func receive(_ message: LiveMessage) {
        switch message {
        case .hello(let version, _):
            if version != LiveProtocol.version { disconnect() }
        case .command(let id, let command):
            // Die Bestätigung geht immer, ausgeführt wird nur einmal.
            if ledger.admit(id) { run(command) }
            link?.send(.message(.done(id: id)))
        case .bye:
            link?.disconnect()
        case .status, .done, .shot, .record, .ping, .pong:
            break
        }
    }

    private func run(_ command: LiveCommand) {
        switch command {
        case .shutter:
            Task { await camera.capture() }
        case .shutterAt(let clock, let group):
            nextGroup = group
            Task {
                // Bis zum vereinbarten Zeitpunkt warten; ist er schon vorbei, sofort.
                let wait = clock - ProcessInfo.processInfo.systemUptime
                if wait > 0 { try? await Task.sleep(for: .seconds(min(wait, 3))) }
                await camera.capture()
            }
        case .setIndex(let value, let index):
            guard let value = FrameValue(rawValue: value) else { return }
            camera.beginAdjusting(value)
            camera.setIndex(index, for: value)
        case .toggleAuto(let value):
            guard let value = FrameValue(rawValue: value) else { return }
            camera.toggleAuto(value)
        case .flip:
            Task { await camera.flip() }
        case .loupe(let x, let y):
            loupe = CGPoint(x: x, y: y)
            tick()
        case .loupeOff:
            loupe = nil
            tick()
        case .stream(let on):
            frames.setEnabled(on)
        }
    }
}
