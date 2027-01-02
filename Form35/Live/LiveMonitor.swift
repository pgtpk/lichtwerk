import CoreGraphics
import Foundation
import ImageIO
import Observation
import UIKit

/// Die Monitorseite: Das iPad sucht Kameras, verbindet sich, zeigt das Livebild durch den gewählten Film
/// und schickt Befehle. Jeder Zustand der Verbindung ist benannt, damit die Oberfläche nie raten muss.
@MainActor
@Observable
final class LiveMonitor {
    enum State: Equatable {
        case idle
        case searching
        case connecting(String)
        case connected(String)
        /// Die Verbindung ist abgerissen; der Monitor versucht es weiter.
        case reconnecting(String)
        case incompatible
    }

    private(set) var state = State.idle
    private(set) var cameras: [LiveLink.Peer] = []
    private(set) var status: CameraStatus?
    /// Das Livebild, entwickelt.
    private(set) var image: CGImage?
    private(set) var histogram: [Double] = []
    /// Ausgefressene Stellen als Maske über dem Bild.
    private(set) var clipping: CGImage?
    private(set) var clippedShare: Double = 0
    /// Die letzte Aufnahme dieser Sitzung.
    private(set) var lastShot: CGImage?
    private(set) var lastFrame: Int?
    /// Zählt neue Aufnahmen, damit die Oberfläche darauf reagieren kann.
    private(set) var shotCount = 0
    private(set) var loupeActive = false
    var notice: String?

    private let renderer: FilmRenderer?
    private let profiles: ProfileLibrary
    private var link: LiveLink?
    private var pending: [UUID: Date] = [:]
    private var rendering = false
    private var frameCount: UInt32 = 0
    private var watchdog: Task<Void, Never>?
    private var lostAt: Date?
    private var lastInvite = Date.distantPast
    private var lastPacket = Date.distantPast

