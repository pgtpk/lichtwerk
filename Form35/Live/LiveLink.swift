import Foundation
@preconcurrency import MultipeerConnectivity

/// Die Leitung zwischen den iPhones und dem iPad im lokalen Netz, ohne Server. Verschlüsselt; jede Kamera muss
/// die Verbindung ausdrücklich annehmen. Ein Monitor führt mehrere Kameras, eine Kamera einen Monitor.
final class LiveLink: NSObject, @unchecked Sendable {
    enum Role: Sendable {
        /// Das iPhone: macht sich sichtbar und wartet auf eine Einladung.
        case camera
        /// Das iPad: sucht Kameras und lädt sie ein.
        case monitor
    }

    /// Eine Gegenstelle. Die Kennung ist je Gerät eindeutig, auch wenn zwei iPhones gleich heißen.
    struct Peer: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
    }

    enum Event: Sendable {
        case found([Peer])
        /// Ein Monitor möchte sich verbinden. Die Antwort entscheidet.
        case invitation(name: String, id: String, respond: @Sendable (Bool) -> Void)
        case connecting(Peer)
        case connected(Peer)
        case disconnected(Peer)
        /// Die Suche oder das Sichtbarmachen ließ sich nicht starten.
        case failed
        case packet(Peer, LivePacket)
        /// Eine empfangene Datei, schon an einem eigenen Ort abgelegt.
        case file(Peer, name: String, url: URL)
    }

    private let role: Role
    private let me: MCPeerID
    private let deviceID: String
    private let session: MCSession
    private let lock = NSLock()
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var found: [String: MCPeerID] = [:]
    private var known: [MCPeerID: Peer] = [:]
    private var handler: (@Sendable (Event) -> Void)?
    private var running = false

    /// `deviceID` bleibt über Starts hinweg gleich und unterscheidet Geräte gleichen Namens.
    init(role: Role, name: String, deviceID: String) {
        self.role = role
        self.deviceID = deviceID
        me = MCPeerID(displayName: String(name.prefix(60)))
        session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    /// Die Kennung dieses Geräts für die Verbindung; entsteht beim ersten Gebrauch.
    static func deviceID(_ defaults: UserDefaults = .standard) -> String {
        if let stored = defaults.string(forKey: "form35.live.device") { return stored }
        let fresh = UUID().uuidString
        defaults.set(fresh, forKey: "form35.live.device")
        return fresh
    }

    func setHandler(_ handler: @escaping @Sendable (Event) -> Void) {
        lock.withLock { self.handler = handler }
    }

    private func emit(_ event: Event) {
        let handler = lock.withLock { self.handler }
        handler?(event)
    }

    private func peer(for id: MCPeerID) -> Peer {
        lock.withLock { known[id] } ?? Peer(id: id.displayName, name: id.displayName)
    }

    func start() {
        let already = lock.withLock { () -> Bool in
            defer { running = true }
            return running
        }
        guard !already else { return }
        switch role {
        case .camera:
            let advertiser = MCNearbyServiceAdvertiser(
                peer: me, discoveryInfo: ["v": "\(LiveProtocol.version)", "id": deviceID], serviceType: LiveProtocol.service
            )
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
            lock.withLock { self.advertiser = advertiser }
        case .monitor:
            let browser = MCNearbyServiceBrowser(peer: me, serviceType: LiveProtocol.service)
            browser.delegate = self
            browser.startBrowsingForPeers()
            lock.withLock { self.browser = browser }
        }
    }

    func stop() {
        let (advertiser, browser) = lock.withLock { () -> (MCNearbyServiceAdvertiser?, MCNearbyServiceBrowser?) in
            running = false
            found = [:]
            defer {
                self.advertiser = nil
                self.browser = nil
            }
            return (self.advertiser, self.browser)
        }
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session.disconnect()
    }

    /// Lädt eine gefundene Kamera ein.
    func invite(_ peer: Peer) {
        let (browser, target) = lock.withLock { (self.browser, found[peer.id]) }
        guard let browser, let target else { return }
        // Die eigene Kennung geht mit, damit die Kamera ein gekoppeltes Studio wiedererkennt.
        browser.invitePeer(target, to: session, withContext: Data(deviceID.utf8), timeout: 20)
    }

    var isConnected: Bool { !session.connectedPeers.isEmpty }

    private func targets(_ id: String?) -> [MCPeerID] {
        let peers = session.connectedPeers
        guard let id else { return peers }
        let wanted = lock.withLock { found[id] }
        return peers.filter { $0 == wanted }
    }

    /// Sendet an eine Gegenstelle oder, ohne Kennung, an alle. Livebilder gehen ohne Wiederholung, Nachrichten zuverlässig.
    func send(_ packet: LivePacket, to id: String? = nil) {
        let peers = targets(id)
        guard !peers.isEmpty, let data = packet.encoded() else { return }
        try? session.send(data, toPeers: peers, with: packet.isFrame ? .unreliable : .reliable)
    }

    /// Schickt eine Datei zuverlässig an alle Gegenstellen.
    func sendFile(at url: URL, name: String) {
        for peer in session.connectedPeers {
            session.sendResource(at: url, withName: name, toPeer: peer, withCompletionHandler: nil)
        }
    }

    func disconnect() {
        session.disconnect()
    }
}

