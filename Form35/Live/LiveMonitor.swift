import CoreGraphics
import Foundation
import ImageIO
import Observation
import UIKit

/// Eine Kamera, die das Studio führt.
struct CameraFeed: Identifiable {
    enum Phase: Equatable {
        case connecting
        case connected
        /// Die Verbindung ist abgerissen; der Monitor versucht es weiter.
        case reconnecting
    }

    let id: String
    var name: String
    /// A bis D, in der Reihenfolge des Verbindens. Von links nach rechts aufgestellt, ergibt das die Reihenfolge im 3D-Bild.
    let letter: String
    var phase = Phase.connecting
    var status: CameraStatus?
    /// Das Livebild, entwickelt.
    var image: CGImage?
    var histogram: [Double] = []
    /// Ausgefressene Stellen als Maske über dem Bild.
    var clipping: CGImage?
    var clippedShare: Double = 0
    var lastShot: CGImage?
    var lastFrame: Int?
    var clock = ClockSync()
    var loupe = false

    fileprivate var rendering = false
    fileprivate var frameCount: UInt32 = 0
    fileprivate var lostAt: Date?
    fileprivate var lastInvite = Date.distantPast
}

/// Die Monitorseite: Das iPad sucht Kameras, verbindet bis zu vier, zeigt ihre Livebilder durch den gewählten Film,
/// löst einzeln oder gemeinsam aus und nimmt die Aufnahmen in sein Archiv. Jeder Zustand ist benannt.
@MainActor
@Observable
final class LiveMonitor {
    enum State: Equatable {
        case idle
        case searching
        case connecting(String)
        case connected(String)
        case reconnecting(String)
        case incompatible
    }

    /// Eine Aufnahme, die von einer Kamera ins Archiv des Studios kommt.
    struct Delivery: Sendable {
        let record: ShotRecord
        let file: URL
        let camera: String
        let group: UUID?
    }

    private(set) var feeds: [CameraFeed] = []
    /// Die Kamera, die groß zu sehen ist und die Befehle bekommt.
    var focusID: String?
    private(set) var found: [LiveLink.Peer] = []
    private(set) var incompatible = false
    /// Zählt neue Aufnahmen, damit die Oberfläche darauf reagieren kann.
    private(set) var shotCount = 0
    /// Die Bilder des letzten gemeinsamen Auslösens, aufeinander gelegt: ein Wackelbild.
    private(set) var stereo: [CGImage] = []
    var notice: String?
    /// Nimmt eine Aufnahme ins Archiv. Gesetzt von der App.
    var deliver: ((Delivery) async -> Void)?

    private let renderer: FilmRenderer?
    private let profiles: ProfileLibrary
    private var link: LiveLink?
    private var pending: [UUID: Date] = [:]
    private var pings: [UUID: (feed: String, sent: Double)] = [:]
    private var lastPing = Date.distantPast
    private var watchdog: Task<Void, Never>?
    private var records: [UUID: (record: ShotRecord, feed: String)] = [:]
    private var groups: [UUID: UUID] = [:]
    private var stereoGroup: UUID?
    /// Ob gerade jemand das Livebild sieht. Sonst ruht es, die Verbindung bleibt.
    private var watching = false
    private var stereoParts: [String: CGImage] = [:]

    init(renderer: FilmRenderer?, profiles: ProfileLibrary) {
        self.renderer = renderer
        self.profiles = profiles
    }

    // MARK: - Was die Oberfläche liest

    var focus: CameraFeed? { feeds.first { $0.id == focusID } ?? feeds.first }
    var connectedFeeds: [CameraFeed] { feeds.filter { $0.phase == .connected } }
    /// Gefundene Kameras, die noch nicht verbunden sind.
    var available: [LiveLink.Peer] { found.filter { peer in !feeds.contains { $0.id == peer.id } } }
    var canAddCamera: Bool { feeds.count < LiveProtocol.maximumCameras && !available.isEmpty }