    init(renderer: FilmRenderer?, profiles: ProfileLibrary) {
        self.renderer = renderer
        self.profiles = profiles
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    func start() {
        guard link == nil else { return }
        let link = LiveLink(role: .monitor, name: UIDevice.current.name)
        link.setHandler { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        self.link = link
        link.start()
        state = .searching
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                self?.watch()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        link?.send(.message(.bye))
        link?.stop()
        link = nil
        cameras = []
        clear()
        state = .idle
    }

    func connect(to camera: LiveLink.Peer) {
        guard let link else { return }
        state = .connecting(camera.id)
        lastInvite = Date()
        link.invite(camera)
    }

    func disconnect() {
        link?.send(.message(.bye))
        link?.disconnect()
        lostAt = nil
        clear()
        state = .searching
    }

    private func clear() {
        status = nil
        image = nil
        clipping = nil
        histogram = []
        pending = [:]
        loupeActive = false
    }

    // MARK: - Befehle

    func shutter() { send(.shutter) }

    func flip() { send(.flip) }

    func setIndex(_ index: Int, for value: LiveValue) {
        guard value.adjustable, value.labels.indices.contains(index) else { return }
        send(.setIndex(value: value.id, index: index))
    }

    func toggleAuto(_ value: LiveValue) {
        send(.toggleAuto(value: value.id))
    }

    func setLoupe(_ point: CGPoint?) {
        if let point {
            loupeActive = true
            send(.loupe(x: point.x, y: point.y))
        } else if loupeActive {
            loupeActive = false
            send(.loupeOff)
        }
    }

    private func send(_ command: LiveCommand) {
        guard isConnected, let link else { return }
        let id = UUID()
        pending[id] = Date()
        link.send(.message(.command(id: id, command)))
    }

    // MARK: - Verbindung

    private func handle(_ event: LiveLink.Event) {
        switch event {
        case .found(let peers):
            cameras = peers
        case .connecting(let name):
            if case .reconnecting = state { return }
            state = .connecting(name)
        case .connected(let name):
            lostAt = nil
            lastPacket = Date()
            state = .connected(name)
            link?.send(.message(.hello(version: LiveProtocol.version, name: UIDevice.current.name)))
        case .disconnected:
            switch state {
            case .connected(let name):
                // Unerwartet getrennt: weiter versuchen, das letzte Bild bleibt stehen.
                lostAt = Date()
                pending = [:]
                loupeActive = false
                state = .reconnecting(name)
            case .connecting:
                state = .searching
                notice = "Die Kamera hat die Verbindung nicht angenommen."
            default:
                break
            }
        case .packet(.frame(let data)):
            lastPacket = Date()
            receive(frame: data)
        case .packet(.message(let message)):
            lastPacket = Date()
            receive(message)
        case .invitation(_, let respond):
            respond(false)
        }
    }

    /// Überwacht unbeantwortete Befehle und den Wiederaufbau der Verbindung.
    private func watch() {
        let now = Date()
        if pending.values.contains(where: { now.timeIntervalSince($0) > LiveProtocol.commandTimeout }) {
            pending = [:]
            notice = "Die Kamera antwortet nicht."
        }
        guard case .reconnecting(let name) = state, let lostAt else { return }
        if now.timeIntervalSince(lostAt) > 45 {
            self.lostAt = nil
            clear()
            state = .searching
            notice = "Die Verbindung zur Kamera ist abgerissen."
        } else if now.timeIntervalSince(lastInvite) > 4, let camera = cameras.first(where: { $0.id == name }) {
            lastInvite = now
            link?.invite(camera)
        }
    }

    private func receive(_ message: LiveMessage) {
        switch message {
        case .hello(let version, _):
            if version != LiveProtocol.version {
                link?.disconnect()
                clear()
                state = .incompatible
            }
        case .status(let status):
            self.status = status
        case .done(let id):
            pending[id] = nil
        case .shot(_, let frame, let preview):
            guard let image = Self.decode(preview) else { return }
            lastShot = image
            lastFrame = frame
            shotCount += 1
        case .bye:
            lostAt = nil
            link?.disconnect()
            clear()
            state = .searching
        case .command:
            break
        }
    }

    // MARK: - Livebild

    private func receive(frame data: Data) {
        // Läuft noch eine Entwicklung, fällt dieses Bild weg: lieber weniger Bilder als alte.
        guard !rendering, let status else { return }
        rendering = true
        frameCount &+= 1
        let renderer = renderer
        let film = profiles.film(status.filmID)
        let lens = profiles.lens(status.lensID)
        let settings = DevelopmentSettings(filter: ColorFilter(rawValue: status.filter) ?? .neutral, aperture: status.aperture)
        let seed = frameCount
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Self.develop(data, renderer: renderer, film: film, lens: lens, settings: settings, seed: seed)
            await self?.show(result)
        }
    }

    private func show(_ result: Developed?) {
        rendering = false
        guard let result, isConnected else { return }
        image = result.image.cgImage
        histogram = result.histogram
        clipping = result.clipping?.cgImage
        clippedShare = result.clippedShare
    }

    private struct Developed: Sendable {
        let image: SendableImage
        let histogram: [Double]
        let clipping: SendableImage?
        let clippedShare: Double
    }

    nonisolated private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Histogramm und Warnung kommen aus dem Bild der Kamera, der Film liegt nur darüber.
    nonisolated private static func develop(_ data: Data, renderer: FilmRenderer?, film: FilmProfile, lens: LensProfile,
                                            settings: DevelopmentSettings, seed: UInt32) -> Developed? {
        guard let raw = decode(data) else { return nil }
        let histogram = Histogram.luminance(of: raw)
        let warning = clippingMask(of: raw)
        var shown = raw
        if let renderer, let source = renderer.makeSource(from: raw) {
            let view = RenderView.still(outputSize: CGSize(width: raw.width, height: raw.height), sourceWidth: raw.width)
            let uniforms = FilmMath.uniforms(film: film, lens: lens, settings: settings, seed: seed, view: view)
            shown = renderer.render(source: source, uniforms: uniforms, width: raw.width, height: raw.height) ?? raw
        }
        return Developed(
            image: SendableImage(cgImage: shown), histogram: histogram,
            clipping: warning.mask.map(SendableImage.init(cgImage:)), clippedShare: warning.share
        )
    }

    nonisolated private static func clippingMask(of image: CGImage) -> (share: Double, mask: CGImage?) {
        let width = 120
        let height = max(1, Int((Double(width) * Double(image.height) / Double(max(image.width, 1))).rounded()))
        var gray = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return (0, nil) }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let result = LiveMath.clipped(gray)
        guard result.share > 0.0005 else { return (result.share, nil) }
        // Bernstein, vormultipliziert.
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for (index, hit) in result.mask.enumerated() where hit {
            rgba[index * 4] = 197
            rgba[index * 4 + 1] = 123
            rgba[index * 4 + 2] = 38
            rgba[index * 4 + 3] = 217
        }
        let mask = rgba.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage()
        }
        return (result.share, mask)
    }
}