extension LiveLink: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let peer = peer(for: peerID)
        switch state {
        case .connecting: emit(.connecting(peer))
        case .connected: emit(.connected(peer))
        case .notConnected: emit(.disconnected(peer))
        @unknown default: break
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let packet = LivePacket.decode(data) else { return }
        // Die Kamera nennt ihre Uhr sofort, ohne Umweg über die Oberfläche: Jede Verzögerung verfälscht den Abgleich.
        if role == .camera, case .message(.ping(let id)) = packet {
            let answer = LivePacket.message(.pong(id: id, clock: ProcessInfo.processInfo.systemUptime))
            if let data = answer.encoded() { try? session.send(data, toPeers: [peerID], with: .reliable) }
            return
        }
        emit(.packet(peer(for: peerID), packet))
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}

    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        // Die Datei gehört dem System und verschwindet nach diesem Aufruf; sie zieht sofort um.
        guard error == nil, let localURL else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("form35-live", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(UUID().uuidString)
        guard (try? FileManager.default.moveItem(at: localURL, to: target)) != nil else { return }
        emit(.file(peer(for: peerID), name: resourceName, url: target))
    }
}

extension LiveLink: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let answer = Answer(handler: invitationHandler, session: session)
        let id = context.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        emit(.invitation(name: peerID.displayName, id: id) { accept in answer.give(accept) })
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        lock.withLock { running = false }
        emit(.failed)
    }

    /// Hält die Antwort auf eine Einladung fest; sie darf nur einmal gegeben werden.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: ((Bool, MCSession?) -> Void)?
        private let session: MCSession

        init(handler: @escaping (Bool, MCSession?) -> Void, session: MCSession) {
            self.handler = handler
            self.session = session
        }

        func give(_ accept: Bool) {
            let handler = lock.withLock { () -> ((Bool, MCSession?) -> Void)? in
                defer { self.handler = nil }
                return self.handler
            }
            handler?(accept, accept ? session : nil)
        }
    }
}

extension LiveLink: MCNearbyServiceBrowserDelegate {
    private var foundPeers: [Peer] {
        found.keys.sorted().compactMap { id in found[id].flatMap { known[$0] } }
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        // Kameras mit anderer Protokollversion werden gar nicht erst angeboten.
        guard info?["v"] == "\(LiveProtocol.version)" else { return }
        let id = info?["id"] ?? peerID.displayName
        let peers = lock.withLock { () -> [Peer] in
            // Dieselbe Kamera meldet sich nach einem Neustart mit neuer Adresse; die alte gilt nicht mehr.
            if let old = found[id], old != peerID { known[old] = nil }
            found[id] = peerID
            known[peerID] = Peer(id: id, name: peerID.displayName)
            return foundPeers
        }
        emit(.found(peers))
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let peers = lock.withLock { () -> [Peer] in
            if let id = known[peerID]?.id, found[id] == peerID { found[id] = nil }
            return foundPeers
        }
        emit(.found(peers))
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        lock.withLock { running = false }
        emit(.failed)
    }
}