    var state: State {
        if incompatible { return .incompatible }
        guard let focus else { return link == nil ? .idle : .searching }
        switch focus.phase {
        case .connecting: return .connecting(focus.name)
        case .connected: return .connected(focus.name)
        case .reconnecting: return .reconnecting(focus.name)
        }
    }

    var isConnected: Bool { focus?.phase == .connected }

    // MARK: - Verbindung

    func start() {
        guard link == nil else { return }
        let link = LiveLink(role: .monitor, name: UIDevice.current.name, deviceID: LiveLink.deviceID())
        link.setHandler { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        self.link = link
        link.start()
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
        found = []
        feeds = []
        focusID = nil
        incompatible = false
        pending = [:]
        pings = [:]
        stereo = []
        stereoParts = [:]
    }

    /// Der Bereich Live ist zu sehen oder verlassen: Das Livebild läuft oder ruht, die Kameras bleiben verbunden.
    func setWatching(_ on: Bool) {
        guard watching != on else { return }
        watching = on
        for feed in connectedFeeds { link?.send(.message(.command(id: UUID(), .stream(on))), to: feed.id) }
    }

    /// Verbindet bekannte Kameras von selbst, sobald sie im Netz auftauchen, und holt abgerissene zurück.
    private func reconnectKnown() {
        let now = Date()
        for camera in found {
            if let feed = feeds.first(where: { $0.id == camera.id }) {
                guard feed.phase == .reconnecting, now.timeIntervalSince(feed.lastInvite) > 2 else { continue }
                update(feed.id) { $0.lastInvite = now }
                link?.invite(camera)
            } else if LiveTrust.cameras.contains(camera.id) {
                connect(to: camera)
            }
        }
    }

    func connect(to camera: LiveLink.Peer) {
        guard let link, feeds.count < LiveProtocol.maximumCameras, !feeds.contains(where: { $0.id == camera.id }) else { return }
        let used = Set(feeds.map(\.letter))
        let letter = ["A", "B", "C", "D"].first { !used.contains($0) } ?? "A"
        var feed = CameraFeed(id: camera.id, name: camera.name, letter: letter)
        feed.lastInvite = Date()
        feeds.append(feed)
        feeds.sort { $0.letter < $1.letter }
        if focusID == nil || focus?.phase != .connected { focusID = camera.id }
        LiveTrust.cameras.add(id: camera.id, name: camera.name)
        link.invite(camera)
    }

    /// Trennt eine Kamera; die übrigen bleiben.
    func disconnect(_ id: String) {
        link?.send(.message(.bye), to: id)
        // Von Hand getrennt: Diese Kamera kommt nicht von selbst zurück.
        LiveTrust.cameras.remove(id)
        remove(id)
    }

    private func remove(_ id: String) {
        feeds.removeAll { $0.id == id }
        if focusID == id { focusID = connectedFeeds.first?.id ?? feeds.first?.id }
    }

    private func update(_ id: String, _ body: (inout CameraFeed) -> Void) {
        guard let index = feeds.firstIndex(where: { $0.id == id }) else { return }
        body(&feeds[index])
    }

    private func handle(_ event: LiveLink.Event) {
        switch event {
        case .found(let peers):
            found = peers
            reconnectKnown()
        case .connecting:
            break
        case .connected(let peer):
            update(peer.id) {
                $0.phase = .connected
                $0.lostAt = nil
                $0.clock = ClockSync()
            }
            link?.send(.message(.hello(version: LiveProtocol.version, name: UIDevice.current.name)), to: peer.id)
            link?.send(.message(.command(id: UUID(), .stream(watching))), to: peer.id)
        case .disconnected(let peer):
            guard let feed = feeds.first(where: { $0.id == peer.id }) else { return }
            switch feed.phase {
            case .connected:
                // Unerwartet getrennt: weiter versuchen, das letzte Bild bleibt stehen.
                update(peer.id) {
                    $0.phase = .reconnecting
                    $0.lostAt = Date()
                    $0.loupe = false
                }
            case .connecting:
                LiveTrust.cameras.remove(peer.id)
                remove(peer.id)
                notice = "\(feed.name) hat die Verbindung nicht angenommen."
            case .reconnecting:
                break
            }
        case .failed:
            notice = "Die Suche im lokalen Netz ließ sich nicht starten."
        case .packet(let peer, .frame(let data)):
            receive(frame: data, from: peer.id)
        case .packet(let peer, .message(let message)):
            receive(message, from: peer.id)
        case .file(let peer, let name, let url):
            receive(file: url, named: name, from: peer.id)
        case .invitation(_, _, let respond):
            respond(false)
        }
    }

    /// Überwacht unbeantwortete Befehle, den Wiederaufbau abgerissener Verbindungen und den Abgleich der Uhren.
    private func watch() {
        let now = Date()
        if pending.values.contains(where: { now.timeIntervalSince($0) > LiveProtocol.commandTimeout }) {
            pending = [:]
            notice = "Eine Kamera antwortet nicht."
        }
        for feed in feeds where feed.phase == .reconnecting {
            guard let lostAt = feed.lostAt else { continue }
            if now.timeIntervalSince(lostAt) > 45 {
                remove(feed.id)
                notice = "Die Verbindung zu \(feed.name) ist abgerissen."
            }
        }
        reconnectKnown()
        // Zu Beginn dicht, danach gelegentlich: Die Uhren zweier Geräte laufen langsam auseinander.
        let uptime = ProcessInfo.processInfo.systemUptime
        pings = pings.filter { uptime - $0.value.sent < 5 }
        let due = now.timeIntervalSince(lastPing) > 10
        for feed in connectedFeeds where feed.clock.samples < 8 || due {
            let id = UUID()
            pings[id] = (feed.id, ProcessInfo.processInfo.systemUptime)
            link?.send(.message(.ping(id: id)), to: feed.id)
        }
        if due { lastPing = now }
    }

    // MARK: - Befehle

    /// Löst die gewählte Kamera aus.
    func shutter() { send(.shutter) }

    /// Löst alle verbundenen Kameras zum selben Zeitpunkt aus. Jede bekommt ihn auf ihrer eigenen Uhr.
    func shutterTogether() {
        let cameras = connectedFeeds
        guard cameras.count > 1 else {
            shutter()
            return
        }
        guard cameras.allSatisfy({ $0.clock.offset != nil }) else {
            notice = "Die Uhren der Kameras sind noch nicht abgeglichen. Einen Moment."
            return
        }
        let group = UUID()
        let moment = ProcessInfo.processInfo.systemUptime + LiveProtocol.releaseLead
        for camera in cameras {
            guard let clock = camera.clock.remote(for: moment) else { continue }
            send(.shutterAt(clock: clock, group: group), to: camera.id)
        }
    }

    func flip() { send(.flip) }

    func setIndex(_ index: Int, for value: LiveValue) {
        guard value.adjustable, value.labels.indices.contains(index) else { return }
        send(.setIndex(value: value.id, index: index))
    }

    func toggleAuto(_ value: LiveValue) {
        send(.toggleAuto(value: value.id))
    }

    func setLoupe(_ point: CGPoint?) {
        guard let focus else { return }
        if let point {
            update(focus.id) { $0.loupe = true }
            send(.loupe(x: point.x, y: point.y))
        } else if focus.loupe {
            update(focus.id) { $0.loupe = false }
            send(.loupeOff)
        }
    }

    private func send(_ command: LiveCommand, to target: String? = nil) {
        guard let link, let id = target ?? (isConnected ? focus?.id : nil) else { return }
        let commandID = UUID()
        pending[commandID] = Date()
        link.send(.message(.command(id: commandID, command)), to: id)
    }

    // MARK: - Was die Kameras schicken

    private func receive(_ message: LiveMessage, from id: String) {
        switch message {
        case .hello(let version, _):
            if version != LiveProtocol.version {
                disconnect(id)
                incompatible = feeds.isEmpty
            }
        case .status(let status):
            update(id) { $0.status = status }
        case .done(let command):
            pending[command] = nil
        case .pong(let ping, let clock):
            guard let sent = pings.removeValue(forKey: ping), sent.feed == id else { return }
            let received = ProcessInfo.processInfo.systemUptime
            update(id) { $0.clock.add(sent: sent.sent, received: received, remote: clock) }
        case .shot(let shot, let frame, let preview, let group):
            guard let image = Self.decode(preview), let feed = feeds.first(where: { $0.id == id }) else { return }
            update(id) {
                $0.lastShot = image
                $0.lastFrame = frame
            }
            if let group { groups[shot] = group }
            collect(image, from: feed, group: group)
            shotCount += 1
        case .record(let data):
            guard let record = try? JSONDecoder().decode(ShotRecord.self, from: data) else { return }
            records[record.id] = (record, id)
        case .bye:
            // Die Kamera hat sich verabschiedet; sie wird erst auf Wunsch wieder verbunden.
            LiveTrust.cameras.remove(id)
            remove(id)
        case .command, .ping:
            break
        }
    }

    /// Das Original ist da: Mit seinen Daten geht die Aufnahme ins Archiv.
    private func receive(file url: URL, named name: String, from id: String) {
        guard let shot = UUID(uuidString: name), let entry = records.removeValue(forKey: shot), entry.feed == id,
              let deliver
        else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let letter = feeds.first { $0.id == id }?.letter ?? "A"
        let delivery = Delivery(record: entry.record, file: url, camera: letter, group: groups.removeValue(forKey: shot))
        Task { await deliver(delivery) }
    }

    /// Sammelt die Vorschauen eines gemeinsamen Auslösens und legt sie, sobald zwei da sind, aufeinander.
    private func collect(_ image: CGImage, from feed: CameraFeed, group: UUID?) {
        guard let group else {
            stereoGroup = nil
            stereoParts = [:]
            stereo = []
            return
        }
        if stereoGroup != group {
            stereoGroup = group
            stereoParts = [:]
            stereo = []
        }
        stereoParts[feed.letter] = image
        guard stereoParts.count > 1 else { return }
        let parts = stereoParts.sorted { $0.key < $1.key }.map { SendableImage(cgImage: $0.value) }
        Task.detached(priority: .userInitiated) { [weak self] in
            let aligned = StereoComposer.aligned(parts.map(\.cgImage)).map(SendableImage.init(cgImage:))
            await self?.showStereo(aligned, group: group, count: parts.count)
        }
    }

    private func showStereo(_ frames: [SendableImage], group: UUID, count: Int) {
        guard stereoGroup == group, stereoParts.count == count else { return }
        stereo = frames.map(\.cgImage)
    }

    // MARK: - Livebild

    private func receive(frame data: Data, from id: String) {
        // Läuft noch eine Entwicklung, fällt dieses Bild weg: lieber weniger Bilder als alte.
        guard watching, let feed = feeds.first(where: { $0.id == id }), !feed.rendering, let status = feed.status else { return }
        update(id) {
            $0.rendering = true
            $0.frameCount &+= 1
        }
        let renderer = renderer
        let film = profiles.film(status.filmID)
        let lens = profiles.lens(status.lensID)
        let settings = DevelopmentSettings(filter: ColorFilter(rawValue: status.filter) ?? .neutral, aperture: status.aperture)
        let seed = feed.frameCount &+ 1
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Self.develop(data, renderer: renderer, film: film, lens: lens, settings: settings, seed: seed)
            await self?.show(result, for: id)
        }
    }

    private func show(_ result: Developed?, for id: String) {
        update(id) {
            $0.rendering = false
            guard let result, $0.phase == .connected else { return }
            $0.image = result.image.cgImage
            $0.histogram = result.histogram
            $0.clipping = result.clipping?.cgImage
            $0.clippedShare = result.clippedShare
        }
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
